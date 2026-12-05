import 'dart:io';

import 'package:path/path.dart' as p;

import 'linux_runtime.dart';

/// Finder's file operations done in Dart against the files that back the
/// guest, for runtimes that cannot run the guest's shell scripts (the browser
/// edition). Same rules as the scripts in [FileOps]: never overwrite, name
/// clashes become "name 2", and trashed items remember where they came from.
class DirectFileOps {
  DirectFileOps._();

  static const String trashFiles = '/root/.local/share/Trash/files';
  static const String trashInfo = '/root/.local/share/Trash/info';

  static String _host(LinuxRuntime runtime, String guest) {
    final host = runtime.hostPathForGuest(guest);
    if (host == null) throw StateError('$guest is not available');
    return host;
  }

  static bool _exists(String host) => FileSystemEntity.typeSync(host) != FileSystemEntityType.notFound;

  static void _move(String from, String to) {
    if (FileSystemEntity.isDirectorySync(from)) {
      Directory(from).renameSync(to);
    } else {
      File(from).renameSync(to);
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static void mkdir(LinuxRuntime runtime, String guest) {
    final host = _host(runtime, guest);
    if (_exists(host)) throw StateError('A file with that name already exists.');
    Directory(host).createSync();
  }

  static void rename(LinuxRuntime runtime, String from, String to) {
    final target = _host(runtime, to);
    if (_exists(target)) throw StateError('A file with that name already exists.');
    _move(_host(runtime, from), target);
  }

  static void moveToTrash(LinuxRuntime runtime, List<String> paths) {
    final files = _host(runtime, trashFiles);
    final info = _host(runtime, trashInfo);
    Directory(files).createSync(recursive: true);
    Directory(info).createSync(recursive: true);
    for (final src in paths) {
      final host = _host(runtime, src);
      if (!_exists(host)) continue;
      final name = p.posix.basename(src);
      var target = name;
      var n = 2;
      while (_exists(p.posix.join(files, target)) || _exists(p.posix.join(info, '$target.trashinfo'))) {
        target = '$name $n';
        n++;
      }
      final now = DateTime.now();
      final date = '${now.year}-${_two(now.month)}-${_two(now.day)}T${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}';
      File(p.posix.join(info, '$target.trashinfo'))
          .writeAsStringSync('[Trash Info]\nPath=${p.posix.normalize(src)}\nDeletionDate=$date\n');
      _move(host, p.posix.join(files, target));
    }
  }

  static void moveInto(LinuxRuntime runtime, List<String> paths, String folder) {
    final dest = _host(runtime, folder);
    if (!FileSystemEntity.isDirectorySync(dest)) throw StateError('Not a folder: $folder');
    for (final src in paths) {
      if (src == folder || folder.startsWith('$src/')) continue;
      if (p.posix.dirname(src) == folder) continue;
      final host = _host(runtime, src);
      if (!_exists(host)) continue;
      final name = p.posix.basename(src);
      var target = name;
      var n = 2;
      while (_exists(p.posix.join(dest, target))) {
        final dot = name.lastIndexOf('.');
        target = dot > 0 ? '${name.substring(0, dot)} $n${name.substring(dot)}' : '$name $n';
        n++;
      }
      _move(host, p.posix.join(dest, target));
    }
  }

  static void restoreFromTrash(LinuxRuntime runtime, List<String> names) {
    final files = _host(runtime, trashFiles);
    final info = _host(runtime, trashInfo);
    for (final name in names) {
      if (name.isEmpty || name.contains('/') || name == '.' || name == '..') continue;
      final src = p.posix.join(files, name);
      if (!_exists(src)) continue;
      final infoFile = File(p.posix.join(info, '$name.trashinfo'));
      var dest = '/root/$name';
      if (infoFile.existsSync()) {
        for (final line in infoFile.readAsLinesSync()) {
          if (line.startsWith('Path=') && line.length > 5) {
            try {
              dest = Uri.decodeComponent(line.substring(5));
            } catch (_) {
              dest = line.substring(5);
            }
            break;
          }
        }
      }
      Directory(_host(runtime, p.posix.dirname(dest))).createSync(recursive: true);
      var target = dest;
      var n = 2;
      while (_exists(_host(runtime, target))) {
        target = '$dest $n';
        n++;
      }
      _move(src, _host(runtime, target));
      if (infoFile.existsSync()) infoFile.deleteSync();
    }
  }

  static void deleteFromTrash(LinuxRuntime runtime, List<String> names) {
    final files = _host(runtime, trashFiles);
    final info = _host(runtime, trashInfo);
    for (final name in names) {
      if (name.isEmpty || name.contains('/') || name == '.' || name == '..') continue;
      final item = p.posix.join(files, name);
      if (FileSystemEntity.isDirectorySync(item)) {
        Directory(item).deleteSync(recursive: true);
      } else if (_exists(item)) {
        File(item).deleteSync();
      }
      final record = File(p.posix.join(info, '$name.trashinfo'));
      if (record.existsSync()) record.deleteSync();
    }
  }

  static void emptyTrash(LinuxRuntime runtime) {
    for (final guest in <String>[trashFiles, trashInfo]) {
      final dir = Directory(_host(runtime, guest));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
    }
  }
}
