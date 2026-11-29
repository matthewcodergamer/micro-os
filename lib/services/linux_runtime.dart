import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:zstd_dart/zstd_dart.dart';

import '../core/browser_navigation.dart';
import '../core/linux_apps.dart';
import 'background_session.dart';

enum RuntimeStatus { checking, missing, installing, ready, failed }

/// Bounded, coalescing log for guest processes.
///
/// Chromium, Xvfb and the X11 bridge can print hundreds of lines per second.
/// The log used to notify the runtime's listeners on every chunk, and the
/// desktop listens to the runtime, so every browser log line rebuilt every
/// window, the Dock and the menu bar. Log readers now listen here instead, and
/// get at most four updates per second.
class RuntimeLog extends ChangeNotifier {
  RuntimeLog({this.maxLines = 800, this.maxLineLength = 600});

  final int maxLines;
  final int maxLineLength;
  final List<String> lines = <String>[];

  Timer? _pending;
  bool _disposed = false;

  void addAll(Iterable<String> incoming) {
    for (final line in incoming) {
      lines.add(
        line.length > maxLineLength
            ? '${line.substring(0, maxLineLength)}…'
            : line,
      );
    }
    if (lines.length > maxLines) {
      lines.removeRange(0, lines.length - maxLines);
    }
    _schedule();
  }

  void clear() {
    if (lines.isEmpty) return;
    lines.clear();
    _schedule();
  }

  /// The most recent [count] lines as one string, for copying into a report.
  String tail([int count = 200]) {
    final start = lines.length > count ? lines.length - count : 0;
    return lines.sublist(start).join('\n');
  }

