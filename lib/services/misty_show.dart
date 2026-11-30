import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'linux_runtime.dart';

/// One image a Linux command asked Misty to show.
@immutable
class ShownImage {
  const ShownImage({required this.hostPath, required this.guestPath});

  /// Where the file lives on Android (what Flutter reads).
  final String hostPath;

  /// The same file as Linux sees it (what the user can paste in a shell).
  final String guestPath;

  String get name => p.basename(guestPath);
}

/// One `misty-show` call: a set of images plus where they came from.
@immutable
class ShownImages {
  const ShownImages({
    required this.id,
    required this.terminalId,
    required this.title,
    required this.source,
    required this.images,
    required this.time,
  });

  final String id;

  /// `MISTY_TERM_ID` of the terminal tab that ran the command, or empty when
  /// it came from somewhere else (the Linux desktop, a cron job).
  final String terminalId;
  final String title;

  /// What produced the images: "playwright", "misty-shot", "imgcat"...
  final String source;
  final List<ShownImage> images;
  final DateTime time;

  /// Short caption for the stack under the terminal.
  String get label {
    if (title.isNotEmpty) return title;
    return switch (source.toLowerCase()) {
      '' => images.length == 1 ? 'Screenshot' : 'Screenshots',
      'playwright' => 'Browser',
      'misty-shot' => 'Web page',
      'imgcat' => 'Image',
      final other => other[0].toUpperCase() + other.substring(1),
    };
  }
}

/// The fields of one `misty-show` request file.
typedef MistyShowRequest = ({
  String terminalId,
  String title,
  String source,
  List<String> files,
});

/// Parses a request written by `misty-show`:
///
///     misty-show 1
///     term=<MISTY_TERM_ID>
///     title=<optional title>
///     source=<what made the pictures>
///     file=/root/Pictures/Screenshots/page.png
///
/// Returns null for anything else.
MistyShowRequest? parseMistyShowRequest(String text) {
  final lines = const LineSplitter().convert(text);
  if (lines.isEmpty || !lines.first.startsWith('misty-show ')) return null;
  var terminalId = '';
  var title = '';
  var source = '';
  final files = <String>[];
  for (final line in lines.skip(1)) {
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq);
    final value = line.substring(eq + 1);
    switch (key) {
      case 'term':
        terminalId = value.trim();
      case 'title':
        title = value.trim();
      case 'source':
        source = value.trim();
      case 'file':
        if (value.startsWith('/')) files.add(value);
    }
  }
  return (terminalId: terminalId, title: title, source: source, files: files);
}

/// Picks up the requests that `misty-show` (and so `imgcat`, `misty-shot` and
/// OpenCode's screenshot plugin) drops into `/tmp/misty-show` inside Linux,
/// and hands them to the terminal tab that asked.
///
/// Requests are tiny text files written atomically (a `.part` file renamed to
/// `.req`), so a reader never sees half a request. The folder is watched with
/// inotify while a terminal is open, with a slow poll as a backup for
/// kernels where PRoot's writes don't raise events.
class MistyShowService {
  MistyShowService._(this.runtime);

  static MistyShowService? _instance;

  static MistyShowService forRuntime(LinuxRuntime runtime) {
    final existing = _instance;
    if (existing != null && identical(existing.runtime, runtime)) return existing;
    existing?._stop();
    return _instance = MistyShowService._(runtime);
  }

  static const MethodChannel _session = MethodChannel('microos/session');

  final LinuxRuntime runtime;
  final StreamController<ShownImages> _batches = StreamController<ShownImages>.broadcast();
  final Map<String, DateTime> _recent = <String, DateTime>{};
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _poll;
  int _attached = 0;
  bool _scanning = false;
  bool _rescan = false;

  /// Requests arrive here in the order they were made.
  Stream<ShownImages> get batches => _batches.stream;

  /// The terminal tab that last had focus. Requests from outside any Misty
  /// terminal (no `MISTY_TERM_ID`) are shown there.
  String? focusedTerminalId;

  /// A terminal opened: start watching (counted, so several windows share it).
  void attach() {
    if (_attached++ == 0) _start();
  }

  /// A terminal closed: stop watching once none are left.
  void detach() {
    if (_attached == 0) return;
    if (--_attached == 0) _stop();
  }

