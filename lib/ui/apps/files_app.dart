import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';

import '../../core/format.dart';
import '../../core/macos_design.dart';
import '../../core/theme.dart';
import '../../services/android_import.dart';
import '../../services/file_ops.dart';
import '../../services/image_clipboard.dart';
import '../../services/linux_runtime.dart';
import '../../services/misty_show.dart';
import '../drag_payload.dart';
import '../glass.dart';
import '../mac_icons.dart';
import 'terminal_images.dart';

const Color _accent = Color(0xFF0A84FF);
const Color _content = Color(0xFF1E1E20);
const Color _bar = Color(0xFF2A2A2D);
const Color _hairline = Color(0x24FFFFFF);
const Color _secondary = Color(0x99EBEBF5);
const Color _tertiary = Color(0x4DEBEBF5);
const Color _red = Color(0xFFFF453A);

/// Finder colours. The desktop window follows macOS' light appearance (the
/// supplied references); the phone presentation stays the dark iOS Files
/// look that matches the rest of the mobile shell.
class _FinderPalette {
  const _FinderPalette(this.light);

  final bool light;

  Color get fg => light ? const Color(0xFF1D1D1F) : Colors.white;
  Color get fgSecondary => light ? const Color(0xFF6E6E73) : _secondary;
  Color get fgTertiary => light ? const Color(0xFF8A8A8E) : _tertiary;
  Color get surface => light ? const Color(0xFFFFFFFF) : _content;
  Color get bar => light ? const Color(0xFFF6F5F6) : _bar;
  Color get sidebar => light ? const Color(0xFFE3E1E2) : const Color(0xFF1E1E22);
  Color get line => light ? const Color(0x1A000000) : _hairline;
  Color get selected => light ? const Color(0xFFCBC9CE) : const Color(0x21FFFFFF);
  Color get field => light ? const Color(0x0D000000) : const Color(0x1FFFFFFF);
  Color get zebra => light ? const Color(0x06000000) : const Color(0x0AFFFFFF);
  Color get toolIcon => light ? const Color(0xFF4A4A4C) : Colors.white;
  Color get sidebarIcon => light ? const Color(0xFF2E7CD6) : _accent;
}

/// A place in the sidebar (desktop) or the place strip (phone).
class _Place {
  const _Place(this.label, this.path, this.icon, this.kind);

  final String label;
  final String path;
  final IconData icon;

  /// FinderItemIcon kind for the place's own icon.
  final String kind;
}

/// Finder for the Linux filesystem and the phone's storage.
///
/// In a desktop window it is macOS Finder: a translucent sidebar of
/// favourites and locations, back/forward, an icon or list view with
/// columns, and a path bar. Full screen on a phone it reads like the Files
/// app: a large title, a search field, place pills and a roomy grid or list.
class FilesApp extends StatefulWidget {
  const FilesApp({
    super.key,
    required this.runtime,
    this.onOpenTerminal,
    this.initialPath,
  });

  final LinuxRuntime runtime;
  final ValueChanged<List<String>>? onOpenTerminal;

  /// Guest folder to open first (desktop folder icons and the Trash pass one).
  final String? initialPath;

  @override
  State<FilesApp> createState() => _FilesAppState();
}

class _FilesAppState extends State<FilesApp> {
  /// Set for every build from the available width. Only the desktop window
  /// uses the light palette.
  _FinderPalette _palette = const _FinderPalette(false);

  String _path = '/root';
  List<_FileEntry> _entries = const [];
  bool _loading = true;
  bool _listView = false;

  /// Dotfiles stay out of sight, as in Finder (Cmd-Shift-. shows them).
  bool _showHidden = false;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String? _error;
  int _request = 0;
  final List<String> _back = <String>[];
  final List<String> _forward = <String>[];

  // Selection and the shared file clipboard. Names are used inside the
  // current folder; operations build full guest paths from them.
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  // Sort order, as in Finder's View → Sort By.
  _SortField _sortField = _SortField.name;
  bool _sortAscending = true;
  bool _foldersFirst = true;

  static const _favorites = <_Place>[
    _Place('Home', '/root', Icons.home_outlined, 'home'),
    _Place('Desktop', '/root/Desktop', Icons.desktop_mac_outlined, 'folder'),
    _Place('Documents', '/root/Documents', Icons.description_outlined, 'folder'),
    _Place('Downloads', '/root/Downloads', Icons.download_for_offline_outlined, 'downloads'),
    _Place('Projects', '/root/Projects', Icons.code_rounded, 'folder'),
    _Place('Pictures', '/root/Pictures', Icons.photo_outlined, 'folder'),
  ];

  static const _locations = <_Place>[
    _Place('Phone', '/mnt/android', Icons.phone_iphone_rounded, 'phone'),
    _Place('Linux', '/', Icons.dns_outlined, 'drive'),
    _Place('Trash', FileOps.trashFiles, Icons.delete_outline_rounded, 'trash'),
  ];

  bool get _inTrash => _path == FileOps.trashFiles;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPath;
    if (initial != null && initial.startsWith('/')) _path = initial;
    // Drops elsewhere (the Dock's Trash, another Finder window) change
    // folders this window may be showing.
    FileOps.revision.addListener(_onFilesChanged);
    FileOps.clipboardRevision.addListener(_onClipboardChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant FilesApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    final initial = widget.initialPath;
    if (initial != oldWidget.initialPath && initial != null && initial.startsWith('/')) {
      _navigate(initial);
    } else if (oldWidget.runtime != widget.runtime) {
      _load();
    }
  }

