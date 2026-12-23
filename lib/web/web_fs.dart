import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// The browser build's file system: an in-memory tree that implements the
/// `dart:io` File and Directory interfaces, installed with [IOOverrides] so
/// Finder, Notes, the Terminal and every other app keep their normal file
/// code. [WebFileSystem.onChange] and [WebFileSystem.restoreEntries] let the
/// web start-up save it in IndexedDB.
///
/// Pure Dart: it also runs on the VM, which is how the unit tests exercise it.
class WebFileSystem {
  WebFileSystem() : _root = _Dir(DateTime.now());

  final _Dir _root;
  String _cwd = '/';

  /// Largest single file, and the whole store. iPhone Safari kills a tab that
  /// grows past roughly a gigabyte, and this tree lives in memory.
  static const int maxFileBytes = 25 << 20;
  static const int maxTotalBytes = 120 << 20;

  int _totalBytes = 0;
  int get totalBytes => _totalBytes;

  /// Called after every change with the absolute path that changed; [deep]
  /// means everything under it changed too (moves and deletes). The browser
  /// start-up uses it to save changes to IndexedDB.
  void Function(String path, bool deep)? onChange;

  /// Others that follow changes the same way (the folder shared with Linux).
  final List<void Function(String path, bool deep)> listeners = <void Function(String path, bool deep)>[];

  void _changed(String path, {bool deep = false}) {
    final where = absolute(path);
    onChange?.call(where, deep);
    for (final listener in listeners) {
      listener(where, deep);
    }
  }

  String get currentDirectory => _cwd;

  /// [path] as an absolute, normalised POSIX path.
  String absolute(String path) {
    final joined = p.posix.isAbsolute(path) ? path : p.posix.join(_cwd, path);
    final normal = p.posix.normalize(joined);
    return normal.isEmpty ? '/' : normal;
  }

  List<String> _parts(String path) =>
      p.posix.split(absolute(path)).where((s) => s != '/' && s.isNotEmpty).toList();

  _Node? _lookup(String path) {
    _Node node = _root;
    for (final part in _parts(path)) {
      if (node is! _Dir) return null;
      final next = node.children[part];
      if (next == null) return null;
      node = next;
    }
    return node;
  }

  _Dir? _parentDir(String path, {bool create = false}) {
    final parts = _parts(path);
    if (parts.isEmpty) return null;
    _Dir dir = _root;
    for (final part in parts.take(parts.length - 1)) {
      final next = dir.children[part];
      if (next is _Dir) {
        dir = next;
      } else if (next == null && create) {
        final made = _Dir(DateTime.now());
        dir.children[part] = made;
        dir = made;
      } else {
        return null;
      }
    }
    return dir;
  }

  String _name(String path) => p.posix.basename(absolute(path));

  FileSystemEntityType typeOf(String path) {
    final node = _lookup(path);
    if (node is _Dir) return FileSystemEntityType.directory;
    if (node is _File) return FileSystemEntityType.file;
    return FileSystemEntityType.notFound;
  }

  FileStat statOf(String path) {
    final node = _lookup(path);
    if (node == null) return _Stat.notFound();
    return _Stat(
      type: node is _Dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      modified: node.modified,
      size: node is _File ? node.bytes.length : 4096,
    );
  }

  Never _notFound(String op, String path) =>
      throw PathNotFoundException(path, const OSError('No such file or directory', 2), op);

  // ------------------------------------------------------------------ files

  Uint8List readFile(String path) {
    final node = _lookup(path);
    if (node is _File) return node.bytes;
    if (node is _Dir) {
      throw FileSystemException('Is a directory', path, const OSError('Is a directory', 21));
    }
    _notFound('Cannot open file', path);
  }

  void writeFile(String path, List<int> data, {bool append = false}) {
    final dir = _parentDir(path);
    if (dir == null) _notFound('Cannot open file', path);
    final name = _name(path);
    final existing = dir.children[name];
    if (existing is _Dir) {
      throw FileSystemException('Is a directory', path, const OSError('Is a directory', 21));
    }
    final old = existing is _File ? existing.bytes : Uint8List(0);
    final bytes = append ? (BytesBuilder(copy: false)..add(old)..add(data)).takeBytes() : Uint8List.fromList(data);
    if (bytes.length > maxFileBytes) {
      throw FileSystemException(
        'Files in the browser can be at most ${maxFileBytes >> 20} MB',
        path,
        const OSError('File too large', 27),
      );
    }
    final total = _totalBytes - old.length + bytes.length;
    if (total > maxTotalBytes) {
      throw FileSystemException(
        'Browser storage is full (${maxTotalBytes >> 20} MB). Delete some files first.',
        path,
        const OSError('No space left on device', 28),
      );
    }
    _totalBytes = total;
    dir.children[name] = _File(bytes, DateTime.now());
    dir.modified = DateTime.now();
    _changed(path);
  }

