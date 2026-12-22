import 'dart:io';
import 'dart:ui' show Size;

import 'package:path/path.dart' as p;

import '../core/linux_apps.dart';
import '../platform/pty.dart';
import '../services/linux_runtime.dart';
import 'web_shell.dart';

/// The browser edition's runtime. Files live in Misty's browser file system
/// (see `web_fs.dart`) under [base]; the Terminal ([WebShellPty]) opens the
/// tab's real Linux, which shares the home folder (`linux_share.dart`). Apps
/// that need Misty's Ubuntu desktop say so instead of pretending to start.
///
/// Pure Dart, so the VM unit tests can drive it.
class WebRuntime extends LinuxRuntime {
  WebRuntime({this.basePath = '/misty'}) {
    status = RuntimeStatus.ready;
    stage = 'Browser edition';
    progress = 1;
  }

  final String basePath;

  /// Every terminal program started, newest last (for tests).
  final List<Pty> started = <Pty>[];

  @override
  Directory get base => Directory(basePath);

  @override
  bool get runsGuestScripts => false;

  @override
  bool get hasActiveSession => false;

  /// Creates the home folders a new browser gets, with a welcome note.
  void seed() {
    final home = p.posix.join(rootfsPath, 'root');
    for (final folder in <String>[
      'Desktop',
      'Documents',
      'Downloads',
      'Pictures',
      'Music',
      'Notes',
      '.local/share/Trash/files',
      '.local/share/Trash/info',
    ]) {
      Directory(p.posix.join(home, folder)).createSync(recursive: true);
    }
    Directory(p.posix.join(base.path, 'tmp')).createSync(recursive: true);
    final welcome = File(p.posix.join(home, 'Documents', 'Welcome.txt'));
    if (!welcome.existsSync()) {
      welcome.writeAsStringSync(
        'Welcome to Misty OS in your browser.\n\n'
        'Finder, Notes, Calculator and Settings work here, and your files are saved in this browser.\n'
        'The Terminal is a real 64-bit Linux (Alpine) running in this tab. Its ~/Misty folder is this one,\n'
        'so files you make in Linux show up here, and the other way round.\n'
        'Chrome and the Linux desktop run in the Android app.\n',
      );
    }
  }

  @override
  String? hostPathForGuest(String guestPath) {
    final normalized = p.posix.normalize(guestPath.isEmpty ? '/' : guestPath);
    bool under(String root) => normalized == root || normalized.startsWith('$root/');
    if (under('/proc') || under('/sys') || under('/dev') || under('/mnt/android')) return null;
    if (under('/tmp')) return '${base.path}/tmp${normalized.substring(4)}';
    return normalized == '/' ? rootfsPath : '$rootfsPath$normalized';
  }

  @override
  Future<void> init() async => seed();

  @override
  Future<void> install() async {}

  @override
  Future<void> reinstall() async {}

  @override
  Pty startShell({List<String>? argv, Map<String, String> extraEnv = const <String, String>{}}) {
    final Pty pty;
    final finderAt = argv?.indexOf('microos-finder') ?? -1;
    if (finderAt >= 0 && argv![finderAt - 1].contains('-mindepth 1')) {
      pty = ScriptPty(_listing(argv.last), arguments: argv);
    } else if (argv != null && (argv.contains('microos-finder') || argv.contains('microos-files'))) {
      pty = ScriptPty('This file operation needs Misty\'s Linux (Android app).', arguments: argv);
    } else {
      pty = WebShellPty(hostPath: hostPathForGuest, argv: argv);
    }
    started.add(pty);
    return pty;
  }

  /// Finder's `find -printf '%y\0%s\0%T@\0%f\0'` listing, from the browser file system.
  String _listing(String guestPath) {
    final host = hostPathForGuest(guestPath);
    if (host == null || !Directory(host).existsSync()) return '__MICROOS_DIRECTORY_NOT_FOUND__';
    final b = StringBuffer();
    for (final entity in Directory(host).listSync()) {
      final stat = entity.statSync();
      final type = entity is Directory ? 'd' : 'f';
      final seconds = stat.modified.millisecondsSinceEpoch / 1000;
      b.write('$type\u0000${entity is File ? stat.size : 4096}\u0000$seconds\u0000${p.posix.basename(entity.path)}\u0000');
    }
    return b.toString();
  }

  @override
  Pty runDetached(List<String> argv, {Map<String, String> extraEnv = const <String, String>{}}) =>
      ScriptPty('', arguments: argv);

  @override
  Future<void> stopSession() async {}

  @override
  Future<bool> ensureTorrentService() async => false;

  @override
  Future<bool> ensureDisplay({bool restart = false, Size? geometry}) async => false;

  @override
  Future<void> launchBrowser({String? url, String browser = 'chromium', bool singleProcess = false}) async {}

  @override
  // The app's window explains that it needs the Android app.
  Future<void> launchLinuxApp(LinuxApp app) async {}

  @override
  Future<void> controlBrowser(String action) async {}

  @override
  Future<int> repairPackages() async => 0;

  @override
  Future<void> applyGitCredentials(String token, String login) async {}

  @override
  Future<void> clearGitCredentials() async {}
}