  @override
  void dispose() {
    FileOps.revision.removeListener(_onFilesChanged);
    FileOps.clipboardRevision.removeListener(_onClipboardChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onFilesChanged() {
    if (mounted) _load();
  }

  void _onClipboardChanged() {
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------ places

  /// Favourites whose folder exists (Home always does).
  List<_Place> get _availableFavorites => <_Place>[
        for (final place in _favorites)
          if (place.path == '/root' || _exists(place.path)) place,
      ];

  bool _exists(String guest) {
    try {
      final host = widget.runtime.hostPathForGuest(guest);
      return host != null && FileSystemEntity.isDirectorySync(host);
    } catch (_) {
      return false;
    }
  }

  String _titleFor(String path) {
    for (final place in <_Place>[..._favorites, ..._locations]) {
      if (place.path == path) return place.label;
    }
    final name = path.substring(path.lastIndexOf('/') + 1);
    return name.isEmpty ? 'Linux' : name;
  }

  /// The path from its place down to [path], for the path bar and the
  /// phone's back button.
  List<({String label, String path, String kind})> _crumbs(String path) {
    List<({String label, String path, String kind})> under(String root, String label, String kind) {
      final crumbs = <({String label, String path, String kind})>[(label: label, path: root, kind: kind)];
      var current = root == '/' ? '' : root;
      for (final part in path.substring(root == '/' ? 0 : root.length).split('/')) {
        if (part.isEmpty) continue;
        current = '$current/$part';
        crumbs.add((label: part, path: current, kind: 'folder'));
      }
      return crumbs;
    }

    bool within(String root) => path == root || path.startsWith('$root/');
    if (within(FileOps.trashFiles)) return under(FileOps.trashFiles, 'Trash', 'trash');
    if (within('/root')) return under('/root', 'Home', 'home');
    if (within('/mnt/android')) return under('/mnt/android', 'Phone', 'phone');
    return under('/', 'Linux', 'drive');
  }

  // ------------------------------------------------------------ navigation

  void _navigate(String path) {
    if (path == _path) return;
    _back.add(_path);
    _forward.clear();
    _show(path);
  }

  void _goBack() {
    if (_back.isEmpty) return;
    _forward.add(_path);
    _show(_back.removeLast());
  }

  void _goForward() {
    if (_forward.isEmpty) return;
    _back.add(_path);
    _show(_forward.removeLast());
  }

  void _show(String path) {
    _searchController.clear();
    setState(() {
      _path = path;
      _search = '';
      _selecting = false;
      _selected.clear();
    });
    _load();
  }

  // --------------------------------------------------------------- loading

  /// Lists a folder straight from the Android side of the guest filesystem.
  ///
  /// Finder used to start a PRoot process (a login shell plus `find`) for
  /// every folder it showed, which took hundreds of milliseconds on a phone.
  /// Reading the extracted rootfs directly is near-instant; the PRoot path
  /// remains as a fallback for anything Dart cannot read.
  List<_FileEntry>? _listDirect() {
    final host = widget.runtime.hostPathForGuest(_path);
    if (host == null) return null;
    final directory = Directory(host);
    if (!directory.existsSync()) return null;
    final entries = <_FileEntry>[];
    for (final entity in directory.listSync(followLinks: false)) {
      final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
      if (name.isEmpty) continue;
      DateTime? modified;
      var size = 0;
      try {
        final stat = entity.statSync();
        modified = stat.modified;
        size = stat.size;
      } catch (_) {}
      if (entity is Link) {
        final target = widget.runtime.hostPathForGuest(
          _path == '/' ? '/$name' : '$_path/$name',
        );
        final isDirectory = target != null && FileSystemEntity.isDirectorySync(target);
        entries.add(_FileEntry(name: name, isDirectory: isDirectory, isLink: true, size: 0, modified: modified));
      } else if (entity is Directory) {
        entries.add(_FileEntry(name: name, isDirectory: true, isLink: false, size: 0, modified: modified));
      } else {
        entries.add(_FileEntry(name: name, isDirectory: false, isLink: false, size: size, modified: modified));
      }
    }
    return entries;
  }

  void _sort(List<_FileEntry> entries) {
    int compare(_FileEntry a, _FileEntry b) {
      int result;
      switch (_sortField) {
        case _SortField.name:
          result = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case _SortField.kind:
          result = _kindLabel(a).compareTo(_kindLabel(b));
        case _SortField.modified:
          final aTime = a.modified?.millisecondsSinceEpoch ?? 0;
          final bTime = b.modified?.millisecondsSinceEpoch ?? 0;
          result = aTime.compareTo(bTime);
        case _SortField.size:
          result = a.size.compareTo(b.size);
      }
      if (result == 0) {
        result = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return _sortAscending ? result : -result;
    }

    entries.sort((a, b) {
      if (_foldersFirst && a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      return compare(a, b);
    });
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });

    if (!widget.runtime.isReady) {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
          _error = 'Linux is still being set up. Your files appear here as soon as it is ready.';
        });
      }
      return;
    }

    // An empty Trash is a folder that was never made; make it.
    if (_inTrash) FileOps.ensureTrash(widget.runtime);

    List<_FileEntry>? direct;
    try {
      direct = _listDirect();
    } catch (_) {
      direct = null; // e.g. storage permission: let Linux try instead.
    }
    if (direct != null) {
      _sort(direct);
      if (mounted && request == _request) {
        setState(() {
          _entries = direct!;
          _selected.removeWhere((name) => !direct!.any((entry) => entry.name == name));
          _loading = false;
        });
      }
      return;
    }

    Pty? pty;
    StreamSubscription<List<int>>? subscription;
    final bytes = BytesBuilder(copy: false);
    final done = Completer<void>();

    try {
      const script = r'''
if [ ! -d "$1" ]; then
  printf '__MICROOS_DIRECTORY_NOT_FOUND__'
  exit 1
fi
find -- "$1" -mindepth 1 -maxdepth 1 -printf '%y\0%s\0%T@\0%f\0' 2>/dev/null
''';
      pty = widget.runtime.startShell(
        argv: <String>['/bin/bash', '-lc', script, 'microos-finder', _path],
      );
      subscription = pty.output.listen(
        bytes.add,
        onError: (Object error, StackTrace stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );

      await done.future.timeout(const Duration(seconds: 12));
      final output = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      if (output.contains('__MICROOS_DIRECTORY_NOT_FOUND__')) {
        throw StateError('This folder no longer exists or is not accessible.');
      }

      final parts = output.split('\u0000');
      final entries = <_FileEntry>[];
      for (var i = 0; i + 3 < parts.length; i += 4) {
        final type = parts[i];
        final size = int.tryParse(parts[i + 1]) ?? 0;
        final seconds = double.tryParse(parts[i + 2]);
        final name = parts[i + 3];
        if (name.isEmpty) continue;
        entries.add(_FileEntry(
          name: name,
          isDirectory: type == 'd',
          isLink: type == 'l',
          size: type == 'd' ? 0 : size,
          modified: seconds == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round()),
        ));
      }
      _sort(entries);

      if (mounted && request == _request) {
        setState(() {
          _entries = entries;
          _selected.removeWhere((name) => !entries.any((entry) => entry.name == name));
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _error = error is TimeoutException
              ? 'The folder took too long to load.'
              : error.toString().replaceFirst('Bad state: ', '');
          _loading = false;
        });
      }
    } finally {
      await subscription?.cancel();
      pty?.kill();
    }
  }

  List<_FileEntry> get _visibleEntries {
    final query = _search.trim().toLowerCase();
    final hidden = _showHidden || query.startsWith('.');
    final entries = _entries
        .where((entry) => hidden || !entry.name.startsWith('.'))
        .where((entry) => query.isEmpty || entry.name.toLowerCase().contains(query))
        .toList(growable: true);
    _sort(entries);
    return entries;
  }

  String get _statusText {
    final total = _showHidden ? _entries.length : _entries.where((e) => !e.name.startsWith('.')).length;
    final shown = _visibleEntries.length;
    String items(int n) => n == 1 ? '1 item' : '$n items';
    if (_selecting) {
      final count = _selected.length;
      return count == 0 ? 'Select items' : '$count selected';
    }
    if (_search.trim().isNotEmpty) return '$shown of ${items(total)}';
    return items(total);
  }

  // ---------------------------------------------------------- selection

  void _tapEntry(_FileEntry entry) {
    if (_selecting) {
      _toggleSelected(entry);
      return;
    }
    _open(entry);
  }

  void _enterSelection(_FileEntry entry) {
    setState(() {
      _selecting = true;
      _selected.add(entry.name);
    });
  }

  void _toggleSelected(_FileEntry entry) {
    setState(() {
      if (!_selected.remove(entry.name)) _selected.add(entry.name);
    });
  }

  void _selectAllVisible() {
    setState(() {
      _selecting = true;
      _selected
        ..clear()
        ..addAll(_visibleEntries.map((entry) => entry.name));
    });
  }

  void _clearSelection() {
    if (!_selecting && _selected.isEmpty) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  List<_FileEntry> get _selectedEntries =>
      _entries.where((entry) => _selected.contains(entry.name)).toList(growable: false);

  List<String> get _selectedPaths => _selectedEntries.map(_entryPath).toList(growable: false);

  // ------------------------------------------------------------- helpers

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes bytes';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  static const _months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _dateLabel(DateTime? t) {
    if (t == null) return '--';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final time = '${lockTime(t)} ${meridiem(t)}';
    if (day == today) return 'Today at $time';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday at $time';
    return '${_months[t.month - 1]} ${t.day}, ${t.year}';
  }

  String _kindLabel(_FileEntry entry) {
    if (entry.isDirectory) return 'Folder';
    if (entry.isLink) return 'Alias';
    final dot = entry.name.lastIndexOf('.');
    final ext = dot > 0 ? entry.name.substring(dot + 1).toLowerCase() : '';
    return switch (ext) {
      'png' => 'PNG image',
      'jpg' || 'jpeg' => 'JPEG image',
      'gif' => 'GIF image',
      'webp' => 'WebP image',
      'svg' => 'SVG image',
      'txt' => 'Plain Text',
      'md' => 'Markdown',
      'sh' => 'Shell script',
      'py' => 'Python script',
      'js' || 'mjs' => 'JavaScript',
      'ts' => 'TypeScript',
      'json' => 'JSON',
      'html' || 'htm' => 'HTML document',
      'pdf' => 'PDF document',
      'zip' || 'tar' || 'gz' || 'xz' || 'zst' => 'Archive',
      'mp3' || 'wav' || 'flac' || 'ogg' => 'Audio',
      'mp4' || 'mkv' || 'webm' || 'mov' => 'Movie',
      'apk' => 'Android app',
      'deb' => 'Debian package',
      '' => 'Document',
      _ => '${ext.toUpperCase()} file',
    };
  }

  static bool _isImage(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp');
  }

  String _entryPath(_FileEntry entry) =>
      _path == '/' ? '/${entry.name}' : '$_path/${entry.name}';