  void createFile(String path, {bool recursive = false, bool exclusive = false}) {
    final dir = _parentDir(path, create: recursive);
    if (dir == null) _notFound('Cannot create file', path);
    final name = _name(path);
    final existing = dir.children[name];
    if (existing != null) {
      if (exclusive || existing is _Dir) {
        throw PathExistsException(path, const OSError('File exists', 17), 'Cannot create file');
      }
      return;
    }
    dir.children[name] = _File(Uint8List(0), DateTime.now());
    _changed(path);
  }

  void createDirectory(String path, {bool recursive = false}) {
    if (_parts(path).isEmpty) return;
    final dir = _parentDir(path, create: recursive);
    if (dir == null) _notFound('Creation failed', path);
    final name = _name(path);
    final existing = dir.children[name];
    if (existing is _Dir) return;
    if (existing != null) {
      throw PathExistsException(path, const OSError('File exists', 17), 'Creation failed');
    }
    dir.children[name] = _Dir(DateTime.now());
    dir.modified = DateTime.now();
    _changed(path);
  }

  void delete(String path, {bool recursive = false, FileSystemEntityType? expect}) {
    final dir = _parentDir(path);
    final name = _name(path);
    final node = dir?.children[name];
    if (dir == null || node == null) _notFound('Deletion failed', path);
    if (expect == FileSystemEntityType.file && node is _Dir) {
      throw FileSystemException('Is a directory', path, const OSError('Is a directory', 21));
    }
    if (node is _Dir && node.children.isNotEmpty && !recursive) {
      throw FileSystemException('Directory not empty', path, const OSError('Directory not empty', 39));
    }
    _totalBytes -= node.byteCount;
    dir.children.remove(name);
    dir.modified = DateTime.now();
    _changed(path, deep: true);
  }

  void rename(String from, String to) {
    final fromDir = _parentDir(from);
    final node = fromDir?.children[_name(from)];
    if (fromDir == null || node == null) _notFound('Rename failed', from);
    final toDir = _parentDir(to);
    if (toDir == null) _notFound('Rename failed', to);
    final target = absolute(to);
    if (node is _Dir && (target == absolute(from) || target.startsWith('${absolute(from)}/'))) {
      throw FileSystemException('Cannot move a folder into itself', to, const OSError('Invalid argument', 22));
    }
    final replaced = toDir.children[_name(to)];
    if (replaced != null && !identical(replaced, node)) _totalBytes -= replaced.byteCount;
    fromDir.children.remove(_name(from));
    toDir.children[_name(to)] = node;
    fromDir.modified = toDir.modified = DateTime.now();
    _changed(from, deep: true);
    _changed(to, deep: true);
  }

  void copy(String from, String to) => writeFile(to, readFile(from));

  void setModified(String path, DateTime time) {
    final node = _lookup(path);
    if (node == null) _notFound('Cannot set modification time', path);
    node.modified = time;
    _changed(path);
  }

  /// Names in [path], directories first (unsorted beyond that).
  List<String> childNames(String path) {
    final node = _lookup(path);
    if (node is! _Dir) _notFound('Directory listing failed', path);
    return node.children.keys.toList();
  }

  // ---------------------------------------------------------- persistence

  /// What is stored at [path]: null when nothing is.
  WebEntry? entryAt(String path) {
    final node = _lookup(path);
    if (node == null) return null;
    return WebEntry(absolute(path), node is _Dir, node.modified, node is _File ? node.bytes : null);
  }

  /// [path] and, for a folder, everything below it.
  Iterable<WebEntry> subtree(String path) sync* {
    final entry = entryAt(path);
    if (entry == null) return;
    yield entry;
    if (!entry.isDirectory) return;
    for (final name in childNames(path)) {
      yield* subtree(p.posix.join(entry.path, name));
    }
  }

