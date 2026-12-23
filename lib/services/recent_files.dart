import 'dart:io';

import 'linux_runtime.dart';

/// A file changed lately, for Finder's Recents and the Start menu.
typedef RecentFile = ({String name, String folder, int size, DateTime modified});

/// The files changed last in the usual folders, newest first.
List<RecentFile> findRecentFiles(LinuxRuntime runtime, {int limit = 6}) {
  final files = <RecentFile>[];
  for (final folder in const <String>[
    '/root',
    '/root/Desktop',
    '/root/Documents',
    '/root/Downloads',
    '/root/Music',
    '/root/Notes',
    '/root/Pictures',
    '/root/Projects',
  ]) {
    try {
      final host = runtime.hostPathForGuest(folder);
      if (host == null || !Directory(host).existsSync()) continue;
      for (final entity in Directory(host).listSync(followLinks: false).take(400)) {
        if (entity is! File) continue;
        final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
        if (name.startsWith('.')) continue;
        final stat = entity.statSync();
        files.add((name: name, folder: folder, size: stat.size, modified: stat.modified));
      }
    } catch (_) {}
  }
  files.sort((a, b) => b.modified.compareTo(a.modified));
  return files.take(limit).toList();
}