  String? get spoolPath {
    try {
      return p.join(runtime.base.path, 'tmp', 'misty-show');
    } catch (_) {
      return null; // LinuxRuntime.init() has not finished.
    }
  }

  void _start() {
    final path = spoolPath;
    if (path == null) return;
    final dir = Directory(path);
    try {
      dir.createSync(recursive: true);
    } catch (_) {
      return;
    }
    _dropStale(dir);
    try {
      _watch = dir
          .watch(events: FileSystemEvent.create | FileSystemEvent.move | FileSystemEvent.modify)
          .listen((_) => unawaited(_scan()), onError: (Object _) {});
    } catch (_) {
      // No inotify: the poll below still works.
    }
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_scan()));
    unawaited(_scan());
  }

  void _stop() {
    _watch?.cancel();
    _watch = null;
    _poll?.cancel();
    _poll = null;
  }

  /// Requests left over from before any terminal was open are old news.
  void _dropStale(Directory dir) {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 2));
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final request = name.endsWith('.req') || name.endsWith('.part');
        if (request && entity.statSync().modified.isBefore(cutoff)) entity.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _scan() async {
    if (_scanning) {
      _rescan = true;
      return;
    }
    _scanning = true;
    try {
      do {
        _rescan = false;
        final path = spoolPath;
        if (path == null) return;
        final dir = Directory(path);
        if (!dir.existsSync()) return;
        final requests = <File>[];
        await for (final entity in dir.list(followLinks: false)) {
          final name = p.basename(entity.path);
          if (entity is File && name.endsWith('.req') && !name.startsWith('.')) {
            requests.add(entity);
          }
        }
        // Request names start with a nanosecond timestamp.
        requests.sort((a, b) => a.path.compareTo(b.path));
        for (final file in requests) {
          final batch = _read(file);
          try {
            file.deleteSync();
          } catch (_) {}
          if (batch != null && !_batches.isClosed) _batches.add(batch);
        }
      } while (_rescan);
    } catch (_) {
      // A vanished folder or a racing delete; the next scan catches up.
    } finally {
      _scanning = false;
    }
  }

  ShownImages? _read(File file) {
    final String text;
    try {
      text = file.readAsStringSync();
    } catch (_) {
      return null;
    }
    final request = parseMistyShowRequest(text);
    if (request == null) return null;

    final now = DateTime.now();
    _recent.removeWhere((_, at) => now.difference(at) > const Duration(seconds: 30));
    final images = <ShownImage>[];
    for (final guest in request.files) {
      final host = runtime.hostPathForGuest(guest);
      if (host == null) continue;
      final stat = File(host).statSync();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) continue;
      // The same picture shown twice in a row (a tool result and the agent's
      // own misty-show call) only appears once.
      final identity =
          '${request.terminalId}|$guest|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
      if (_recent.containsKey(identity)) continue;
      _recent[identity] = now;
      images.add(ShownImage(hostPath: host, guestPath: guest));
    }
    if (images.isEmpty) return null;
    return ShownImages(
      id: p.basenameWithoutExtension(file.path),
      terminalId: request.terminalId,
      title: request.title,
      source: request.source,
      images: List<ShownImage>.unmodifiable(images),
      time: now,
    );
  }

  /// Delivers [batch] as if `misty-show` had written it (screenshot tests).
  @visibleForTesting
  void debugShow(ShownImages batch) {
    if (!_batches.isClosed) _batches.add(batch);
  }

  /// Copies [image] into the phone's Pictures/Misty OS folder and asks
  /// Android to index it, so it shows up in Photos and Gallery. Returns the
  /// saved path.
  Future<String> saveToPhone(ShownImage image) async {
    final dir = Directory('/storage/emulated/0/Pictures/Misty OS');
    await dir.create(recursive: true);
    var target = p.join(dir.path, image.name);
    if (await File(target).exists()) {
      final source = await File(image.hostPath).length();
      final existing = await File(target).length();
      if (source != existing) {
        target = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}-${image.name}');
      }
    }
    await File(image.hostPath).copy(target);
    try {
      await _session.invokeMethod<void>('scanMedia', <String, String>{'path': target});
    } catch (_) {
      // Older builds without the scanner: the file is saved, Photos finds it
      // on its next scan.
    }
    return target;
  }
}