  /// Rebuilds the tree from saved [entries] (any order; folders are created
  /// as needed). Does not call [onChange].
  void restoreEntries(Iterable<WebEntry> entries) {
    final saved = onChange;
    onChange = null;
    try {
      final list = entries.toList()..sort((a, b) => a.path.length.compareTo(b.path.length));
      for (final e in list) {
        if (e.path == '/') continue;
        final dir = _parentDir(e.path, create: true);
        if (dir == null) continue;
        final name = _name(e.path);
        if (e.isDirectory) {
          final existing = dir.children[name];
          if (existing is _Dir) {
            existing.modified = e.modified;
          } else {
            dir.children[name] = _Dir(e.modified);
          }
        } else {
          final bytes = e.bytes ?? Uint8List(0);
          dir.children[name] = _File(bytes, e.modified);
          _totalBytes += bytes.length;
        }
      }
    } finally {
      onChange = saved;
    }
  }

  /// Ancestor folders of [path], outermost first (not including `/`).
  List<String> ancestors(String path) {
    final parts = _parts(path);
    return <String>[for (var i = 1; i < parts.length; i++) '/${parts.take(i).join('/')}'];
  }

  void dispose() => onChange = null;
}

/// One saved file or folder.
class WebEntry {
  const WebEntry(this.path, this.isDirectory, this.modified, this.bytes);

  final String path;
  final bool isDirectory;
  final DateTime modified;
  final Uint8List? bytes;
}

// -------------------------------------------------------------------- nodes

abstract class _Node {
  _Node(this.modified);
  DateTime modified;

  int get byteCount;
}

class _Dir extends _Node {
  _Dir(super.modified);
  final Map<String, _Node> children = <String, _Node>{};

  @override
  int get byteCount => children.values.fold(0, (sum, n) => sum + n.byteCount);
}

class _File extends _Node {
  _File(this.bytes, DateTime modified) : super(modified);
  Uint8List bytes;

  @override
  int get byteCount => bytes.length;
}

class _Stat implements FileStat {
  _Stat({required this.type, required this.modified, required this.size})
      : changed = modified,
        accessed = modified,
        mode = type == FileSystemEntityType.directory ? 0x41ED : 0x81A4;

  factory _Stat.notFound() => _Stat(
        type: FileSystemEntityType.notFound,
        modified: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        size: -1,
      );

  @override
  final DateTime changed;
  @override
  final DateTime modified;
  @override
  final DateTime accessed;
  @override
  final FileSystemEntityType type;
  @override
  final int mode;
  @override
  final int size;

  @override
  String modeString() => type == FileSystemEntityType.directory ? 'rwxr-xr-x' : 'rw-r--r--';

  @override
  String toString() => 'FileStat: type $type, modified $modified, size $size';
}

// -------------------------------------------------------- dart:io adapters

/// Routes `File(...)`, `Directory(...)` and friends to a [WebFileSystem].
final class WebIOOverrides extends IOOverrides {
  WebIOOverrides(this.fs);

  final WebFileSystem fs;

  @override
  File createFile(String path) => WebFile(fs, path);

  @override
  Directory createDirectory(String path) => WebDirectory(fs, path);

  @override
  Link createLink(String path) => _WebLink(fs, path);

  @override
  Directory getCurrentDirectory() => WebDirectory(fs, fs.currentDirectory);

  @override
  void setCurrentDirectory(String path) {
    if (fs.typeOf(path) != FileSystemEntityType.directory) {
      throw PathNotFoundException(path, const OSError('No such directory', 2), 'Cannot change directory');
    }
    fs._cwd = fs.absolute(path);
  }

  @override
  Directory getSystemTempDirectory() {
    fs.createDirectory('/tmp', recursive: true);
    return WebDirectory(fs, '/tmp');
  }

  @override
  Future<FileStat> stat(String path) async => fs.statOf(path);

  @override
  FileStat statSync(String path) => fs.statOf(path);

  @override
  Future<bool> fseIdentical(String path1, String path2) async => fs.absolute(path1) == fs.absolute(path2);

  @override
  bool fseIdenticalSync(String path1, String path2) => fs.absolute(path1) == fs.absolute(path2);

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) async => fs.typeOf(path);

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) => fs.typeOf(path);

  @override
  Stream<FileSystemEvent> fsWatch(String path, int events, bool recursive) => const Stream<FileSystemEvent>.empty();

  @override
  bool fsWatchIsSupported() => false;
}

abstract class _WebEntity implements FileSystemEntity {
  _WebEntity(this.fs, this.path);

  final WebFileSystem fs;

  @override
  final String path;

  String get _abs => fs.absolute(path);