  String? _hostPath(_FileEntry entry) {
    try {
      return widget.runtime.hostPathForGuest(_entryPath(entry));
    } catch (_) {
      return null;
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(milliseconds: 1800)));
  }

  void _notifyActionError(Object error) => _notify('$error'.replaceFirst('Bad state: ', ''));

  /// Copies the picture on the Android clipboard into the current folder.
  Future<void> _pasteImage() async {
    if (_inTrash) return;
    if (!await ImageClipboard.hasImage()) {
      _notify('No image on the clipboard.');
      return;
    }
    final name = ImageClipboard.fileName();
    final guest = await ImageClipboard.uniqueGuestPath(
      widget.runtime.hostPathForGuest,
      _path,
      name,
    );
    final host = widget.runtime.hostPathForGuest(guest);
    if (host == null) {
      _notify('Can’t paste into this folder.');
      return;
    }
    if (!await ImageClipboard.saveTo(host)) {
      _notify('Couldn’t read the clipboard image.');
      return;
    }
    await _load();
    _notify('Pasted ${guest.split('/').last}');
  }

  /// Puts an image file on the Android clipboard, so it can be pasted into
  /// Photos, a chat app or anywhere else.
  Future<void> _copyImage(_FileEntry entry) async {
    final host = _hostPath(entry);
    if (host == null || !await ImageClipboard.copyFile(host)) {
      _notify('Couldn’t copy the image.');
      return;
    }
    _notify('“${entry.name}” copied to the clipboard');
  }

  // ------------------------------------------------- clipboard and batch

  void _copyPaths(List<String> paths, {required bool cut}) {
    if (paths.isEmpty) return;
    FileOps.putOnClipboard(paths, cut: cut);
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    _notify(cut
        ? 'Ready to move ${paths.length == 1 ? '1 item' : '${paths.length} items'}'
        : 'Copied ${paths.length == 1 ? '1 item' : '${paths.length} items'}');
  }

  Future<void> _pasteClipboard() async {
    if (!FileOps.clipboardHasFiles || _inTrash) return;
    final paths = FileOps.clipboard;
    final cut = FileOps.clipboardIsCut;
    try {
      if (cut) {
        await FileOps.moveInto(widget.runtime, paths, _path);
      } else {
        await FileOps.copyInto(widget.runtime, paths, _path);
      }
      FileOps.clearClipboard();
      await _load();
      _notify(cut ? 'Moved here' : 'Pasted ${paths.length == 1 ? '1 item' : '${paths.length} items'}');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _deletePaths(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      if (_inTrash) {
        final ok = await _confirm(
          title: paths.length == 1 ? 'Delete this item?' : 'Delete ${paths.length} items?',
          message: 'You can’t undo this.',
          action: 'Delete',
        );
        if (!ok) return;
        await FileOps.deleteFromTrash(
          widget.runtime,
          _selectedEntries.map((entry) => entry.name).toList(growable: false),
        );
      } else {
        await FileOps.moveToTrash(widget.runtime, paths);
      }
      _clearSelection();
      await _load();
      _notify(_inTrash ? 'Deleted' : 'Moved to the Trash');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _duplicatePaths(List<String> paths) async {
    if (paths.isEmpty || _inTrash) return;
    try {
      await FileOps.duplicate(widget.runtime, paths);
      _clearSelection();
      await _load();
      _notify('Duplicated ${paths.length == 1 ? '1 item' : '${paths.length} items'}');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _newFile() async {
    if (_inTrash) return;
    final name = await _askName('New File', 'untitled.txt');
    if (name == null) return;
    if (!_validName(name)) {
      _notify('Enter a valid file name.');
      return;
    }
    final path = _path == '/' ? '/${name.trim()}' : '$_path/${name.trim()}';
    try {
      await FileOps.createFile(widget.runtime, path);
      await _load();
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _moveSelectionTo() async {
    final paths = _selectedPaths;
    if (paths.isEmpty) return;
    final places = <_Place>[
      for (final place in <_Place>[..._availableFavorites, ..._locations])
        if (place.path != _path &&
            place.path != FileOps.trashFiles &&
            !paths.any((path) => place.path == path || place.path.startsWith('$path/')) &&
            _exists(place.path))
          place,
    ];
    if (places.isEmpty) {
      _notify('There is no other folder to move to.');
      return;
    }
    final target = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
              child: Text(
                'Move ${paths.length == 1 ? '1 item' : '${paths.length} items'} to',
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            for (final place in places)
              ListTile(
                leading: Icon(place.icon, color: _accent),
                title: Text(place.label, style: const TextStyle(color: Colors.white)),
                subtitle: Text(
                  place.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _secondary, fontSize: 11),
                ),
                onTap: () => Navigator.pop(context, place.path),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    try {
      await FileOps.moveInto(widget.runtime, paths, target);
      _clearSelection();
      await _load();
      _notify('Moved to ${_titleFor(target)}');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  bool get _isAndroid => AndroidImportService.isSupported;

  /// Android's document picker, copied into the folder that is open now.
  Future<void> _importFromAndroid({required bool folder}) async {
    if (!_isAndroid || _inTrash) return;
    var target = _path;
    var destination = widget.runtime.hostPathForGuest(target);
    // Home and the Linux tree are app-private, where Android's picker cannot
    // write. Import into Phone/Download instead and show the result there.
    if (destination == null) {
      for (final candidate in <String>['/mnt/android/Download', '/mnt/android']) {
        final host = widget.runtime.hostPathForGuest(candidate);
        if (host != null && FileSystemEntity.isDirectorySync(host)) {
          target = candidate;
          destination = host;
          break;
        }
      }
    }
    if (destination == null) {
      _notify('Phone storage is not available. Allow files access first.');
      return;
    }
    List<String> uris;
    try {
      if (folder) {
        final tree = await AndroidImportService.pickFolder();
        if (tree == null) return;
        uris = <String>[tree];
      } else {
        final picked = await AndroidImportService.pickFiles();
        if (picked == null || picked.isEmpty) return;
        uris = picked;
      }
    } catch (error) {
      _notifyActionError(error);
      return;
    }
    if (!mounted) return;

    final progress = ValueNotifier<ImportProgress?>(null);
    final ready = Completer<void>();
    var cancelled = false;
    BuildContext? sheetContext;
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        sheetContext = dialogContext;
        if (!ready.isCompleted) ready.complete();
        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: const Color(0xFF23262C),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                child: ValueListenableBuilder<ImportProgress?>(
                  valueListenable: progress,
                  builder: (context, value, _) {
                    final name = value?.name ?? '';
                    final files = value?.files ?? 0;
                    final folders = value?.folders ?? 0;
                    final bytes = value?.bytes ?? 0;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.add_to_drive_rounded, color: _accent, size: 30),
                        const SizedBox(height: 10),
                        const Text(
                          'Copying from Android',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          folder ? 'Folder and contents' : '${uris.length} selected',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _secondary, fontSize: 12),
                        ),
                        const SizedBox(height: 14),
                        const LinearProgressIndicator(minHeight: 3),
                        const SizedBox(height: 10),
                        Text(
                          name.isEmpty ? 'Preparing…' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$files files · $folders folders · ${formatImportBytes(bytes)}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _secondary, fontSize: 11),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () {
                            cancelled = true;
                            unawaited(AndroidImportService.cancel());
                            Navigator.of(dialogContext).pop();
                          },
                          style: TextButton.styleFrom(foregroundColor: _secondary),
                          child: const Text('Cancel', style: TextStyle(fontSize: 13)),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
    await ready.future;
    ImportSummary? summary;
    Object? failure;
    try {
      summary = await AndroidImportService.copy(
        uris: uris,
        destination: destination,
        onProgress: (value) {
          if (!cancelled) progress.value = value;
        },
      );
    } catch (error) {
      failure = error;
    }
    // The Cancel button may already have closed the sheet; only pop when the
    // copy finished on its own.
    if (!cancelled && sheetContext != null && sheetContext!.mounted) {
      Navigator.of(sheetContext!).pop();
    }
    await dialog;
    progress.dispose();
    if (!mounted) return;
    await _load();
    if (cancelled) {
      _notify('Import cancelled');
      return;
    }
    if (failure != null) {
      _notifyActionError(failure);
      return;
    }
    final value = summary!;
    final count = value.total == 1 ? '1 item' : '${value.total} items';
    if (target != _path) _show(target);
    _notify('Imported $count${value.bytes > 0 ? ' · ${formatImportBytes(value.bytes)}' : ''}');
  }

  // -------------------------------------------------------- archives, preview

  static bool _isArchive(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.zip') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.tar.gz') ||
        lower.endsWith('.tgz') ||
        lower.endsWith('.tar.xz') ||
        lower.endsWith('.txz') ||
        lower.endsWith('.tar.zst');
  }

  Future<void> _compressPaths(List<String> paths) async {
    if (paths.isEmpty || _inTrash) return;
    final firstName = paths.first.split('/').last;
    final dot = firstName.lastIndexOf('.');
    final stem = dot > 0 ? firstName.substring(0, dot) : firstName;
    var suggested = paths.length == 1 ? '$stem.zip' : 'Archive.zip';
    final name = await _askName('Compress to ZIP', suggested);
    if (name == null) return;
    if (!_validName(name)) {
      _notify('Enter a valid archive name.');
      return;
    }
    final trimmed = name.trim();
    final archive = '$_path/${trimmed.toLowerCase().endsWith('.zip') ? trimmed : '$trimmed.zip'}';
    final baseNames = <String>[
      for (final path in paths)
        if (!path.contains('/')) path else path.split('/').last,
    ];
    try {
      await _runGuest(r'''
set -e
archive="$1"; dir="$2"; shift 2
if [ -e "$archive" ] || [ -L "$archive" ]; then echo "An archive with that name already exists." >&2; exit 1; fi
cd -- "$dir"
zip -r -q -- "$archive" "$@"
''', <String>[archive, _path, ...baseNames], timeout: const Duration(minutes: 10));
      _clearSelection();
      await _load();
      _notify('Compressed ${baseNames.length == 1 ? baseNames.first : '${baseNames.length} items'}');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _extractArchive(_FileEntry entry) async {
    if (entry.isDirectory || _inTrash) return;
    final lower = entry.name.toLowerCase();
    String stem = entry.name;
    for (final suffix in <String>['.tar.gz', '.tar.xz', '.tar.zst', '.tgz', '.txz', '.zip', '.tar']) {
      if (lower.endsWith(suffix)) {
        stem = entry.name.substring(0, entry.name.length - suffix.length);
        break;
      }
    }
    if (stem.isEmpty) stem = 'Extracted';
    final name = await _askName('Extract To', stem);
    if (name == null) return;
    if (!_validName(name)) {
      _notify('Enter a valid folder name.');
      return;
    }
    final source = _entryPath(entry);
    final destination = _path == '/' ? '/${name.trim()}' : '$_path/${name.trim()}';
    try {
      await _runGuest(r'''
set -e
src="$1"; dest="$2"
if [ -e "$dest" ] || [ -L "$dest" ]; then echo "A folder with that name already exists." >&2; exit 1; fi
mkdir -p -- "$dest"
case "$src" in
  *.zip)
    python3 - "$src" "$dest" <<'PY'
import os, sys, zipfile
src, dest = sys.argv[1], sys.argv[2]
root = os.path.realpath(dest)
with zipfile.ZipFile(src) as archive:
    for info in archive.infolist():
        target = os.path.realpath(os.path.join(root, info.filename))
        if target != root and not target.startswith(root + os.sep):
            raise SystemExit("The archive has an unsafe path: " + info.filename)
    archive.extractall(root)
PY
    ;;
  *)
    python3 - "$src" "$dest" <<'PY'
import os, sys, tarfile
src, dest = sys.argv[1], sys.argv[2]
root = os.path.realpath(dest)
with tarfile.open(src) as archive:
    for member in archive.getmembers():
        target = os.path.realpath(os.path.join(root, member.name))
        if target != root and not target.startswith(root + os.sep):
            raise SystemExit("The archive has an unsafe path: " + member.name)
        if member.issym() or member.islnk():
            link = os.path.realpath(
                os.path.join(root, os.path.dirname(member.name), member.linkname)
            )
            if link != root and not link.startswith(root + os.sep):
                raise SystemExit("The archive has an unsafe link: " + member.name)
    archive.extractall(root)
PY
    ;;
esac
''', <String>[source, destination], timeout: const Duration(minutes: 10));
      await _load();
      _notify('Extracted to ${name.trim()}');
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _quickLook(_FileEntry entry) async {
    if (entry.isDirectory) {
      _showInfo(entry);
      return;
    }
    final host = _hostPath(entry);
    if (host == null) {
      _notify('This file is not readable from Android.');
      return;
    }
    const limit = 256 * 1024;
    String text;
    var truncated = false;
    try {
      final file = File(host);
      final length = await file.length();
      final read = math.min(length, limit);
      final handle = await file.open();
      final bytes = await handle.read(read);
      await handle.close();
      truncated = length > limit;
      if (bytes.take(math.min(bytes.length, 8000)).contains(0)) {
        _showInfo(entry);
        return;
      }
      text = utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      _showInfo(entry);
      return;
    }
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF23262C),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                child: Row(
                  children: [
                    _EntryIcon(entry: entry, hostPath: host, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${_formatSize(entry.size)}${truncated ? ' · first 256 KB' : ''}',
                            style: const TextStyle(color: _secondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: _secondary, size: 19),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _hairline),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  child: SelectableText(
                    text.isEmpty ? 'This file is empty.' : text,
                    style: const TextStyle(
                      color: Color(0xFFE8E8ED),
                      fontSize: 11.5,
                      height: 1.42,
                      fontFamily: 'JetBrains Mono',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------- actions

  void _open(_FileEntry entry) {
    if (entry.isDirectory) {
      _navigate(_entryPath(entry));
      return;
    }
    if (_isImage(entry.name)) {
      // Pictures open in the viewer, with the folder's other pictures a
      // swipe away.
      final images = <ShownImage>[];
      var start = 0;
      for (final other in _visibleEntries) {
        if (other.isDirectory || !_isImage(other.name)) continue;
        final host = _hostPath(other);
        if (host == null) continue;
        if (identical(other, entry)) start = images.length;
        images.add(ShownImage(hostPath: host, guestPath: _entryPath(other)));
      }
      if (images.isNotEmpty) {
        unawaited(showScreenshotViewer(
          context,
          images: images,
          service: MistyShowService.forRuntime(widget.runtime),
          initialIndex: start,
        ));
        return;
      }
    }
    _showInfo(entry);
  }

  /// Moves dropped files into [folder] (a folder tile, row or sidebar item).
  Future<void> _dropInto(FileDrag drag, String folder) async {
    dropFeedback();
    try {
      if (folder == FileOps.trashFiles) {
        await FileOps.moveToTrash(widget.runtime, drag.paths);
      } else {
        await FileOps.moveInto(widget.runtime, drag.paths, folder);
      }
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MicroColors.panelSolid,
        title: Text(title, style: const TextStyle(color: MicroColors.text)),
        content: Text(message, style: const TextStyle(color: MicroColors.subtle)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action, style: const TextStyle(color: _red)),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _emptyTrash() async {
    final ok = await _confirm(
      title: 'Empty the Trash?',
      message: 'Everything in the Trash is deleted for good. You can’t undo this.',
      action: 'Empty Trash',
    );
    if (!ok) return;
    try {
      await FileOps.emptyTrash(widget.runtime);
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _runGuest(
    String script,
    List<String> args, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final pty = widget.runtime.startShell(
      argv: <String>['/bin/bash', '-lc', script, 'microos-finder', ...args],
    );
    final output = BytesBuilder(copy: false);
    final subscription = pty.output.listen(output.add);
    try {
      final code = await pty.exitCode.timeout(timeout);
      final message = utf8.decode(output.takeBytes(), allowMalformed: true).trim();
      if (code != 0) throw StateError(message.isEmpty ? 'Linux file operation failed.' : message);
    } finally {
      await subscription.cancel();
      pty.kill();
    }
  }

  Future<String?> _askName(String title, String initial) async {
    final controller = TextEditingController(text: initial);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MicroColors.panelSolid,
        title: Text(title, style: const TextStyle(color: MicroColors.text)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: MicroColors.text),
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (text) => Navigator.pop(context, text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  bool _validName(String value) =>
      value.trim().isNotEmpty && !value.contains('/') && value != '.' && value != '..';

  Future<void> _createFolder() async {
    final name = await _askName('New Folder', 'untitled folder');
    if (name == null) return;
    if (!_validName(name)) {
      _notify('Enter a valid folder name.');
      return;
    }
    final path = _path == '/' ? '/${name.trim()}' : '$_path/${name.trim()}';
    try {
      await _runGuest(r'mkdir -- "$1"', <String>[path]);
      await _load();
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _showEntryActions(_FileEntry entry) async {
    final trash = _inTrash;
    final archive = !entry.isDirectory && _isArchive(entry.name);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: _EntryIcon(entry: entry, hostPath: _hostPath(entry), size: 36),
                title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(_kindLabel(entry)),
              ),
              const Divider(height: 1),
              if (!trash)
                ListTile(
                  leading: Icon(entry.isDirectory ? Icons.folder_open_rounded : Icons.open_in_new_rounded),
                  title: const Text('Open'),
                  onTap: () => Navigator.pop(context, 'open'),
                ),
              if (trash)
                ListTile(
                  leading: const Icon(Icons.restore_rounded),
                  title: const Text('Put Back'),
                  onTap: () => Navigator.pop(context, 'restore'),
                ),
              if (!trash && !entry.isDirectory)
                ListTile(
                  leading: const Icon(Icons.visibility_rounded),
                  title: const Text('Quick Look'),
                  onTap: () => Navigator.pop(context, 'quick-look'),
                ),
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Get Info'),
                onTap: () => Navigator.pop(context, 'info'),
              ),
              if (!trash && !entry.isDirectory && _isImage(entry.name))
                ListTile(
                  leading: const Icon(Icons.image_rounded),
                  title: const Text('Copy Image'),
                  onTap: () => Navigator.pop(context, 'copy-image'),
                ),
              if (!trash && widget.onOpenTerminal != null)
                ListTile(
                  leading: const Icon(Icons.terminal_rounded),
                  title: const Text('Open in Terminal'),
                  onTap: () => Navigator.pop(context, 'terminal'),
                ),
              if (!trash)
                ListTile(
                  leading: const Icon(Icons.checklist_rounded),
                  title: const Text('Select'),
                  onTap: () => Navigator.pop(context, 'select'),
                ),
              if (!trash) ...[
                ListTile(
                  leading: const Icon(Icons.copy_all_rounded),
                  title: const Text('Copy'),
                  onTap: () => Navigator.pop(context, 'copy-files'),
                ),
                ListTile(
                  leading: const Icon(Icons.content_cut_rounded),
                  title: const Text('Cut'),
                  onTap: () => Navigator.pop(context, 'cut-files'),
                ),
                ListTile(
                  leading: const Icon(Icons.file_copy_outlined),
                  title: const Text('Duplicate'),
                  onTap: () => Navigator.pop(context, 'duplicate'),
                ),
                ListTile(
                  leading: const Icon(Icons.archive_outlined),
                  title: const Text('Compress'),
                  onTap: () => Navigator.pop(context, 'compress'),
                ),
                if (archive)
                  ListTile(
                    leading: const Icon(Icons.unarchive_outlined),
                    title: const Text('Extract'),
                    onTap: () => Navigator.pop(context, 'extract'),
                  ),
              ],
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Copy Path'),
                onTap: () => Navigator.pop(context, 'copy-path'),
              ),
              if (!trash)
                ListTile(
                  leading: const Icon(Icons.drive_file_rename_outline_rounded),
                  title: const Text('Rename'),
                  onTap: () => Navigator.pop(context, 'rename'),
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: _red),
                title: Text(trash ? 'Delete Immediately' : 'Move to Trash'),
                onTap: () => Navigator.pop(context, trash ? 'destroy' : 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final path = _entryPath(entry);
    switch (action) {
      case 'open':
        _open(entry);
      case 'info':
        _showInfo(entry);
      case 'quick-look':
        await _quickLook(entry);
      case 'copy-image':
        await _copyImage(entry);
      case 'terminal':
        final folder = entry.isDirectory ? path : (_path == '/' ? '/' : _path);
        widget.onOpenTerminal?.call(<String>[
          '/bin/bash',
          '-lc',
          r'cd -- "$1"; exec bash',
          'microos-terminal',
          folder,
        ]);
      case 'select':
        _enterSelection(entry);
      case 'copy-files':
        _copyPaths(<String>[path], cut: false);
      case 'cut-files':
        _copyPaths(<String>[path], cut: true);
      case 'duplicate':
        await _duplicatePaths(<String>[path]);
      case 'compress':
        await _compressPaths(<String>[path]);
      case 'extract':
        await _extractArchive(entry);
      case 'copy-path':
        await Clipboard.setData(ClipboardData(text: path));
        _notify('Path copied');
      case 'rename':
        final name = await _askName('Rename', entry.name);
        if (name == null) return;
        if (!_validName(name)) {
          _notify('Enter a valid name.');
          return;
        }
        final destination = _path == '/' ? '/${name.trim()}' : '$_path/${name.trim()}';
        try {
          await _runGuest(
            r'if [ -e "$2" ] || [ -L "$2" ]; then echo "A file with that name already exists." >&2; exit 1; fi; mv -- "$1" "$2"',
            <String>[path, destination],
          );
          await _load();
        } catch (error) {
          _notifyActionError(error);
        }
      case 'delete':
        try {
          // Freedesktop Trash with a .trashinfo, shared with the Linux file
          // manager; Put Back works from either side.
          await FileOps.moveToTrash(widget.runtime, <String>[path]);
          _notify('Moved “${entry.name}” to the Trash');
        } catch (error) {
          _notifyActionError(error);
        }
      case 'restore':
        try {
          await FileOps.restoreFromTrash(widget.runtime, <String>[entry.name]);
          _notify('Put back “${entry.name}”');
        } catch (error) {
          _notifyActionError(error);
        }
      case 'destroy':
        final ok = await _confirm(
          title: 'Delete “${entry.name}” immediately?',
          message: 'You can’t undo this.',
          action: 'Delete',
        );
        if (!ok) return;
        try {
          await FileOps.deleteFromTrash(widget.runtime, <String>[entry.name]);
        } catch (error) {
          _notifyActionError(error);
        }
    }
  }

  void _showInfo(_FileEntry entry) {
    final info = _inTrash ? FileOps.trashInfoFor(widget.runtime, entry.name) : null;
    final rows = <(String, String)>[
      ('Kind', _kindLabel(entry)),
      if (!entry.isDirectory) ('Size', _formatSize(entry.size)),
      ('Modified', _dateLabel(entry.modified)),
      ('Where', _inTrash ? 'Trash' : _path),
      if (info?.path != null) ('Original', info!.path!),
      if (info?.deleted != null) ('Deleted', _dateLabel(info!.deleted)),
    ];
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF2C2C2E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _EntryIcon(entry: entry, hostPath: _hostPath(entry), size: 72),
                const SizedBox(height: 10),
                Text(
                  entry.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 14),
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 78,
                          child: Text(
                            row.$1,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: _secondary, fontSize: 12.5),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SelectableText(
                            row.$2,
                            style: const TextStyle(color: Colors.white, fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------- drag & drop

  /// A drop zone for files over a folder: highlights while files hover.
  Widget _folderDropTarget({required String folder, required Widget child, BorderRadius? radius}) {
    return DragTarget<MistyDrag>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        return data is FileDrag &&
            !data.paths.contains(folder) &&
            !data.paths.any((path) => folder.startsWith('$path/'));
      },
      onAcceptWithDetails: (details) => _dropInto(details.data as FileDrag, folder),
      builder: (context, candidates, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty ? Colors.transparent : const Color(0x330A84FF),
          borderRadius: radius ?? BorderRadius.circular(8),
          border: Border.all(
            color: candidates.isEmpty ? Colors.transparent : _accent,
            width: 1.4,
          ),
        ),
        child: child,
      ),
    );
  }

  /// Wraps a file or folder so it can be picked up and dragged (to the Trash,
  /// into a folder, onto Terminal). Holding without moving opens its menu.
  Widget _draggableEntry(_FileEntry entry, Widget child) {
    final drag = FileDrag(<String>[_entryPath(entry)], label: entry.name, isDirectory: entry.isDirectory);
    return MistyDraggable(
      data: drag,
      feedback: FileDragFeedback(drag: drag),
      onMenu: (_) => _showEntryActions(entry),
      child: child,
    );
  }

  Widget _withDrop(_FileEntry entry, Widget child, {BorderRadius? radius}) {
    // In selection mode a drag would fight the checkbox taps.
    if (_selecting) return child;
    final item = _draggableEntry(entry, child);
    if (!entry.isDirectory || _inTrash) return item;
    return _folderDropTarget(folder: _entryPath(entry), radius: radius, child: item);
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        _palette = _FinderPalette(wide);
        return ColoredBox(
          color: _palette.surface,
          child: wide ? _desktopLayout() : _phoneLayout(constraints.maxWidth),
        );
      },
    );
  }

  // ------------------------------------------------------- desktop layout

  Widget _desktopLayout() {
    return Row(
      children: [
        SizedBox(
          width: Sequoia.finderSidebarWidth,
          child: ColoredBox(color: _palette.sidebar, child: _sidebar()),
        ),
        Container(width: 0.6, color: _palette.line),
        Expanded(
          child: ColoredBox(
            color: _palette.surface,
            child: Column(
              children: [
                _toolbar(),
                Expanded(child: _contentArea(wide: true, width: 0)),
                _pathBar(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sidebar() {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        8,
        _palette.light ? Sequoia.finderToolbarHeight + 2 : 14,
        8,
        12,
      ),
      children: [
        _sidebarHeader('Favourites'),
        for (final place in _availableFavorites) _sidebarRow(place),
        const SizedBox(height: 14),
        _sidebarHeader('Locations'),
        for (final place in _locations) _sidebarRow(place, secondary: true),
      ],
    );
  }

  Widget _sidebarHeader(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 5),
      child: Text(
        label,
        style: TextStyle(
          color: _palette.fgTertiary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }

  Widget _sidebarRow(_Place place, {bool secondary = false}) {
    final selected = _path == place.path;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: _folderDropTarget(
        folder: place.path,
        radius: BorderRadius.circular(6),
        child: Material(
          color: selected ? _palette.selected : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _navigate(place.path),
            child: SizedBox(
              height: 23,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Icon(
                      place.icon,
                      size: 15,
                      color: secondary ? _palette.fgSecondary : _palette.sidebarIcon,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        place.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _palette.fg,
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar() {
    final light = _palette.light;
    if (_selecting) return _selectionToolbar(light);
    return Container(
      height: light ? Sequoia.finderToolbarHeight : 50,
      padding: EdgeInsets.fromLTRB(light ? 6 : 8, 0, 8, 0),
      decoration: BoxDecoration(
        color: light ? _palette.surface : _palette.bar,
        border: light
            ? null
            : Border(bottom: BorderSide(color: _palette.line, width: 0.6)),
      ),
      child: Row(
        children: [
          _ToolButton(
            icon: Icons.chevron_left_rounded,
            tooltip: 'Back',
            iconSize: light ? 20 : 24,
            color: _palette.toolIcon,
            onTap: _back.isEmpty ? null : _goBack,
          ),
          _ToolButton(
            icon: Icons.chevron_right_rounded,
            tooltip: 'Forward',
            iconSize: light ? 20 : 24,
            color: _palette.toolIcon,
            onTap: _forward.isEmpty ? null : _goForward,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _titleFor(_path),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _palette.fg,
                fontSize: light ? 13.5 : 15,
                fontWeight: light ? FontWeight.w600 : FontWeight.w700,
                letterSpacing: -0.15,
              ),
            ),
          ),
          _ToolButton(
            icon: _showHidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            tooltip: _showHidden ? 'Hide Hidden Files' : 'Show Hidden Files',
            iconSize: 17,
            color: _palette.toolIcon,
            onTap: () => setState(() => _showHidden = !_showHidden),
          ),
          const SizedBox(width: 2),
          _ViewSwitch(
            list: _listView,
            light: light,
            onChanged: (list) => setState(() => _listView = list),
          ),
          const SizedBox(width: 4),
          if (_inTrash)
            _PillButton(
              label: 'Empty',
              destructive: true,
              color: _palette.fg,
              onTap: _loading || _entries.isEmpty ? null : _emptyTrash,
            )
          else ...[
            _ToolButton(
              icon: Icons.create_new_folder_outlined,
              tooltip: 'New Folder',
              color: _palette.toolIcon,
              onTap: _loading ? null : _createFolder,
            ),
            _ToolButton(
              icon: Icons.add_rounded,
              tooltip: 'New File or Import',
              color: _palette.toolIcon,
              onTap: _loading ? null : _showAddMenu,
            ),
          ],
          _ToolButton(
            icon: Icons.sort_rounded,
            tooltip: 'Sort By',
            color: _palette.toolIcon,
            onTap: _showSortMenu,
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: light ? 150 : 180,
            child: _searchField(compact: true),
          ),
        ],
      ),
    );
  }

  /// Toolbar shown while items are ticked: macOS-style batch actions.
  Widget _selectionToolbar(bool light) {
    final count = _selected.length;
    final trash = _inTrash;
    return Container(
      height: light ? Sequoia.finderToolbarHeight : 50,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: light ? _palette.surface : _palette.bar,
        border: light ? null : Border(bottom: BorderSide(color: _palette.line, width: 0.6)),
      ),
      child: Row(
        children: [
          TextButton(
            onPressed: _clearSelection,
            style: TextButton.styleFrom(foregroundColor: _accent),
            child: const Text('Done', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(
              count == 0 ? 'Select items' : '$count selected',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _palette.fg, fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
          _ToolButton(
            icon: Icons.select_all_rounded,
            tooltip: 'Select All',
            color: _palette.toolIcon,
            onTap: _selectAllVisible,
          ),
          _ToolButton(
            icon: Icons.copy_all_rounded,
            tooltip: 'Copy',
            color: _palette.toolIcon,
            onTap: trash || count == 0 ? null : () => _copyPaths(_selectedPaths, cut: false),
          ),
          _ToolButton(
            icon: Icons.content_cut_rounded,
            tooltip: 'Cut',
            color: _palette.toolIcon,
            onTap: trash || count == 0 ? null : () => _copyPaths(_selectedPaths, cut: true),
          ),
          _ToolButton(
            icon: Icons.drive_file_move_outlined,
            tooltip: 'Move To',
            color: _palette.toolIcon,
            onTap: trash || count == 0 ? null : _moveSelectionTo,
          ),
          _ToolButton(
            icon: Icons.archive_outlined,
            tooltip: 'Compress',
            color: _palette.toolIcon,
            onTap: trash || count == 0 ? null : () => _compressPaths(_selectedPaths),
          ),
          _ToolButton(
            icon: Icons.delete_outline_rounded,
            tooltip: trash ? 'Delete' : 'Move to Trash',
            color: _red,
            onTap: count == 0 ? null : () => _deletePaths(_selectedPaths),
          ),
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  /// The "+" menu: create, import from Android, paste.
  Future<void> _showAddMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.note_add_outlined),
              title: const Text('New File'),
              subtitle: const Text('Create an empty document'),
              onTap: () => Navigator.pop(context, 'new-file'),
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('New Folder'),
              onTap: () => Navigator.pop(context, 'new-folder'),
            ),
            if (FileOps.clipboardHasFiles)
              ListTile(
                leading: const Icon(Icons.content_paste_go_rounded),
                title: Text(FileOps.clipboardIsCut ? 'Move Here' : 'Paste Here'),
                subtitle: Text(
                  FileOps.clipboard.length == 1
                      ? '1 item on the Finder clipboard'
                      : '${FileOps.clipboard.length} items on the Finder clipboard',
                  style: TextStyle(color: _secondary, fontSize: 11.5),
                ),
                onTap: () => Navigator.pop(context, 'paste-files'),
              ),
            if (_isAndroid) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('Import Files…'),
                subtitle: Text('Any number of files from Android', style: TextStyle(color: _secondary, fontSize: 11.5)),
                onTap: () => Navigator.pop(context, 'import-files'),
              ),
              ListTile(
                leading: const Icon(Icons.drive_folder_upload_outlined),
                title: const Text('Import Folder…'),
                subtitle: Text('Whole folder, same structure', style: TextStyle(color: _secondary, fontSize: 11.5)),
                onTap: () => Navigator.pop(context, 'import-folder'),
              ),
            ],
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.content_paste_rounded),
              title: const Text('Paste Image'),
              subtitle: const Text('From Android’s clipboard'),
              onTap: () => Navigator.pop(context, 'paste-image'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'new-file':
        await _newFile();
      case 'new-folder':
        await _createFolder();
      case 'paste-files':
        await _pasteClipboard();
      case 'import-files':
        await _importFromAndroid(folder: false);
      case 'import-folder':
        await _importFromAndroid(folder: true);
      case 'paste-image':
        await _pasteImage();
    }
  }

  /// Finder's View → Sort By, plus the two display toggles.
  Future<void> _showSortMenu() async {
    Widget sortRow(_SortField field, String label, IconData icon) {
      final active = _sortField == field;
      return ListTile(
        leading: Icon(icon, size: 21),
        title: Text(label),
        trailing: active
            ? Icon(Icons.check_rounded, color: _accent)
            : null,
        onTap: () {
          setState(() {
            if (_sortField == field) {
              _sortAscending = !_sortAscending;
            } else {
              _sortField = field;
              _sortAscending = true;
            }
          });
          Navigator.pop(context);
        },
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('Sort By', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                    Text(
                      _sortAscending ? 'Ascending' : 'Descending',
                      style: const TextStyle(color: _secondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              sortRow(_SortField.name, 'Name', Icons.sort_by_alpha_rounded),
              sortRow(_SortField.kind, 'Kind', Icons.category_outlined),
              sortRow(_SortField.modified, 'Date Modified', Icons.schedule_rounded),
              sortRow(_SortField.size, 'Size', Icons.straighten_rounded),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.folder_outlined, size: 21),
                title: const Text('Folders on Top'),
                value: _foldersFirst,
                onChanged: (value) {
                  setState(() => _foldersFirst = value);
                  Navigator.pop(context);
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.visibility_outlined, size: 21),
                title: const Text('Show Hidden Files'),
                value: _showHidden,
                onChanged: (value) {
                  setState(() => _showHidden = value);
                  Navigator.pop(context);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pathBar() {
    final crumbs = _crumbs(_path);
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _palette.light ? _palette.surface : _palette.bar,
        border: Border(top: BorderSide(color: _palette.line, width: 0.6)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: _palette.fgTertiary,
                        ),
                      ),
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => _navigate(crumbs[i].path),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FinderItemIcon(kind: crumbs[i].kind, size: 14),
                            const SizedBox(width: 4),
                            Text(
                              crumbs[i].label,
                              style: TextStyle(
                                color: i == crumbs.length - 1
                                    ? _palette.fg
                                    : _palette.fgSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _statusText,
            style: TextStyle(color: _palette.fgSecondary, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _searchField({required bool compact}) {
    final light = _palette.light;
    final radius = light ? 5.0 : (compact ? 8.0 : 11.0);
    final height = compact ? (light ? 24.0 : 30.0) : 38.0;
    return SizedBox(
      height: height,
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _search = value),
        style: TextStyle(color: _palette.fg, fontSize: compact ? 12.5 : 15),
        cursorColor: _accent,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: TextStyle(color: _palette.fgSecondary, fontSize: compact ? 12.5 : 15),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: compact ? (light ? 14 : 17) : 20,
            color: _palette.fgSecondary,
          ),
          prefixIconConstraints: BoxConstraints(minWidth: compact ? (light ? 24 : 30) : 36),
          suffixIcon: _search.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.cancel_rounded, size: 16, color: _palette.fgSecondary),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                ),
          isDense: true,
          contentPadding: EdgeInsets.zero,
          filled: true,
          fillColor: _palette.field,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: const BorderSide(color: _accent, width: 1.2),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------- phone layout

  Widget _phoneLayout(double width) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _phoneHeader(),
        Expanded(child: _contentArea(wide: false, width: width)),
      ],
    );
  }

  /// Phone header while ticked items are being acted on.
  Widget _phoneSelectionHeader() {
    final count = _selected.length;
    final trash = _inTrash;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 6, 4),
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                TextButton(
                  onPressed: _clearSelection,
                  style: TextButton.styleFrom(foregroundColor: _accent),
                  child: const Text('Done', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                Expanded(
                  child: Text(
                    count == 0 ? 'Select items' : '$count selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: _selectAllVisible,
                  style: TextButton.styleFrom(foregroundColor: _accent),
                  child: const Text('Select All', style: TextStyle(fontSize: 14)),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ToolButton(
                icon: Icons.copy_all_rounded,
                tooltip: 'Copy',
                color: _accent,
                iconSize: 21,
                onTap: trash || count == 0 ? null : () => _copyPaths(_selectedPaths, cut: false),
              ),
              _ToolButton(
                icon: Icons.content_cut_rounded,
                tooltip: 'Cut',
                color: _accent,
                iconSize: 21,
                onTap: trash || count == 0 ? null : () => _copyPaths(_selectedPaths, cut: true),
              ),
              _ToolButton(
                icon: Icons.drive_file_move_outlined,
                tooltip: 'Move To',
                color: _accent,
                iconSize: 21,
                onTap: trash || count == 0 ? null : _moveSelectionTo,
              ),
              _ToolButton(
                icon: Icons.archive_outlined,
                tooltip: 'Compress',
                color: _accent,
                iconSize: 21,
                onTap: trash || count == 0 ? null : () => _compressPaths(_selectedPaths),
              ),
              _ToolButton(
                icon: Icons.delete_outline_rounded,
                tooltip: trash ? 'Delete' : 'Move to Trash',
                color: _red,
                iconSize: 21,
                onTap: count == 0 ? null : () => _deletePaths(_selectedPaths),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _phoneHeader() {
    if (_selecting) return _phoneSelectionHeader();
    final crumbs = _crumbs(_path);
    final parent = crumbs.length > 1 ? crumbs[crumbs.length - 2] : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // One row holds the folder name and the actions, like the large-title
          // header of a phone file manager. A separate action row used to float
          // above the title with an empty left half on the home screen.
          SizedBox(
            height: 46,
            child: Row(
              children: [
                if (parent != null)
                  _ToolButton(
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Back to ${parent.label}',
                    color: _accent,
                    iconSize: 26,
                    onTap: () => _navigate(parent.path),
                  )
                else
                  const SizedBox(width: 6),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      _titleFor(_path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                ),
                if (_inTrash)
                  TextButton(
                    onPressed: _loading || _entries.isEmpty ? null : _emptyTrash,
                    style: TextButton.styleFrom(foregroundColor: _red),
                    child: const Text('Empty', style: TextStyle(fontSize: 16)),
                  )
                else
                  _ToolButton(
                    icon: Icons.add_rounded,
                    tooltip: 'New File, Folder or Import',
                    color: _accent,
                    iconSize: 26,
                    onTap: _loading ? null : _showAddMenu,
                  ),
                _ToolButton(
                  icon: Icons.sort_rounded,
                  tooltip: 'Sort By',
                  color: _accent,
                  iconSize: 22,
                  onTap: _showSortMenu,
                ),
                _ToolButton(
                  icon: _listView ? Icons.grid_view_rounded : Icons.format_list_bulleted_rounded,
                  tooltip: _listView ? 'Show as Icons' : 'Show as List',
                  color: _accent,
                  iconSize: 22,
                  onTap: () => setState(() => _listView = !_listView),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 1, 10, 10),
            child: Text(_loading ? ' ' : _statusText, style: const TextStyle(color: _secondary, fontSize: 13)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _searchField(compact: false),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            // The places are wider than a phone; the last pill used to be cut
            // mid-word with no sign that the row scrolls. Fade the edge so the
            // clipped pill reads as "more to the right".
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
                stops: [0, 0.9, 1],
              ).createShader(rect),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final place in <_Place>[..._availableFavorites, ..._locations])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _folderDropTarget(
                        folder: place.path,
                        radius: BorderRadius.circular(17),
                        child: _PlacePill(
                          place: place,
                          selected: place.path == _path,
                          onTap: () => _navigate(place.path),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1, thickness: 0.6, color: _hairline),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- content

  Widget _contentArea({required bool wide, required double width}) {
    final light = _palette.light;
    if (_loading) {
      return Center(
        child: CupertinoActivityIndicator(
          color: light ? const Color(0xFF8A8A8E) : Colors.white70,
          radius: 12,
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return _Placeholder(
        light: light,
        icon: Icon(
          Icons.folder_off_rounded,
          color: light ? const Color(0xFF8A8A8E) : _secondary,
          size: 54,
        ),
        title: 'Can’t open this folder',
        message: error,
        action: OutlinedButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try Again'),
        ),
      );
    }
    final entries = _visibleEntries;
    if (entries.isEmpty) {
      if (_search.trim().isNotEmpty) {
        return _Placeholder(
          light: light,
          icon: Icon(
            Icons.search_off_rounded,
            color: light ? const Color(0xFF8A8A8E) : _secondary,
            size: 54,
          ),
          title: 'No Results',
          message: 'Nothing here matches “${_search.trim()}”.',
        );
      }
      if (_inTrash) {
        return _Placeholder(
          light: light,
          icon: Image.asset('assets/icons/apps/trash.png', width: 96, height: 96),
          title: 'Trash is empty',
          message: 'Items you move to the Trash appear here until you empty it.',
        );
      }
      return _Placeholder(
        light: light,
        icon: FinderItemIcon(kind: 'folder', name: _titleFor(_path), size: 80),
        title: 'This folder is empty',
        message: wide ? 'Drop files here to move them in.' : null,
      );
    }
    if (_listView) return wide ? _columnsList(entries) : _phoneList(entries);
    return _grid(entries, wide: wide, width: width);
  }

  Widget _grid(List<_FileEntry> entries, {required bool wide, required double width}) {
    final light = _palette.light;
    final iconSize = wide ? 60.0 : 58.0;
    final delegate = wide
        ? const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 99,
            childAspectRatio: 99 / 112,
            crossAxisSpacing: 0,
            mainAxisSpacing: 0,
          )
        : SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: width < 360 ? 3 : 4,
            childAspectRatio: 0.84,
            crossAxisSpacing: 4,
            mainAxisSpacing: 10,
          );
    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: EdgeInsets.fromLTRB(
        wide ? 4 : 10,
        wide ? 13 : 14,
        wide ? 4 : 10,
        24,
      ),
      gridDelegate: delegate,
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        final selected = _selected.contains(entry.name);
        final cut = FileOps.clipboardIsCut &&
            FileOps.clipboard.contains(_entryPath(entry));
        return _withDrop(
          entry,
          Opacity(
            opacity: cut ? 0.45 : 1,
            child: _GridTile(
              entry: entry,
              hostPath: _hostPath(entry),
              iconSize: iconSize,
              light: light,
              selected: selected,
              subtitle: _inTrash
                  ? _trashOrigin(entry)
                  : entry.isDirectory
                      ? null
                      : _formatSize(entry.size),
              onTap: () => _tapEntry(entry),
              onSecondaryTap: () => _showEntryActions(entry),
            ),
          ),
          radius: BorderRadius.circular(10),
        );
      },
    );
  }

  String? _trashOrigin(_FileEntry entry) {
    final origin = FileOps.trashInfoFor(widget.runtime, entry.name).path;
    if (origin == null) return null;
    final slash = origin.lastIndexOf('/');
    final parent = slash <= 0 ? '/' : origin.substring(0, slash);
    return 'From ${_titleFor(parent)}';
  }

  /// macOS list view: Name, Date Modified, Size, Kind, with zebra rows.
  Widget _columnsList(List<_FileEntry> entries) {
    final header = TextStyle(
      color: _palette.fgSecondary,
      fontSize: 11,
      fontWeight: FontWeight.w600,
    );
    return Column(
      children: [
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _palette.line, width: 0.6)),
          ),
          child: Row(
            children: [
              Expanded(flex: 5, child: Text('Name', style: header)),
              Expanded(flex: 3, child: Text('Date Modified', style: header)),
              Expanded(flex: 2, child: Text('Size', style: header)),
              Expanded(flex: 2, child: Text('Kind', style: header)),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length,
            itemExtent: 30,
            itemBuilder: (context, i) {
              final entry = entries[i];
              final selected = _selected.contains(entry.name);
              final cut = FileOps.clipboardIsCut &&
                  FileOps.clipboard.contains(_entryPath(entry));
              final cell = TextStyle(color: _palette.fg, fontSize: 12.5);
              final dim = TextStyle(color: _palette.fgSecondary, fontSize: 12);
              return Opacity(
                opacity: cut ? 0.45 : 1,
                child: _withDrop(
                  entry,
                  Material(
                    color: selected
                        ? _accent.withValues(alpha: 0.16)
                        : (i.isOdd ? _palette.zebra : Colors.transparent),
                    child: InkWell(
                      onTap: () => _tapEntry(entry),
                      onSecondaryTap: () => _showEntryActions(entry),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            if (_selecting)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                                  size: 15,
                                  color: selected ? _accent : _palette.fgTertiary,
                                ),
                              ),
                            Expanded(
                              flex: 5,
                              child: Row(
                                children: [
                                  _EntryIcon(entry: entry, hostPath: _hostPath(entry), size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: cell),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(flex: 3, child: Text(_dateLabel(entry.modified), maxLines: 1, style: dim)),
                            Expanded(
                              flex: 2,
                              child: Text(entry.isDirectory ? '--' : _formatSize(entry.size), maxLines: 1, style: dim),
                            ),
                            Expanded(flex: 2, child: Text(_kindLabel(entry), maxLines: 1, overflow: TextOverflow.ellipsis, style: dim)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  radius: BorderRadius.zero,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Files-app list: icon, name, details, a chevron for folders.
  Widget _phoneList(List<_FileEntry> entries) {
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: entries.length,
      separatorBuilder: (context, i) => const Padding(
        padding: EdgeInsets.only(left: 70),
        child: Divider(height: 1, thickness: 0.5, color: _hairline),
      ),
      itemBuilder: (context, i) {
        final entry = entries[i];
        final details = _inTrash
            ? (_trashOrigin(entry) ?? _kindLabel(entry))
            : entry.isDirectory
                ? _dateLabel(entry.modified)
                : '${_formatSize(entry.size)} · ${_dateLabel(entry.modified)}';
        final selected = _selected.contains(entry.name);
        final cut = FileOps.clipboardIsCut &&
            FileOps.clipboard.contains(_entryPath(entry));
        return Opacity(
          opacity: cut ? 0.45 : 1,
          child: _withDrop(
            entry,
            ColoredBox(
              color: selected ? _accent.withValues(alpha: 0.18) : Colors.transparent,
              child: InkWell(
                onTap: () => _tapEntry(entry),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 42,
                        height: 42,
                        child: Center(child: _EntryIcon(entry: entry, hostPath: _hostPath(entry), size: 40)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 15.5),
                            ),
                            const SizedBox(height: 2),
                            Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _secondary, fontSize: 12.5)),
                          ],
                        ),
                      ),
                      if (_selecting)
                        Icon(
                          selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                          color: selected ? _accent : _tertiary,
                          size: 22,
                        )
                      else if (entry.isDirectory && !_inTrash)
                        const Icon(Icons.chevron_right_rounded, color: _tertiary, size: 22)
                      else
                        IconButton(
                          tooltip: 'More',
                          icon: const Icon(Icons.more_horiz_rounded, color: _secondary, size: 20),
                          onPressed: () => _showEntryActions(entry),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            radius: BorderRadius.zero,
          ),
        );
      },
    );
  }
}

// =============================================================== widgets

/// A file's icon: a thumbnail for pictures, otherwise its folder or
/// document icon.
class _EntryIcon extends StatelessWidget {
  const _EntryIcon({required this.entry, required this.hostPath, required this.size});

  final _FileEntry entry;
  final String? hostPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final host = hostPath;
    if (!entry.isDirectory && host != null && _FilesAppState._isImage(entry.name) && size >= 20) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      return Container(
        constraints: BoxConstraints(maxWidth: size, maxHeight: size),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(size < 30 ? 2 : 4),
          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 1))],
        ),
        padding: EdgeInsets.all(size < 30 ? 1 : 2),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size < 30 ? 1 : 3),
          child: Image.file(
            File(host),
            fit: BoxFit.contain,
            cacheWidth: (size * dpr).round(),
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stack) =>
                FinderItemIcon(kind: 'file', name: entry.name, size: size - 4),
          ),
        ),
      );
    }
    return FinderItemIcon(
      kind: entry.isDirectory ? 'folder' : entry.isLink ? 'link' : 'file',
      name: entry.name,
      size: size,
    );
  }
}

class _GridTile extends StatefulWidget {
  const _GridTile({
    required this.entry,
    required this.hostPath,
    required this.iconSize,
    required this.onTap,
    required this.onSecondaryTap,
    this.subtitle,
    this.light = false,
    this.selected = false,
  });

  final _FileEntry entry;
  final String? hostPath;
  final double iconSize;
  final String? subtitle;
  final VoidCallback onTap;
  final VoidCallback onSecondaryTap;
  final bool light;

  /// True while Finder's multi-select has this item ticked.
  final bool selected;

  @override
  State<_GridTile> createState() => _GridTileState();
}

class _GridTileState extends State<_GridTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final subtitle = widget.subtitle;
    final light = widget.light;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      onSecondaryTap: widget.onSecondaryTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          // macOS selection: a soft rounded plate behind the icon.
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: widget.selected
                      ? _accent.withValues(alpha: 0.3)
                      : _pressed
                          ? (light ? const Color(0x12000000) : Colors.white.withValues(alpha: 0.14))
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SizedBox(
                  width: widget.iconSize,
                  height: widget.iconSize,
                  child: Center(
                    child: _EntryIcon(entry: widget.entry, hostPath: widget.hostPath, size: widget.iconSize),
                  ),
                ),
              ),
              if (widget.selected)
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: _accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.4),
                    ),
                    child: const Icon(Icons.check_rounded, color: Colors.white, size: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 3),
          AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: EdgeInsets.symmetric(horizontal: light ? 3 : 4, vertical: 1),
            decoration: BoxDecoration(
              color: widget.selected
                  ? _accent
                  : _pressed
                      ? _accent.withValues(alpha: 0.8)
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              widget.entry.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: widget.selected || _pressed
                    ? Colors.white
                    : (light ? const Color(0xFF333333) : Colors.white),
                fontSize: light ? 13 : 11.5,
                height: 1.2,
              ),
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: light ? const Color(0xFF8A8A8E) : _secondary,
                fontSize: 10,
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = Colors.white,
    this.iconSize = 19,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: iconSize, color: onTap == null ? color.withValues(alpha: 0.3) : color),
        ),
      ),
    );
  }
}

/// Icons / List segmented control, as in Finder's toolbar.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.list, required this.onChanged, this.light = false});

  final bool list;
  final ValueChanged<bool> onChanged;
  final bool light;

  @override
  Widget build(BuildContext context) {
    Widget segment(IconData icon, bool value, String tip) {
      final selected = list == value;
      return Tooltip(
        message: tip,
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: light ? 30 : 32,
            height: light ? 20 : 24,
            decoration: BoxDecoration(
              color: light
                  ? (selected ? Colors.white : Colors.transparent)
                  : (selected ? Colors.white.withValues(alpha: 0.2) : Colors.transparent),
              borderRadius: BorderRadius.circular(light ? 4 : 6),
              boxShadow: light && selected
                  ? const [
                      BoxShadow(
                        color: Color(0x1A000000),
                        blurRadius: 2,
                        offset: Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              icon,
              size: light ? 14 : 15,
              color: light
                  ? (selected ? const Color(0xFF3A3A3C) : const Color(0xFF6E6E73))
                  : (selected ? Colors.white : _secondary),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: light ? const Color(0xFFE9E7E8) : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(light ? 6 : 8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(Icons.grid_view_rounded, false, 'as Icons'),
          segment(Icons.format_list_bulleted_rounded, true, 'as List'),
        ],
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.color = Colors.white,
  });

  final String label;
  final VoidCallback? onTap;
  final bool destructive;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final fg = destructive ? _red : color;
    return Material(
      color: fg.withValues(alpha: onTap == null ? 0.04 : 0.09),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              color: onTap == null ? fg.withValues(alpha: 0.35) : fg,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlacePill extends StatelessWidget {
  const _PlacePill({required this.place, required this.selected, required this.onTap});

  final _Place place;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? _accent : Colors.white.withValues(alpha: 0.1),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(place.icon, size: 16, color: selected ? Colors.white : _accent),
              const SizedBox(width: 6),
              Text(
                place.label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Centered icon, title and message for empty folders, the empty Trash,
/// searches with no results and errors.
class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.light = false,
  });

  final Widget icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    final action = this.action;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Opacity(opacity: 0.9, child: icon),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: light ? const Color(0xFF333333) : Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: light ? const Color(0xFF6E6E73) : _secondary,
                  fontSize: 13.5,
                  height: 1.35,
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 16),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

/// Finder's View → Sort By choices.
enum _SortField { name, kind, modified, size }

class _FileEntry {
  const _FileEntry({
    required this.name,
    required this.isDirectory,
    required this.isLink,
    required this.size,
    this.modified,
  });

  final String name;
  final bool isDirectory;
  final bool isLink;
  final int size;
  final DateTime? modified;
}
