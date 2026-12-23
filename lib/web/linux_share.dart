import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'web_fs.dart';

/// Something the guest changed in its `~/Misty` folder.
class ShareChange {
  const ShareChange.directory(this.path)
      : data = null,
        gone = false;
  const ShareChange.file(this.path, Uint8List this.data) : gone = false;
  const ShareChange.gone(this.path)
      : data = null,
        gone = true;

  /// Relative to the shared folder, with `/` separators.
  final String path;
  final Uint8List? data;
  final bool gone;
}

/// The guest's end of the shared folder (see `web/linux/misty-linux.js`).
abstract interface class ShareGuest {
  /// Writes a file, or creates a folder when [data] is null.
  Future<void> write(String path, Uint8List? data);
  void remove(String path);
  Future<List<ShareChange>> poll();
}

/// Keeps Misty's home folder and the browser Linux's `~/Misty` the same: what
/// Finder and Notes save appears in Linux, and what Linux writes appears in
/// Finder and is saved in this browser.
class LinuxShare {
  LinuxShare({required this.fs, required this.root, required this.guest}) {
    fs.listeners.add(_onChange);
  }

  final WebFileSystem fs;

  /// Misty's home folder in [fs].
  final String root;
  final ShareGuest guest;

  /// The guest holds its own copy in memory, so very large homes are not
  /// copied in whole.
  static const int maxShared = 64 << 20;
  static const Set<String> _skipped = <String>{'node_modules', '__pycache__', '.cache'};

  bool _running = false;
  bool _applying = false;
  bool _syncing = false;
  final Map<String, bool> _dirty = <String, bool>{};

  /// Why the last guest file could not be saved, or null.
  String? problem;

  /// [path]'s name in the shared folder, or null when it is not shared.
  String? _shared(String path) {
    if (!path.startsWith('$root/')) return null;
    final relative = path.substring(root.length + 1);
    if (relative == '.local' || relative.startsWith('.local/')) return null; // the Trash
    if (relative.split('/').any(_skipped.contains)) return null;
    return relative;
  }

  /// Copies Misty's files into a guest that is about to run.
  Future<void> fill() async {
    _dirty.clear();
    var bytes = 0;
    for (final entry in fs.subtree(root)) {
      final path = _shared(entry.path);
      if (path == null) continue;
      bytes += entry.bytes?.length ?? 0;
      if (bytes > maxShared) break;
      await guest.write(path, entry.isDirectory ? null : entry.bytes);
    }
    _running = true;
  }

  void _onChange(String path, bool deep) {
    if (!_running || _applying) return;
    if (_shared(path) == null) return;
    _dirty[path] = (_dirty[path] ?? false) || deep;
  }

  /// Exchanges what changed on each side since the last call.
  Future<void> sync() async {
    if (!_running || _syncing) return;
    _syncing = true;
    try {
      final dirty = Map<String, bool>.of(_dirty);
      _dirty.clear();
      // The guest's changes first: a file both sides changed ends up as
      // Misty's version, which the person at the screen just saved.
      final changes = await guest.poll();
      _applying = true;
      try {
        for (final change in changes) {
          if (!dirty.containsKey(p.posix.join(root, change.path))) _apply(change);
        }
      } finally {
        _applying = false;
      }
      for (final path in dirty.keys.where((path) => fs.entryAt(path) == null || dirty[path]!)) {
        guest.remove(_shared(path)!);
      }
      for (final entry in dirty.entries) {
        final current = fs.entryAt(entry.key);
        if (current == null) continue;
        for (final e in entry.value ? fs.subtree(entry.key) : <WebEntry>[current]) {
          final name = _shared(e.path);
          if (name != null) await guest.write(name, e.isDirectory ? null : e.bytes);
        }
      }
    } finally {
      _syncing = false;
    }
  }

  void _apply(ShareChange change) {
    final path = p.posix.join(root, change.path);
    if (_shared(path) == null) return;
    try {
      final type = fs.typeOf(path);
      if (change.gone) {
        if (type != FileSystemEntityType.notFound) fs.delete(path, recursive: true);
      } else if (change.data == null) {
        if (type == FileSystemEntityType.file) fs.delete(path);
        fs.createDirectory(path, recursive: true);
      } else {
        if (type == FileSystemEntityType.directory) fs.delete(path, recursive: true);
        fs.createDirectory(p.posix.dirname(path), recursive: true);
        fs.writeFile(path, change.data!);
      }
      problem = null;
    } on FileSystemException catch (error) {
      problem = error.message; // too big, or this browser's storage is full
    }
  }
}