  @override
  Uri get uri => Uri.file(path, windows: false);

  @override
  bool get isAbsolute => p.posix.isAbsolute(path);

  @override
  Directory get parent => WebDirectory(fs, p.posix.dirname(_abs));

  @override
  Future<String> resolveSymbolicLinks() async => resolveSymbolicLinksSync();

  @override
  String resolveSymbolicLinksSync() {
    if (fs.typeOf(path) == FileSystemEntityType.notFound) {
      throw PathNotFoundException(path, const OSError('No such file or directory', 2), 'Cannot resolve symbolic links');
    }
    return _abs;
  }

  @override
  Future<FileStat> stat() async => fs.statOf(path);

  @override
  FileStat statSync() => fs.statOf(path);

  @override
  Stream<FileSystemEvent> watch({int events = FileSystemEvent.all, bool recursive = false}) =>
      const Stream<FileSystemEvent>.empty();

  @override
  String toString() => "${runtimeType.toString().replaceFirst('Web', '')}: '$path'";
}

class WebFile extends _WebEntity implements File {
  WebFile(super.fs, super.path);

  @override
  File get absolute => WebFile(fs, _abs);

  @override
  Future<bool> exists() async => existsSync();

  @override
  bool existsSync() => fs.typeOf(path) == FileSystemEntityType.file;

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) async {
    createSync(recursive: recursive, exclusive: exclusive);
    return this;
  }

  @override
  void createSync({bool recursive = false, bool exclusive = false}) =>
      fs.createFile(path, recursive: recursive, exclusive: exclusive);

  @override
  Future<File> rename(String newPath) async => renameSync(newPath);

  @override
  File renameSync(String newPath) {
    fs.rename(path, newPath);
    return WebFile(fs, newPath);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    deleteSync(recursive: recursive);
    return this;
  }

  @override
  void deleteSync({bool recursive = false}) => fs.delete(path, expect: FileSystemEntityType.file);

  @override
  Future<File> copy(String newPath) async => copySync(newPath);

  @override
  File copySync(String newPath) {
    fs.copy(path, newPath);
    return WebFile(fs, newPath);
  }

  @override
  Future<int> length() async => lengthSync();

  @override
  int lengthSync() => fs.readFile(path).length;

  @override
  Future<DateTime> lastAccessed() async => lastModifiedSync();

  @override
  DateTime lastAccessedSync() => lastModifiedSync();

  @override
  Future<void> setLastAccessed(DateTime time) async {}

  @override
  void setLastAccessedSync(DateTime time) {}

  @override
  Future<DateTime> lastModified() async => lastModifiedSync();

  @override
  DateTime lastModifiedSync() {
    final stat = fs.statOf(path);
    if (stat.type == FileSystemEntityType.notFound) fs._notFound('Cannot retrieve modification time', path);
    return stat.modified;
  }

  @override
  Future<void> setLastModified(DateTime time) async => setLastModifiedSync(time);

  @override
  void setLastModifiedSync(DateTime time) => fs.setModified(path, time);

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async => openSync(mode: mode);

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) =>
      throw UnsupportedError('Random-access files are not available in the browser');

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    final bytes = fs.readFile(path);
    final from = (start ?? 0).clamp(0, bytes.length);
    final to = (end ?? bytes.length).clamp(from, bytes.length);
    const chunk = 64 * 1024;
    for (var i = from; i < to; i += chunk) {
      yield Uint8List.sublistView(bytes, i, i + chunk < to ? i + chunk : to);
    }
  }

  @override
  IOSink openWrite({FileMode mode = FileMode.write, Encoding encoding = utf8}) {
    final append = mode == FileMode.append || mode == FileMode.writeOnlyAppend;
    if (!append) fs.writeFile(path, const <int>[]);
    return _WebSink(this, encoding);
  }

  @override
  Future<Uint8List> readAsBytes() async => readAsBytesSync();

  @override
  Uint8List readAsBytesSync() => Uint8List.fromList(fs.readFile(path));

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async => readAsStringSync(encoding: encoding);

  @override
  String readAsStringSync({Encoding encoding = utf8}) => encoding.decode(fs.readFile(path));

  @override
  Future<List<String>> readAsLines({Encoding encoding = utf8}) async => readAsLinesSync(encoding: encoding);

  @override
  List<String> readAsLinesSync({Encoding encoding = utf8}) {
    final lines = const LineSplitter().convert(readAsStringSync(encoding: encoding));
    return lines;
  }

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    writeAsBytesSync(bytes, mode: mode, flush: flush);
    return this;
  }

  @override
  void writeAsBytesSync(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) =>
      fs.writeFile(path, bytes, append: mode == FileMode.append || mode == FileMode.writeOnlyAppend);

  @override
  Future<File> writeAsString(String contents,
      {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) async {
    writeAsStringSync(contents, mode: mode, encoding: encoding, flush: flush);
    return this;
  }

  @override
  void writeAsStringSync(String contents,
          {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) =>
      writeAsBytesSync(encoding.encode(contents), mode: mode);
}

class _WebSink implements IOSink {
  _WebSink(this._file, this.encoding);

  final WebFile _file;
  final Completer<void> _done = Completer<void>();

  @override
  Encoding encoding;

  @override
  void add(List<int> data) => _file.writeAsBytesSync(data, mode: FileMode.append);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    if (!_done.isCompleted) _done.completeError(error, stackTrace);
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> flush() async {}

  @override
  void write(Object? object) => add(encoding.encode('$object'));

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => write(objects.join(separator));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}

class WebDirectory extends _WebEntity implements Directory {
  WebDirectory(super.fs, super.path);

  @override
  Directory get absolute => WebDirectory(fs, _abs);

  @override
  Future<bool> exists() async => existsSync();

  @override
  bool existsSync() => fs.typeOf(path) == FileSystemEntityType.directory;

  @override
  Future<Directory> create({bool recursive = false}) async {
    createSync(recursive: recursive);
    return this;
  }

  @override
  void createSync({bool recursive = false}) => fs.createDirectory(path, recursive: recursive);

  @override
  Future<Directory> createTemp([String? prefix]) async => createTempSync(prefix);

  @override
  Directory createTempSync([String? prefix]) {
    final base = prefix ?? '';
    for (var i = 0;; i++) {
      final candidate = p.posix.join(_abs, '$base${DateTime.now().microsecondsSinceEpoch}$i');
      if (fs.typeOf(candidate) == FileSystemEntityType.notFound) {
        fs.createDirectory(candidate);
        return WebDirectory(fs, candidate);
      }
    }
  }

  @override
  Future<Directory> rename(String newPath) async => renameSync(newPath);

  @override
  Directory renameSync(String newPath) {
    fs.rename(path, newPath);
    return WebDirectory(fs, newPath);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    deleteSync(recursive: recursive);
    return this;
  }

  @override
  void deleteSync({bool recursive = false}) {
    if (fs.typeOf(path) == FileSystemEntityType.file) {
      throw FileSystemException('Not a directory', path, const OSError('Not a directory', 20));
    }
    fs.delete(path, recursive: recursive);
  }

  @override
  Stream<FileSystemEntity> list({bool recursive = false, bool followLinks = true}) =>
      Stream<FileSystemEntity>.fromIterable(listSync(recursive: recursive, followLinks: followLinks));

  @override
  List<FileSystemEntity> listSync({bool recursive = false, bool followLinks = true}) {
    final out = <FileSystemEntity>[];
    void walk(String dir) {
      for (final name in fs.childNames(dir)) {
        final child = p.posix.join(dir, name);
        if (fs.typeOf(child) == FileSystemEntityType.directory) {
          out.add(WebDirectory(fs, child));
          if (recursive) walk(child);
        } else {
          out.add(WebFile(fs, child));
        }
      }
    }

    walk(path.isEmpty ? fs.currentDirectory : path);
    return out;
  }
}

class _WebLink extends _WebEntity implements Link {
  _WebLink(super.fs, super.path);

  Never _unsupported() => throw UnsupportedError('Symbolic links are not available in the browser');

  @override
  Link get absolute => _WebLink(fs, _abs);

  @override
  Future<bool> exists() async => false;

  @override
  bool existsSync() => false;

  @override
  Future<Link> create(String target, {bool recursive = false}) async => _unsupported();

  @override
  void createSync(String target, {bool recursive = false}) => _unsupported();

  @override
  Future<Link> update(String target) async => _unsupported();

  @override
  void updateSync(String target) => _unsupported();

  @override
  Future<String> target() async => _unsupported();

  @override
  String targetSync() => _unsupported();

  @override
  Future<Link> rename(String newPath) async => _unsupported();

  @override
  Link renameSync(String newPath) => _unsupported();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async => _unsupported();

  @override
  void deleteSync({bool recursive = false}) => _unsupported();
}