  void _schedule() {
    if (_disposed || _pending != null) return;
    _pending = Timer(const Duration(milliseconds: 250), () {
      _pending = null;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _pending?.cancel();
    _pending = null;
    super.dispose();
  }
}

/// Owns the Linux guest: unpacks the bundled, pre-provisioned rootfs and
/// launches processes through proot. Legacy images retain a setup fallback.
///
/// Everything the UI needs is exposed as plain Dart calls so the window manager
/// never has to know whether it is talking to a local proot guest or (later) a
/// remote host.
class LinuxRuntime extends ChangeNotifier {
  static const String _rootfsAsset = 'flutter_assets/assets/rootfs/rootfs.tar.zst';
  static const String _rootfsSizeAsset = 'assets/rootfs/rootfs.tar.size';
  static const int _rootfsChunkBytes = 8 * 1024 * 1024;
  static const MethodChannel _rootfsChannel = MethodChannel('microos/rootfs');
  static const String _setupAsset = 'tool/setup.sh';
  static const String _readyMarker = 'root/.microos/ready';
  // Bump this whenever the bundled Linux image changes. It forces upgrades to
  // replace an older extracted rootfs instead of silently reusing stale files.
  static const String _rootfsVersion = '16';
  static const String _imageVersionPath = 'root/.microos/image-version';

  /// Real application artwork copied into the guest for the X11 desktop.
  static const List<String> _desktopIconAssets = <String>[
    'blender',
    'calc',
    'chrome',
    'files',
    'geany',
    'gimp',
    'gitcola',
    'inkscape',
    'texteditor',
    'vlc',
    'writer',
  ];

  /// proot and the pieces it needs at runtime. They are extracted next to the
  /// rootfs instead of being executed straight out of the APK, because Android
  /// will not execve() a file that lives inside an archive.
  static const List<String> _prootFiles = <String>[
    'proot',
    'loader',
    'libtalloc.so.2',
    'libandroid-shmem.so',
  ];

  RuntimeStatus status = RuntimeStatus.checking;
  String stage = 'Starting up';
  double progress = 0;
  String? error;

  /// Guest process output shown in Settings → Linux → Runtime log.
  final RuntimeLog log = RuntimeLog();

  /// Compatibility view over [log].
  List<String> get logLines => log.lines;
  final List<Pty> _background = <Pty>[];
  final Set<Pty> _activePtys = <Pty>{};
  Future<void>? _backgroundServiceStart;
  bool _backgroundServiceActive = false;

  Directory? _base;
  bool _displayRequested = false;
  bool _torrentStartRequested = false;
  bool _provisioningFinished = false;
  bool _disposed = false;
  String? _githubToken;
  String? _huggingFaceToken;

  bool get isReady => status == RuntimeStatus.ready;
  bool get isBusy => status == RuntimeStatus.installing;
  bool get hasActiveSession => _activePtys.isNotEmpty;
  bool get canContinueManually =>
      _provisioningFinished &&
      File(p.join(rootfsPath, 'etc/os-release')).existsSync() &&
      File(prootPath).existsSync();

  /// Allows access to the desktop after provisioning has exited, even if a
  /// non-critical package failed. The user explicitly chooses this fallback.
  bool continueToDesktop() {
    if (!canContinueManually) return false;
    status = RuntimeStatus.ready;
    stage = 'Linux ready (continued manually)';
    progress = 1;
    error = null;
    _notify();
    return true;
  }

  Directory get base {
    final dir = _base;
    if (dir == null) {
      throw StateError('LinuxRuntime.init() has not completed yet');
    }
    return dir;
  }

  String get rootfsPath => p.join(base.path, 'rootfs');

  static const String _androidShared = '/storage/emulated/0';

  /// Maps a guest path to the Android path that backs it, following guest
  /// symlinks the way PRoot would (an absolute link target such as
  /// `/root/Downloads -> /mnt/android/Download` is a *guest* path).
  ///
  /// This lets Finder, Notes and AI Hub read the Linux filesystem directly
  /// instead of starting a PRoot process for every folder. Returns null for
  /// kernel filesystems (/proc, /sys, /dev) that only exist inside PRoot.
  String? hostPathForGuest(String guestPath) {
    final normalized = p.posix.normalize(guestPath.isEmpty ? '/' : guestPath);
    var pending = p.posix.split(normalized).where((c) => c != '/').toList();
    var resolved = <String>[];
    var hops = 0;
    while (pending.isNotEmpty) {
      final name = pending.removeAt(0);
      if (name == '.' || name.isEmpty) continue;
      if (name == '..') {
        if (resolved.isNotEmpty) resolved.removeLast();
        continue;
      }
      resolved.add(name);
      final host = _hostPathForPlainGuest('/${resolved.join('/')}');
      if (host == null) return null;
      if (!FileSystemEntity.isLinkSync(host)) continue;
      if (++hops > 32) return null;
      var target = Link(host).targetSync();
      // PRoot can store host paths in links it creates itself.
      final rootfs = rootfsPath;
      if (target == rootfs || target.startsWith('$rootfs/')) {
        target = target.substring(rootfs.length);
        if (target.isEmpty) target = '/';
      } else if (target == _androidShared || target.startsWith('$_androidShared/')) {
        target = '/mnt/android${target.substring(_androidShared.length)}';
      }
      resolved.removeLast();
      if (target.startsWith('/')) resolved = <String>[];
      pending = <String>[
        ...p.posix.split(target).where((c) => c != '/'),
        ...pending,
      ];
    }
    return _hostPathForPlainGuest('/${resolved.join('/')}');
  }

  /// Bind-mount mapping for a guest path that contains no symlinks.
  String? _hostPathForPlainGuest(String guest) {
    bool under(String root) => guest == root || guest.startsWith('$root/');
    if (under('/mnt/android')) {
      return '$_androidShared${guest.substring('/mnt/android'.length)}';
    }
    if (under('/tmp')) return '${base.path}/tmp${guest.substring(4)}';
    if (under('/proc') || under('/sys') || under('/dev')) return null;
    return guest == '/' ? rootfsPath : '$rootfsPath$guest';
  }
  String get prootPath => p.join(base.path, 'proot', 'proot');

  /// Unix socket exposed by the in-guest native X11 bridge.
  String get displaySocketPath =>
      p.join(base.path, 'tmp', 'microos-x11.sock');

  /// Unix socket exposed by the guest's PulseAudio bridge.
  String get audioSocketPath => p.join(base.path, 'tmp', 'microos-audio.sock');
  String get _readyPath => p.join(rootfsPath, _readyMarker);

  bool get _hasCurrentImage {
    final versionFile = File(p.join(rootfsPath, _imageVersionPath));
    return File(_readyPath).existsSync() &&
        versionFile.existsSync() &&
        versionFile.readAsStringSync().trim() == _rootfsVersion;
  }

  /// Environment handed to every proot invocation.
  Map<String, String> get _prootEnv => <String, String>{
        'PROOT_LOADER': p.join(base.path, 'proot', 'loader'),
        'PROOT_TMP_DIR': p.join(base.path, 'tmp'),
        'PROOT_NO_SECCOMP': '1',
        'LD_LIBRARY_PATH': p.join(base.path, 'proot'),
        'HOME': '/root',
        'TERM': 'xterm-256color',
        'COLORTERM': 'truecolor',
        'LANG': 'en_US.UTF-8',
        'LC_ALL': 'en_US.UTF-8',
        'PLAYWRIGHT_BROWSERS_PATH': '/opt/ms-playwright',
        'NODE_PATH': '/opt/node-global',
        'DISPLAY': ':0',
        'PULSE_SERVER': 'unix:/tmp/microos-pulse.sock',
        'CHROME_BIN': '/usr/local/bin/chrome',
        'CHROME_PATH': '/usr/local/bin/chrome',
        'CHROMIUM_BIN': '/usr/local/bin/chrome',
        'PUPPETEER_EXECUTABLE_PATH': '/usr/local/bin/chrome',
        'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:'
            '/root/.opencode/bin:/root/.local/bin',
        if (_githubToken != null && _githubToken!.isNotEmpty) ...<String, String>{
          'GH_TOKEN': _githubToken!,
          'GITHUB_TOKEN': _githubToken!,
        },
        if (_huggingFaceToken != null && _huggingFaceToken!.isNotEmpty)
          'HF_TOKEN': _huggingFaceToken!,
      };

  // ---------------------------------------------------------------- lifecycle

  Future<void> init() async {
    if (!Platform.isAndroid) {
      status = RuntimeStatus.failed;
      error = 'The bundled Linux guest requires Android. On iOS the same UI '
          'runs against a remote host instead.';
      _notify();
      return;
    }

    try {
      // Application Support is app-private internal storage on Android.
      // Do not unpack the Linux guest into shared external storage, which
      // cannot represent the Unix links and permissions used by Ubuntu.
      final support = await getApplicationSupportDirectory();
      _base = Directory(p.join(support.path, 'linux'));
      await _base!.create(recursive: true);
      await Directory(p.join(base.path, 'tmp')).create(recursive: true);

      status = _hasCurrentImage ? RuntimeStatus.ready : RuntimeStatus.missing;
      stage = status == RuntimeStatus.ready
          ? 'Pre-baked Linux ready'
          : 'Pre-baked workstation needs unpacking';
      progress = status == RuntimeStatus.ready ? 1 : 0;
      if (status == RuntimeStatus.ready) {
        await _refreshGuestDns();
        await ensureTorrentService();
      }
    } catch (e) {
      status = RuntimeStatus.failed;
      error = '$e';
    }
    _notify();
  }

  Future<void> _refreshGuestDns() async {
    try {
      final result = await Process.run(
        prootPath,
        _prootArgs(<String>[
          '/bin/bash',
          '-lc',
          "printf 'nameserver 8.8.8.8\\nnameserver 1.1.1.1\\n' > /etc/resolv.conf",
        ]),
        environment: _prootEnv,
      );
      if (result.exitCode != 0) {
        _appendLog('[microos] DNS refresh failed: ${result.stderr}');
      } else {
        _appendLog('[microos] guest DNS refreshed (8.8.8.8, 1.1.1.1)');
      }
    } catch (e) {
      _appendLog('[microos] DNS refresh could not run: $e');
    }
  }

  Future<void> install() async {
    if (isBusy || !Platform.isAndroid) return;

    status = RuntimeStatus.installing;
    _provisioningFinished = false;
    error = null;
    log.clear();
    progress = 0.0;
    stage = 'Preparing storage';
    _notify();

    try {
      await _extractProot();

      progress = 0.0;
      stage = 'Unpacking pre-baked Ubuntu workstation';
      _notify();
      await _extractRootfs();

      if (_hasCurrentImage) {
        // The APK already contains Firefox, OpenCode and the complete toolchain.
        // Do not run apt or download packages on the phone during first launch.
        progress = 1.0;
        stage = 'Finishing up…';
        _notify();
        await _refreshGuestDns();
        status = RuntimeStatus.ready;
        progress = 1;
        stage = 'Pre-baked Linux ready';
        await ensureTorrentService();
      } else {
        // Compatibility path for an older development image without a
        // recognised pre-bake marker.
        progress = 0.55;
        stage = 'Completing legacy Linux setup';
        _notify();
        await _installSetupScript();
        await _runProvisioning();
        if (File(_readyPath).existsSync()) {
          status = RuntimeStatus.ready;
          progress = 1;
          stage = 'Linux ready';
        } else {
          status = RuntimeStatus.failed;
          error = 'Linux setup stopped before it finished. Check the log below.';
        }
      }
    } catch (e, stack) {
      status = RuntimeStatus.failed;
      error = '$e';
      _appendLog('install failed: $e\n$stack');
    }

    _notify();
  }

  Future<void> reinstall() async {
    if (isBusy) return;
    try {
      final dir = Directory(rootfsPath);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (e) {
      _appendLog('could not remove old rootfs: $e');
    }
    status = RuntimeStatus.missing;
    _notify();
    await install();
  }

  // ---------------------------------------------------------------- extraction

  Future<void> _extractProot() async {
    final prootDir = Directory(p.join(base.path, 'proot'));
    await prootDir.create(recursive: true);

    for (final name in _prootFiles) {
      final asset = await rootBundle.load('assets/proot/$name');
      final file = File(p.join(prootDir.path, name));
      await file.writeAsBytes(
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
        flush: true,
      );
      await _chmod(file.path, name == 'proot' || name == 'loader' ? '755' : '644');
    }

    if (!File(prootPath).existsSync()) {
      throw StateError('proot binary is missing from the APK assets');
    }
  }

  Future<void> _extractRootfs() async {
    final target = Directory(rootfsPath);
    if (target.existsSync()) await target.delete(recursive: true);
    await target.create(recursive: true);

    final archive = File(p.join(base.path, 'rootfs.tar.zst'));
    if (archive.existsSync()) await archive.delete();
    if (!archive.existsSync() || archive.lengthSync() < 1024 * 1024) {
      // AssetManager copies the compressed asset on a native worker thread.
      // Never materialize the multi-hundred-megabyte asset in the Dart heap.
      await _rootfsChannel.invokeMethod<int>('copyAssetToFile', <String, Object>{
        'assetPath': _rootfsAsset,
        'destinationPath': archive.path,
      });
    }

    final totalExtractBytes = int.parse(
      (await rootBundle.loadString(_rootfsSizeAsset)).trim(),
    );
    await _extractZstdWithSystemTar(
      archive.path,
      target.path,
      totalBytes: totalExtractBytes,
      onProgress: (extractedBytes) {
        final fraction = totalExtractBytes == 0
            ? 0.0
            : (extractedBytes / totalExtractBytes).clamp(0.0, 1.0).toDouble();
        progress = fraction;
        stage = 'Unpacking Linux workstation · ${(fraction * 100).round()}%';
        _notify();
      },
    );
    if (!File(p.join(rootfsPath, 'etc/os-release')).existsSync()) {
      throw StateError('rootfs extraction produced no /etc/os-release');
    }

    try {
      await archive.delete();
    } catch (_) {
      // Not fatal; the next install can reuse or replace this cached archive.
    }
  }

  /// Decompress zstd in bounded 8 MiB chunks and pipe tar directly into
  /// Android tar. Neither the compressed asset nor the expanded tar is loaded
  /// wholesale into memory or written as a second giant temporary file.
  Future<void> _extractZstdWithSystemTar(
    String archivePath,
    String destination, {
    required int totalBytes,
    required ValueChanged<int> onProgress,
  }) async {
    final tar = await Process.start(
      '/system/bin/tar',
      <String>['-x', '-f', '-', '-C', destination],
    );
    final stderrText = StringBuffer();
    final stderrSubscription =
        tar.stderr.transform(utf8.decoder).listen(stderrText.write);
    final stdoutSubscription = tar.stdout.listen((_) {});
    final decoder = ZstdStreamDecoder(
      maxDecompressedMessageSize: 128 * 1024 * 1024,
    );
    RandomAccessFile? input;
    var extractedBytes = 0;

    try {
      input = await File(archivePath).open();
      final buffer = Uint8List(_rootfsChunkBytes);
      while (true) {
        final count = await input.readInto(buffer);
        if (count == 0) break;

        final decoded = decoder.feed(Uint8List.sublistView(buffer, 0, count));
        if (decoded.isNotEmpty) {
          tar.stdin.add(decoded);
          // Flush each chunk to apply back-pressure to the decoder. Progress
          // counts uncompressed tar bytes actually handed to the extractor.
          await tar.stdin.flush();
          extractedBytes += decoded.length;
          onProgress(extractedBytes.clamp(0, totalBytes).toInt());
        }
      }

      decoder.finish();
      if (!decoder.isFrameComplete) {
        throw StateError('The zstd rootfs archive ended before its frame completed');
      }
      onProgress(totalBytes);

      await tar.stdin.close();
      final exitCode = await tar.exitCode;
      if (exitCode != 0) {
        throw StateError(
          'Android tar exited with code $exitCode: ${stderrText.toString()}',
        );
      }
    } catch (_) {
      try {
        await tar.stdin.close();
      } catch (_) {}
      tar.kill();
      rethrow;
    } finally {
      await input?.close();
      decoder.dispose();
      await stderrSubscription.cancel();
      await stdoutSubscription.cancel();
    }
  }

  Future<void> _chmod(String path, String mode) async {
    try {
      await Process.run('/system/bin/chmod', <String>[mode, path]);
    } catch (_) {
      // Non-fatal: the app data dir is already 0700 and proot runs as root.
    }
  }

  // -------------------------------------------------------------- provisioning

  Future<void> _installSetupScript() async {
    final script = await rootBundle.loadString(_setupAsset);
    final bridgeSource = await rootBundle.loadString('tool/x11_bridge.c');
    final audioSource = await rootBundle.loadString('tool/audio_bridge.c');
    final dir = Directory(p.join(rootfsPath, 'root/.microos'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'setup.sh'));
    await file.writeAsString(script);
    await _chmod(file.path, '755');
    final bridge = File(p.join(dir.path, 'x11_bridge.c'));
    await bridge.writeAsString(bridgeSource);
    await _chmod(bridge.path, '644');
    final audio = File(p.join(dir.path, 'audio_bridge.c'));
    await audio.writeAsString(audioSource);
    await _chmod(audio.path, '644');

    // Carry the same real icons used by Launchpad into the guest. setup.sh
    // installs them into the hicolor theme and points the X11 desktop
    // shortcuts at them, so Blender and Chrome look identical in both places.
    final icons = Directory(p.join(dir.path, 'icons'));
    await icons.create(recursive: true);
    for (final name in _desktopIconAssets) {
      final data = await rootBundle.load('assets/icons/linux/$name.png');
      final icon = File(p.join(icons.path, '$name.png'));
      await icon.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await _chmod(icon.path, '644');
    }

    // apt refuses to run as a non-root sandbox user under proot.
    final aptConf = File(p.join(rootfsPath, 'etc/apt/apt.conf.d/99microos'));
    await aptConf.parent.create(recursive: true);
    await aptConf.writeAsString('APT::Sandbox::User "root";\n');
  }

  Future<void> _runProvisioning() async {
    final pty = Pty.start(
      prootPath,
      arguments: _prootArgs(<String>['/bin/bash', '/root/.microos/setup.sh']),
      environment: _prootEnv,
    );

    pty.output.listen((data) {
      _appendLog(utf8.decode(data, allowMalformed: true));
    });

    final code = await pty.exitCode;
    _appendLog('\n[microos] provisioning exited with code $code');
  }

  // ------------------------------------------------------------------ sessions

  List<String> _prootArgs(List<String> argv) {
    final shared = Directory('/storage/emulated/0');

    return <String>[
      '--link2symlink',
      '-0',
      '-r',
      rootfsPath,
      '-b',
      '/dev',
      '-b',
      '/proc',
      '-b',
      '/sys',
      // Android shared storage is the live backing store for guest Downloads.
      // Keep it as a single writable bind; /root/Downloads is a guest symlink
      // to /mnt/android/Download, avoiding two aliases with different metadata.
      if (shared.existsSync()) ...<String>['-b', '/storage/emulated/0:/mnt/android'],
      '-b',
      '${base.path}/tmp:/tmp',
      '-w',
      '/root',
      ...argv,
    ];
  }

  Future<void> _ensureBackgroundSession() {
    if (!Platform.isAndroid || _backgroundServiceActive) {
      return Future<void>.value();
    }
    return _backgroundServiceStart ??= BackgroundSession.start().then((started) {
      _backgroundServiceActive = started;
      if (!started) {
        _appendLog('[microos] Android foreground service did not start; background protection is unavailable');
      }
    }).whenComplete(() {
      _backgroundServiceStart = null;
    });
  }

  void _trackPty(Pty pty) {
    _activePtys.add(pty);
    unawaited(
      pty.exitCode.then<void>((code) {
        _activePtys.remove(pty);
        _background.remove(pty);
        _appendLog('[microos] Linux process exited with code $code');
      }).catchError((Object error) {
        _activePtys.remove(pty);
        _background.remove(pty);
        _appendLog('[microos] Linux process monitor error: $error');
      }),
    );
  }

  /// Starts an interactive shell (or [argv]) inside the guest.
  Pty startShell({
    List<String>? argv,
    Map<String, String> extraEnv = const <String, String>{},
  }) {
    unawaited(_ensureBackgroundSession());
    final pty = Pty.start(
      prootPath,
      arguments: _prootArgs(argv ?? <String>['/bin/bash', '-l']),
      environment: <String, String>{..._prootEnv, ...extraEnv},
    );
    _trackPty(pty);
    return pty;
  }

  /// Stops every PTY owned by this runtime and removes the foreground-service
  /// notification. This is an explicit user-requested shutdown, not app pause.
  Future<void> stopSession() async {
    final pendingStart = _backgroundServiceStart;
    if (pendingStart != null) await pendingStart;
    for (final pty in _activePtys.toList()) {
      try {
        pty.kill();
      } catch (_) {
        // The process may already have exited.
      }
    }
    _activePtys.clear();
    _background.clear();
    _displayRequested = false;
    _torrentStartRequested = false;
    await BackgroundSession.stop();
    _backgroundServiceActive = false;
    _appendLog('[microos] Linux session stopped by user');
  }

  /// Fire-and-forget process inside the guest (window manager, browser...).
  Pty runDetached(List<String> argv, {Map<String, String> extraEnv = const {}}) {
    unawaited(_ensureBackgroundSession());
    final pty = Pty.start(
      prootPath,
      arguments: _prootArgs(argv),
      environment: <String, String>{..._prootEnv, ...extraEnv},
    );
    _background.add(pty);
    _trackPty(pty);
    pty.output.listen(
      (data) => _appendLog(utf8.decode(data, allowMalformed: true)),
      onDone: () => _background.remove(pty),
    );
    return pty;
  }

  /// Starts qBittorrent-nox. The WebUI is bound to loopback only.
  Future<bool> ensureTorrentService() async {
    if (!isReady) return false;
    if (await _isPortOpen(8080)) return true;
    if (!_torrentStartRequested) {
      _torrentStartRequested = true;
      runDetached(<String>['/bin/bash', '-lc', '/root/.microos/start-torrent.sh']);
    }
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      if (await _isPortOpen(8080)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    _appendLog('[microos] qBittorrent WebUI did not open on 127.0.0.1:8080; inspect /tmp/microos-qbittorrent.log');
    return false;
  }

  /// Boots Xvfb, Openbox and Misty's native X11 bridge.
  ///
  /// The Android side connects directly to [displaySocketPath]; there is no
  /// VNC server, websockify process or browser-based display client.
  /// Guest screen size to start Xvfb with (the shape of the desktop window).
  /// Later changes are applied live by the native view through RandR.
  Size? desktopGeometry;

  /// Opt-in Chromium GPU rasterization (see Settings → Browser).
  bool browserGpu = false;

  Future<bool> ensureDisplay({bool restart = false, Size? geometry}) async {
    if (!isReady) return false;
    await _ensureBackgroundSession();
    if (geometry != null && !geometry.isEmpty) desktopGeometry = geometry;

    void start() {
      _displayRequested = true;
      final size = desktopGeometry;
      try {
        runDetached(
          <String>['/bin/bash', '-lc', '/root/.microos/start-desktop.sh'],
          extraEnv: <String, String>{
            if (size != null)
              'MICROOS_DESKTOP_GEOMETRY':
                  '${size.width.round()}x${size.height.round()}',
          },
        );
      } catch (error) {
        _appendLog('[microos] could not launch the native X11 display: $error');
      }
    }

    final socketExists =
        FileSystemEntity.typeSync(displaySocketPath) ==
            FileSystemEntityType.unixDomainSock;
    if (!_displayRequested || restart || !socketExists) start();

    var up = await _waitForDisplay(const Duration(seconds: 18));
    if (!up) {
      _appendLog('[microos] native X11 socket did not appear; restarting the display once');
      start();
      up = await _waitForDisplay(const Duration(seconds: 22));
    }
    if (!up) {
      _appendLog('[microos] DISPLAY NOT READY: missing $displaySocketPath');
    }
    return up;
  }

  Future<bool> _waitForDisplay(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (FileSystemEntity.typeSync(displaySocketPath) ==
          FileSystemEntityType.unixDomainSock) {
        try {
          final socket = await Socket.connect(
            InternetAddress(
              displaySocketPath,
              type: InternetAddressType.unix,
            ),
            0,
            timeout: const Duration(milliseconds: 700),
          );
          socket.destroy();
          return true;
        } catch (_) {
          // The guest may still be creating the socket.
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<bool> _isPortOpen(int port) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 700),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Launches the desktop browser inside the guest.
  ///
  /// Launches the native Linux browser as a normal X11 desktop window.
  /// Chromium/Firefox own their tabs, address bars, bookmarks and window chrome;
  /// Flutter only provides compact touch controls around the X11 surface.
  Future<void> launchBrowser({
    String? url,
    String browser = 'chromium',
    bool singleProcess = false,
  }) async {
    if (!isReady) return;
    if (browser != 'chromium' && browser != 'firefox') {
      throw ArgumentError.value(browser, 'browser', 'Use chromium or firefox');
    }
    final displayUp = await ensureDisplay();
    if (!displayUp) {
      _appendLog('[microos] browser launch blocked: the native X11 display is not healthy');
      return;
    }
    final normalizedUrl = BrowserNavigation.normalizeAddress(
      url ?? 'https://www.google.com',
    );
    final launcher = browser == 'firefox'
        ? '/usr/local/bin/start-firefox.sh'
        : '/usr/local/bin/microos-browse';
    runDetached(
      <String>[
        '/bin/bash',
        '-lc',
        '$launcher ${_shellQuote(normalizedUrl)}',
      ],
      extraEnv: <String, String>{
        if (singleProcess) 'MICROOS_SINGLE_PROCESS': '1',
        if (browserGpu) 'MICROOS_ENABLE_GPU': '1',
      },
    );
  }

  String _shellQuote(String value) => BrowserNavigation.shellQuote(value);

  /// Starts one of the real Linux desktop programs with its own artwork.
  ///
  /// Only the bundled [kLinuxApps] catalogue is accepted, so the UI cannot use
  /// this path to execute arbitrary shell text.
  Future<void> launchLinuxApp(LinuxApp app) async {
    if (!isReady) return;
    final known = kLinuxApps.any(
      (candidate) =>
          candidate.id == app.id && candidate.command == app.command,
    );
    if (!known) {
      throw ArgumentError.value(app.id, 'app', 'Unknown Linux application');
    }
    final displayUp = await ensureDisplay();
    if (!displayUp) {
      _appendLog(
        '[microos] ${app.title} launch blocked: the native X11 display is not healthy',
      );
      return;
    }
    runDetached(
      <String>['/bin/bash', '-lc', 'exec ${app.command}'],
      extraEnv: const <String, String>{'DISPLAY': ':0'},
    );
  }

  /// Send a native X11 keyboard shortcut to the focused Linux browser window.
  /// Only predefined actions are accepted; arbitrary key strings never reach X.
  Future<void> controlBrowser(String action) async {
    if (!isReady) return;
    if (!BrowserNavigation.isSupportedAction(action)) {
      throw ArgumentError.value(action, 'action', 'Unsupported browser action');
    }
    runDetached(
      <String>['/usr/local/bin/microos-browser-control', action],
      extraEnv: const <String, String>{'DISPLAY': ':0'},
    );
  }

  /// Attempts to repair interrupted dpkg configuration and broken dependencies.
  /// Output is streamed into the same diagnostic log shown in Settings.
  Future<int> repairPackages() async {
    if (!isReady || isBusy) return -1;
    _appendLog('[microos] starting package repair');
    final pty = Pty.start(
      prootPath,
      arguments: _prootArgs(<String>[
        '/bin/bash', '-lc',
        'dpkg --configure -a && apt-get install -f -y',
      ]),
      environment: _prootEnv,
    );
    pty.output.listen((data) => _appendLog(utf8.decode(data, allowMalformed: true)));
    final code = await pty.exitCode;
    _appendLog('[microos] package repair exited with code $code');
    return code;
  }

  // --------------------------------------------------------------- credentials

  /// Keeps tokens in Android Keystore-backed storage and passes them to guest
  /// processes at launch. Never writes a PAT into .git-credentials or shell files.
  void setGithubToken(String? token) {
    _githubToken = token?.trim().isEmpty == true ? null : token?.trim();
  }

  void setHuggingFaceToken(String? token) {
    _huggingFaceToken = token?.trim().isEmpty == true ? null : token?.trim();
  }

  Future<void> applyGitCredentials(String token, String login) async {
    _githubToken = token;
    if (!isReady) return;

    final legacyCredentials = File(p.join(rootfsPath, 'root/.git-credentials'));
    if (legacyCredentials.existsSync()) await legacyCredentials.delete();

    final gitconfig = File(p.join(rootfsPath, 'root/.gitconfig'));
    await gitconfig.writeAsString('''
[user]
\tname = $login
\temail = $login@users.noreply.github.com
[credential]
\thelper = !gh auth git-credential
[init]
\tdefaultBranch = main
[safe]
\tdirectory = *
''');
    await _chmod(gitconfig.path, '600');
    _appendLog('[microos] GitHub credential helper configured for $login (token not written to disk)');
  }

  Future<void> clearGitCredentials() async {
    _githubToken = null;
    for (final name in <String>['root/.git-credentials', 'root/.gitconfig']) {
      final file = File(p.join(rootfsPath, name));
      if (file.existsSync()) await file.delete();
    }
  }

  // --------------------------------------------------------------------- misc

  static final RegExp _progressPattern = RegExp(r'^\[progress\]\s*(\d+)');
  static final RegExp _stagePattern = RegExp(r'^\[stage\]\s*(.+)$');

  void _appendLog(String chunk) {
    if (chunk.isEmpty || _disposed) return;

    var statusChanged = false;
    final plain = <String>[];
    for (final line in const LineSplitter().convert(chunk)) {
      final progressMatch = _progressPattern.firstMatch(line);
      if (progressMatch != null) {
        progress = (int.parse(progressMatch.group(1)!) / 100).clamp(0.0, 1.0);
        statusChanged = true;
        continue;
      }

      final stageMatch = _stagePattern.firstMatch(line);
      if (stageMatch != null) {
        stage = stageMatch.group(1)!;
        statusChanged = true;
        continue;
      }

      if (line.trim().isNotEmpty) plain.add(line);
    }

    // Ordinary output only reaches log readers. Only provisioning progress
    // changes what the installer and the desktop show.
    if (plain.isNotEmpty) log.addAll(plain);
    if (statusChanged) _notify();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    log.dispose();
    for (final pty in _activePtys.toList()) {
      try {
        pty.kill();
      } catch (_) {
        // Already gone.
      }
    }
    _activePtys.clear();
    _background.clear();
    unawaited(BackgroundSession.stop());
    super.dispose();
  }
}
