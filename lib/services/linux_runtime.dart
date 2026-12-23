import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/browser_navigation.dart';
import '../core/linux_apps.dart';
import '../platform/pty.dart';
import 'background_session.dart';
import 'guest_scripts.dart';
import 'rootfs_extractor.dart';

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
  // The image ships as several zstd parts (see tool/split_rootfs.py) listed in
  // rootfs.parts; older builds had one rootfs.tar.zst with rootfs.tar.size.
  static const String _rootfsAssetDir = 'flutter_assets/assets/rootfs';
  static const String _rootfsPartsAsset = 'assets/rootfs/rootfs.parts';
  static const String _rootfsSizeAsset = 'assets/rootfs/rootfs.tar.size';
  static const MethodChannel _rootfsChannel = MethodChannel('microos/rootfs');
  static const String _setupAsset = 'tool/setup.sh';
  static const String _readyMarker = 'root/.microos/ready';
  // Bump this whenever the bundled Linux image changes. It forces upgrades to
  // replace an older extracted rootfs instead of silently reusing stale files.
  static const String _rootfsVersion = '22';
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

  /// Whether guest shell scripts can run (false in the browser edition, where
  /// Finder's file operations run in Dart instead).
  bool get runsGuestScripts => true;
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
  /// This lets Finder, Notes and the agent apps read the Linux filesystem directly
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

  /// Written outside the rootfs only after every part has unpacked and the
  /// new tree has been moved into place. The image's own ready marker is not
  /// enough: it is just a file in the archive, and an interrupted unpack could
  /// leave it behind without the rest of the system.
  String get _completePath => p.join(base.path, 'rootfs.complete');

  /// Files from across the image, checked for installs made before
  /// [_completePath] existed.
  static const List<String> _legacyProbe = <String>[
    'etc/os-release',
    'usr/bin/bash',
    'usr/local/bin/chrome',
    'usr/lib/chromium/chromium',
    'usr/bin/blender',
    'opt/firefox/firefox',
    'root/.opencode/bin/opencode',
  ];

  bool get _hasCurrentImage {
    try {
      final versionFile = File(p.join(rootfsPath, _imageVersionPath));
      if (!versionFile.existsSync() ||
          versionFile.readAsStringSync().trim() != _rootfsVersion) {
        return false;
      }
      final complete = File(_completePath);
      if (complete.existsSync()) {
        return complete.readAsStringSync().trim() == _rootfsVersion;
      }
      final legacyComplete = File(_readyPath).existsSync() &&
          _legacyProbe.every((path) =>
              FileSystemEntity.typeSync(p.join(rootfsPath, path), followLinks: false) !=
              FileSystemEntityType.notFound);
      if (legacyComplete) complete.writeAsStringSync(_rootfsVersion);
      return legacyComplete;
    } catch (_) {
      return false;
    }
  }

  /// Whether proot can start a guest process right now.
  bool get _canLaunch =>
      _base != null &&
      Directory(rootfsPath).existsSync() &&
      File(prootPath).existsSync();

  /// Environment handed to every proot invocation.
  Map<String, String> get _prootEnv => <String, String>{
        'PROOT_LOADER': p.join(base.path, 'proot', 'loader'),
        'PROOT_TMP_DIR': p.join(base.path, 'tmp'),
        // Without this PRoot stops guest programs twice on *every* system
        // call; with it, only on the ones that carry file paths. In CI, under
        // this same PRoot, Chromium's window came up in 0.8 s instead of 1.9.
        // See _checkFastTracing for phones whose kernel cannot do it.
        if (!fastTracing) 'PROOT_NO_SECCOMP': '1',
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
        // OpenCode: no update check (a network round trip on every start, and
        // a new version would refetch its 60 MB plugin SDK), and draw the
        // TUI before the session list finishes loading.
        'OPENCODE_DISABLE_AUTOUPDATE': '1',
        'OPENCODE_FAST_BOOT': '1',
        'PATH':'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:'
            '/root/.opencode/bin:/root/.local/bin',
        if (_githubToken != null && _githubToken!.isNotEmpty) ...<String, String>{
          'GH_TOKEN': _githubToken!,
          'GITHUB_TOKEN': _githubToken!,
        },
        if (_huggingFaceToken != null && _huggingFaceToken!.isNotEmpty)
          'HF_TOKEN': _huggingFaceToken!,
      };

  // ------------------------------------------------------------ fast tracing

  /// Whether PRoot filters system calls in the kernel (fast) instead of
  /// stopping on every one of them.
  bool fastTracing = false;

  File get _fastTracingFile => File(p.join(base.path, 'fast-tracing'));

  /// Tries fast tracing once per phone kernel and PRoot build with a small
  /// but representative guest script (programs, threads of shells, links,
  /// fake root) and remembers the answer. A phone that fails, or hangs, keeps
  /// the slow mode that works everywhere.
  Future<void> _checkFastTracing() async {
    if (!_canLaunch) return;
    var key = '';
    try {
      final kernel = File('/proc/version').existsSync()
          ? (await File('/proc/version').readAsString()).trim()
          : Platform.operatingSystemVersion;
      key = '$kernel|${await File(prootPath).length()}';
      if (_fastTracingFile.existsSync()) {
        final saved = await _fastTracingFile.readAsLines();
        if (saved.length >= 2 && (saved[0] == key || saved[1].startsWith('user'))) {
          fastTracing = saved[1].endsWith('on');
          return;
        }
      }
    } catch (_) {
      // Unreadable: test again.
    }
    fastTracing = true;
    var ok = false;
    final watch = Stopwatch()..start();
    try {
      final process = await Process.start(
        prootPath,
        _prootArgs(<String>[
          '/bin/bash',
          '-c',
          r'd=$(mktemp -d) && echo misty > $d/a && ln $d/a $d/b && ln -s b $d/c && '
              r'[ "$(cat $d/c)" = misty ] && [ "$(id -u)" = 0 ] && '
              r'for i in 1 2 3 4; do (ls /usr/bin | wc -l >/dev/null) & done && wait && '
              r'grep -q Ubuntu /etc/os-release && echo MISTY_FAST_OK',
        ]),
        environment: _prootEnv,
      );
      final output = StringBuffer();
      final done = process.stdout.transform(utf8.decoder).forEach(output.write);
      unawaited(process.stderr.drain<void>());
      final code = await process.exitCode.timeout(const Duration(seconds: 12), onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      });
      await done.timeout(const Duration(seconds: 1), onTimeout: () {});
      ok = code == 0 && output.toString().contains('MISTY_FAST_OK');
    } catch (e) {
      _appendLog('[microos] fast tracing test: $e');
    }
    fastTracing = ok;
    _appendLog('[microos] fast system calls: ${ok ? 'on' : 'off, this phone needs the compatible mode'} '
        '(tested in ${watch.elapsedMilliseconds} ms)');
    try {
      await _fastTracingFile.writeAsString('$key\nauto ${ok ? 'on' : 'off'}\n');
    } catch (_) {}
  }

  /// The user's own choice (Settings → Linux). Applies to programs started
  /// from now on.
  Future<void> setFastTracing(bool value) async {
    fastTracing = value;
    _notify();
    try {
      await _fastTracingFile.writeAsString('-\nuser ${value ? 'on' : 'off'}\n');
    } catch (_) {}
  }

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

      // Before the first guest program starts; a saved answer takes no time.
      if (_hasCurrentImage) {
        await _refreshGuestScripts();
        await _checkFastTracing();
      }
      status = _hasCurrentImage ? RuntimeStatus.ready : RuntimeStatus.missing;
      stage = status == RuntimeStatus.ready
          ? 'Pre-baked Linux ready'
          : 'Pre-baked workstation needs unpacking';
      progress = status == RuntimeStatus.ready ? 1 : 0;
    } catch (e) {
      status = RuntimeStatus.failed;
      error = '$e';
    }
    // Tell the UI straight away; nothing below may hold the desktop back.
    _notify();
    if (_base == null) return;
    unawaited(_removeLeftovers());
    if (status == RuntimeStatus.ready) {
      unawaited(_afterReady());
    } else if (status == RuntimeStatus.missing) {
      // First launch: start unpacking without waiting for a tap.
      unawaited(install());
    }
  }

  /// Work that follows "ready" but must never delay it: DNS, Misty's guest
  /// commands and the background services.
  Future<void> _afterReady() async {
    await _writeGuestDns();
    await _installGuestHelpers();
    try {
      await ensureTorrentService().timeout(const Duration(seconds: 30));
    } catch (_) {
      // Logged by ensureTorrentService; the desktop does not depend on it.
    }
    // Warm up the Linux display in the background so the first tap on Chrome
    // or Blender shows the app in a couple of seconds instead of waiting for
    // Xvfb, Openbox and the X11 bridge to boot first.
    await Future<void>.delayed(const Duration(seconds: 6));
    if (isReady && !_displayRequested) {
      try {
        await ensureDisplay();
      } catch (e) {
        _appendLog('[microos] display warm-up failed: $e');
      }
    }
  }

  /// Points the guest at public DNS by writing its resolv.conf directly,
  /// which is instant, instead of starting a proot shell for it.
  Future<void> _writeGuestDns() async {
    try {
      final path = p.join(rootfsPath, 'etc', 'resolv.conf');
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      // Ubuntu ships resolv.conf as a symlink into /run; replace it with a
      // plain file so nothing is written outside the rootfs.
      if (type == FileSystemEntityType.link) await Link(path).delete();
      await File(path).writeAsString('nameserver 8.8.8.8\nnameserver 1.1.1.1\n');
      await _chmod(path, '644');
      _appendLog('[microos] guest DNS set (8.8.8.8, 1.1.1.1)');
    } catch (e) {
      _appendLog('[microos] could not set guest DNS: $e');
    }
  }

  /// Guest commands that ship with the app rather than the image, so they
  /// update with every APK: misty-show (images in the Terminal), misty-shot
  /// (web page screenshots), misty-eval (Smart Mode's Eval Lab),
  /// misty-agent-update (newest OpenCode before it opens) and an
  /// imgcat that uses misty-show.
  static const List<String> _guestHelpers = <String>[
    'misty-show',
    'misty-shot',
    'misty-eval',
    'misty-agent-update',
    'imgcat',
  ];

  /// Brings Misty's launchers in an already unpacked Linux up to date with
  /// this app (see [GuestScripts]). Runs before anything can start, and only
  /// writes files that differ.
  Future<void> _refreshGuestScripts() async {
    try {
      final files = GuestScripts.parse(await rootBundle.loadString(_setupAsset));
      var updated = 0;
      for (final MapEntry(key: guest, value: program) in GuestScripts.owned.entries) {
        final content = files[guest];
        if (content == null) continue;
        final target = File('$rootfsPath$guest');
        // Replace a link rather than write through it to a host path.
        if (FileSystemEntity.isLinkSync(target.path)) Link(target.path).deleteSync();
        if (target.existsSync() && target.readAsStringSync() == content) continue;
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(content);
        await _chmod(target.path, program ? '755' : '644');
        updated++;
      }
      final bashrc = File(p.join(rootfsPath, 'root', '.bashrc'));
      if (bashrc.existsSync()) {
        final old = bashrc.readAsStringSync();
        final next = GuestScripts.updateBashrc(old);
        if (next != old) bashrc.writeAsStringSync(next);
      }
      if (updated > 0) _appendLog('[microos] updated $updated launcher(s) in Linux');
    } catch (e) {
      _appendLog('[microos] could not update the launchers: $e');
    }
  }

  Future<void> _installGuestHelpers() async {
    for (final name in _guestHelpers) {
      try {
        final target = File(p.join(rootfsPath, 'usr', 'local', 'bin', name));
        final script = await rootBundle.loadString('assets/guest-bin/$name');
        if (await target.exists()) {
          final current = await target.readAsString();
          if (current == script) continue;
          // Never replace a real imgcat the user installed.
          if (name == 'imgcat' && !current.contains('misty-show')) continue;
        }
        await target.parent.create(recursive: true);
        await target.writeAsString(script);
        await _chmod(target.path, '755');
      } catch (e) {
        _appendLog('[microos] could not install $name: $e');
      }
    }
  }

  /// Deletes replaced images that a background delete did not finish.
  Future<void> _removeLeftovers() async {
    try {
      await for (final entry in base.list(followLinks: false)) {
        final name = p.basename(entry.path);
        // rootfs.partial is left to install(), which resumes it.
        if (name.startsWith('rootfs.trash-')) _deleteInBackground(entry.path);
      }
    } catch (_) {
      // Best effort.
    }
  }

  void _deleteInBackground(String path) {
    unawaited(
      Process.run('/system/bin/sh', <String>[
        '-c',
        r'chmod -R u+rwx "$1" 2>/dev/null; rm -rf "$1"',
        'sh',
        path,
      ]).then((_) {}, onError: (Object _) {}),
    );
  }

  /// Moves [dir] out of the way at once (a rename) and deletes it in the
  /// background, so replacing a multi-gigabyte tree never blocks.
  Future<void> _discard(Directory dir) async {
    if (!dir.existsSync()) return;
    final trash = '${p.join(base.path, 'rootfs.trash-')}${DateTime.now().microsecondsSinceEpoch}';
    await dir.rename(trash);
    _deleteInBackground(trash);
  }

  Future<void> install() async {
    if (isBusy || !Platform.isAndroid || _base == null) return;

    status = RuntimeStatus.installing;
    _provisioningFinished = false;
    error = null;
    log.clear();
    progress = 0.0;
    stage = 'Preparing storage';
    _notify();
    // The foreground service keeps Android from stopping the app while it
    // unpacks in the background.
    unawaited(_ensureBackgroundSession());

    try {
      await _extractProot();
      await _extractRootfs();

      if (_hasCurrentImage) {
        // The APK already contains the complete toolchain; nothing is
        // downloaded on the phone. Hand over to the desktop immediately.
        await _refreshGuestScripts();
        await _checkFastTracing();
        status = RuntimeStatus.ready;
        progress = 1;
        stage = 'Pre-baked Linux ready';
        _notify();
        unawaited(_afterReady());
        return;
      }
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
    } catch (e, stack) {
      status = RuntimeStatus.failed;
      error = _friendlyInstallError('$e');
      _appendLog('install failed: $e\n$stack');
    }

    _notify();
  }

  static String _friendlyInstallError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('no space left') || lower.contains('enospc')) {
      return 'Not enough free storage. Misty OS needs about 6 GB free to unpack '
          'Linux. Free up space, then tap Retry.';
    }
    return raw;
  }

  /// Unpacks a fresh copy of the image. The current one keeps working until
  /// the new one is complete and swapped in.
  Future<void> reinstall() => install();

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
    final parts = await _rootfsParts();
    // Unpack into a staging folder and move it into place only when every
    // part has finished, so a half-unpacked tree is never mistaken for a
    // working system (and an existing one keeps working meanwhile). If the
    // app was stopped part-way, parts that already finished are kept.
    final staging = Directory(p.join(base.path, 'rootfs.partial'));
    final state = File(p.join(base.path, 'rootfs.partial.state'));
    final fingerprint = '$_rootfsVersion ${parts.map((e) => '${e.$1}:${e.$2}').join(',')}';
    final finished = <String>{};
    if (staging.existsSync() && state.existsSync()) {
      final lines = await state.readAsLines();
      if (lines.isNotEmpty && lines.first == fingerprint) finished.addAll(lines.skip(1));
    }
    if (finished.isEmpty) {
      await _discard(staging);
      await staging.create(recursive: true);
      await state.writeAsString('$fingerprint\n', flush: true);
    }
    final todo = [for (final part in parts) if (!finished.contains(part.$1)) part];
    final doneBytes = parts
        .where((part) => finished.contains(part.$1))
        .fold<int>(0, (sum, part) => sum + part.$2);
    final totalBytes = parts.fold<int>(0, (sum, part) => sum + part.$2);

    stage = 'Unpacking Linux workstation';
    _notify();
    final slices = <ArchiveSlice>[
      for (final (name, expanded) in todo) await _sliceFor(name, expanded),
    ];
    _appendLog('[microos] unpacking ${slices.length} of ${parts.length} part(s): '
        '${slices.map((s) => '${s.name}${p.isWithin(base.path, s.path) ? ' (copied)' : ' (in place)'}').join(', ')}');
    var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await RootfsExtractor.extractAll(
        slices,
        staging.path,
        onPartDone: (index) {
          try {
            state.writeAsStringSync('${slices[index].name}\n', mode: FileMode.append, flush: true);
          } catch (_) {
            // Resuming is an optimisation only.
          }
        },
        onProgress: (done, total) {
          final all = doneBytes + done;
          final fraction = totalBytes == 0 ? 0.0 : (all / totalBytes).clamp(0.0, 1.0).toDouble();
          // The last percent is the swap below.
          progress = fraction * 0.99;
          stage = 'Unpacking Linux workstation · ${(fraction * 100).floor()}%';
          final now = DateTime.now();
          if (now.difference(lastNotify) >= const Duration(milliseconds: 150)) {
            lastNotify = now;
            _notify();
          }
        },
      );
    } finally {
      for (final slice in slices) {
        if (!p.isWithin(base.path, slice.path)) continue;
        try {
          await File(slice.path).delete();
        } catch (_) {
          // Not fatal.
        }
      }
    }
    if (!File(p.join(staging.path, 'etc/os-release')).existsSync()) {
      throw StateError('rootfs extraction produced no /etc/os-release');
    }

    stage = 'Finishing up';
    progress = 0.99;
    _notify();
    try {
      await File(_completePath).delete();
    } catch (_) {
      // Not there yet.
    }
    await _discard(Directory(rootfsPath));
    await staging.rename(rootfsPath);
    await File(_completePath).writeAsString(_rootfsVersion, flush: true);
    try {
      await state.delete();
    } catch (_) {
      // Not fatal.
    }
  }

  /// The parts of the image and their uncompressed sizes.
  Future<List<(String, int)>> _rootfsParts() async {
    final parts = <(String, int)>[];
    try {
      final manifest = await rootBundle.loadString(_rootfsPartsAsset);
      for (final line in const LineSplitter().convert(manifest)) {
        final fields = line.trim().split(RegExp(r'\s+'));
        if (fields.length == 2) parts.add((fields[0], int.parse(fields[1])));
      }
    } catch (_) {
      // Built before the image was split.
    }
    if (parts.isEmpty) {
      final size = int.parse((await rootBundle.loadString(_rootfsSizeAsset)).trim());
      parts.add(('rootfs.tar.zst', size));
    }
    return parts;
  }

  /// Where one part lives. Parts stored uncompressed in the APK are read in
  /// place (no copy, no extra storage); the old copy-out path remains for
  /// builds where the APK compressed them.
  Future<ArchiveSlice> _sliceFor(String name, int expanded) async {
    final asset = '$_rootfsAssetDir/$name';
    Map<String, Object?>? range;
    try {
      range = await _rootfsChannel.invokeMapMethod<String, Object?>(
        'assetRange',
        <String, Object>{'assetPath': asset},
      );
    } catch (_) {
      range = null;
    }
    final path = range?['path'];
    final offset = range?['offset'];
    final length = range?['length'];
    if (path is String && offset is num && length is num && File(path).existsSync()) {
      return ArchiveSlice(
        path: path,
        offset: offset.toInt(),
        length: length.toInt(),
        expandedBytes: expanded,
        name: name,
      );
    }
    stage = 'Preparing the Linux image';
    _notify();
    final copy = File(p.join(base.path, name));
    if (copy.existsSync()) await copy.delete();
    // AssetManager copies on a native worker thread; never load the asset
    // into the Dart heap.
    await _rootfsChannel.invokeMethod<int>('copyAssetToFile', <String, Object>{
      'assetPath': asset,
      'destinationPath': copy.path,
    });
    return ArchiveSlice(
      path: copy.path,
      offset: 0,
      length: await copy.length(),
      expandedBytes: expanded,
      name: name,
    );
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
    if (!_canLaunch) return _notReadyPty();
    unawaited(_ensureBackgroundSession());
    final pty = Pty.start(
      prootPath,
      arguments: _prootArgs(argv ?? <String>['/bin/bash', '-l']),
      environment: <String, String>{..._prootEnv, ...extraEnv},
    );
    _trackPty(pty);
    return pty;
  }

  /// Stands in for a guest process when the Linux system is not unpacked (yet):
  /// a short message instead of proot's "can't sanitize binding" error. If
  /// the files went missing behind a "ready" status, unpack them again.
  Pty _notReadyPty({bool quiet = false}) {
    if (status == RuntimeStatus.ready) {
      status = RuntimeStatus.missing;
      stage = 'Linux needs to be unpacked again';
      _notify();
      unawaited(install());
    }
    return Pty.start(
      '/system/bin/sh',
      arguments: <String>[
        '-c',
        quiet
            ? 'exit 0'
            : r'printf "\033[1mLinux is still being set up.\033[0m\r\nThis window will work as soon as unpacking finishes.\r\n"; sleep 600',
      ],
    );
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
    if (!_canLaunch) return _notReadyPty(quiet: true);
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

    // The supervisor is idempotent: it reuses a healthy desktop, restarts a
    // dead bridge and clears a stale socket. Always ask it instead of probing
    // the socket from Dart, because a probe looks like a display client and
    // used to evict the real Android view from the single-client bridge.
    _displayRequested = true;
    start();

    // A slow phone can need most of a minute for a cold start. Starting a
    // second one after 18 s, as this used to, only made the first one slower.
    var up = await _waitForDisplay(const Duration(seconds: 75));
    if (!up) {
      _appendLog('[microos] native X11 socket did not appear; restarting the display once');
      start();
      up = await _waitForDisplay(const Duration(seconds: 45));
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
        // Do not connect here: the Android view is the only display client.
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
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

  /// How far a launched program is: `starting`, `window` (mapped but still
  /// blank), `ready` (painted) or `exit CODE`; null before it reports. Written
  /// by start-browser.sh and microos-app inside the guest.
  String? launchState({required bool browser}) {
    try {
      final file = File(p.join(base.path, 'tmp', '.microos', browser ? 'browser.state' : 'app.state'));
      return file.existsSync() ? file.readAsStringSync().trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// Forgets the previous launch, so its result is never taken for the next.
  void clearLaunchState({required bool browser}) {
    try {
      final file = File(p.join(base.path, 'tmp', '.microos', browser ? 'browser.state' : 'app.state'));
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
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
    clearLaunchState(browser: true);
    final launcher = browser == 'firefox'
        ? '/usr/local/bin/start-firefox.sh'
        : '/usr/local/bin/microos-browse';
    runDetached(
      <String>[
        '/bin/bash',
        '-lc',
        // Chromium treats switches after the URL as switches too, so the
        // launcher's focus path can ignore this one while a fresh start
        // passes it straight through.
        '$launcher ${singleProcess ? '--single-process ' : ''}'
            '${_shellQuote(normalizedUrl)}',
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
    clearLaunchState(browser: app.command.contains('start-browser'));
    final displayUp = await ensureDisplay();
    if (!displayUp) {
      _appendLog(
        '[microos] ${app.title} launch blocked: the native X11 display is not healthy',
      );
      return;
    }
    runDetached(
      <String>['/bin/bash', '-lc', 'exec microos-app ${app.command}'],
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
