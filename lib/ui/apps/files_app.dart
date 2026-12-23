import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../platform/pty.dart';
import '../../services/direct_file_ops.dart';
import '../../services/file_ops.dart';
import '../../services/image_clipboard.dart';
import '../../services/linux_runtime.dart';
import '../../services/misty_show.dart';
import '../../services/recent_files.dart';
import '../drag_payload.dart';
import '../glass.dart';
import '../mac_icons.dart';
import '../mac_menu.dart';
import '../window_frame.dart' show WindowChrome;
import 'terminal_images.dart';

const Color _accent = Color(0xFF0A84FF);
const Color _content = Color(0xFF1E1E20);
const Color _bar = Color(0xFF2B2A2E);
const Color _hairline = Color(0x24FFFFFF);
const Color _secondary = Color(0x99EBEBF5);
const Color _tertiary = Color(0x4DEBEBF5);
const Color _red = Color(0xFFFF453A);

/// A place in the sidebar.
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
/// macOS Finder: a translucent sidebar that runs up under the traffic lights,
/// a single toolbar, an icon or list view, and a path bar. In a narrow window
/// it is the same Finder with the sidebar folded away behind a button. On a
/// phone it follows the iPhone's Files app: a large title, a search field, a
/// three-column grid, and Recents, Home and Browse at the bottom.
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
  String _path = '/root';
  List<_FileEntry> _entries = <_FileEntry>[];
  bool _loading = true;
  bool _listView = false;

  /// Dotfiles stay out of sight, as in Finder (Cmd-Shift-. shows them).
  bool _showHidden = false;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String? _error;
  int _request = 0;

  /// Names picked with a mouse, or in the phone's Select mode.
  final Set<String> _selected = <String>{};
  bool _selecting = false;
  _Sort _sortBy = _Sort.name;

  /// Narrow layout: the sidebar slid in, the search field open.
  bool _sidebarOpen = false;
  bool _searchOpen = false;
  final FocusNode _focus = FocusNode(debugLabel: 'Finder');
  String? _lastTapped;
  DateTime _lastTap = DateTime.fromMillisecondsSinceEpoch(0);

  /// What the phone's Finder shows; everywhere else it is always the folder.
  _Page _page = _Page.folder;
  final List<String> _back = <String>[];
  final List<String> _forward = <String>[];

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

  bool get _inTrash => _page == _Page.folder && _path == FileOps.trashFiles;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPath;
    if (initial != null && initial.startsWith('/')) _path = initial;
    // Drops elsewhere (the Dock's Trash, another Finder window) change
    // folders this window may be showing.
    FileOps.revision.addListener(_onFilesChanged);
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
    _searchController.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFilesChanged() {
    if (mounted) _load();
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
    if (path == _path && _page == _Page.folder) return;
    if (path != _path && _page == _Page.folder) _back.add(_path);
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
      _page = _Page.folder;
      _search = '';
      _selected.clear();
      _selecting = false;
      _sidebarOpen = false;
      _searchOpen = false;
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
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      final old = DateTime.fromMillisecondsSinceEpoch(0);
      final order = switch (_sortBy) {
        _Sort.name => 0,
        _Sort.date => (b.modified ?? old).compareTo(a.modified ?? old),
        _Sort.size => b.size.compareTo(a.size),
        _Sort.kind => _kindLabel(a).compareTo(_kindLabel(b)),
      };
      return order != 0 ? order : a.name.toLowerCase().compareTo(b.name.toLowerCase());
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

    if (_page == _Page.recents) {
      final recent = findRecentFiles(widget.runtime, limit: 60);
      if (!mounted || request != _request) return;
      setState(() {
        _entries = <_FileEntry>[
          for (final file in recent)
            _FileEntry(
              name: file.name,
              isDirectory: false,
              isLink: false,
              size: file.size,
              modified: file.modified,
              folder: file.folder,
            ),
        ];
        _loading = false;
      });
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
    return _entries
        .where((entry) => hidden || !entry.name.startsWith('.'))
        .where((entry) => query.isEmpty || entry.name.toLowerCase().contains(query))
        .toList(growable: false);
  }

  String get _statusText {
    final total = _showHidden ? _entries.length : _entries.where((e) => !e.name.startsWith('.')).length;
    final shown = _visibleEntries.length;
    String items(int n) => n == 1 ? '1 item' : '$n items';
    if (_selected.isNotEmpty) return '${_selected.length} of ${items(total)} selected';
    if (_search.trim().isNotEmpty) return '$shown of ${items(total)}';
    return items(total);
  }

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

  String _entryPath(_FileEntry entry) {
    final folder = entry.folder ?? _path;
    return folder == '/' ? '/${entry.name}' : '$folder/${entry.name}';
  }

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

  Future<void> _runGuest(String script, List<String> args, {void Function()? direct}) async {
    if (!widget.runtime.runsGuestScripts && direct != null) {
      direct();
      return;
    }
    final pty = widget.runtime.startShell(
      argv: <String>['/bin/bash', '-lc', script, 'microos-finder', ...args],
    );
    final output = BytesBuilder(copy: false);
    final subscription = pty.output.listen(output.add);
    try {
      final code = await pty.exitCode.timeout(const Duration(seconds: 15));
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
      await _runGuest(r'mkdir -- "$1"', <String>[path], direct: () => DirectFileOps.mkdir(widget.runtime, path));
      await _load();
    } catch (error) {
      _notifyActionError(error);
    }
  }

  /// Right-click or a held finger: the item's menu, at the pointer.
  Future<void> _showEntryActions(_FileEntry entry, Offset position) async {
    final trash = _inTrash;
    // The menu acts on the whole selection when it was opened on part of it.
    final group = _selected.contains(entry.name) && _selected.length > 1;
    _groupNames = Set<String>.of(_selected);
    if (!group && !_selected.contains(entry.name)) {
      setState(() => _selected
        ..clear()
        ..add(entry.name));
    }
    final action = await showMacMenu<String>(
      context,
      position,
      title: group ? '${_selected.length} items' : entry.name,
      <MacMenuItem<String>>[
        if (trash) const MacMenuItem('Put Back', 'restore', icon: Icons.restore_rounded),
        if (!trash && !group)
          MacMenuItem('Open', 'open', icon: entry.isDirectory ? Icons.folder_open_rounded : Icons.open_in_new_rounded),
        if (!trash && !group && entry.isDirectory && widget.onOpenTerminal != null)
          const MacMenuItem('Open in Terminal', 'terminal', icon: Icons.terminal_rounded),
        if (!group) const MacMenuItem('Get Info', 'info', icon: Icons.info_outline_rounded),
        const MacMenuItem.divider(),
        if (!trash && !group) const MacMenuItem('Rename', 'rename', icon: Icons.drive_file_rename_outline_rounded),
        if (!trash && !group && !entry.isDirectory && _isImage(entry.name))
          const MacMenuItem('Copy Image', 'copy-image', icon: Icons.image_outlined),
        if (!group) const MacMenuItem('Copy Path', 'copy', icon: Icons.copy_rounded),
        const MacMenuItem.divider(),
        if (trash)
          const MacMenuItem('Delete Immediately', 'destroy', icon: Icons.delete_outline_rounded, destructive: true)
        else
          const MacMenuItem('Move to Trash', 'delete', icon: Icons.delete_outline_rounded, destructive: true),
      ],
    );
    if (mounted && !_selecting && action != 'open') setState(_selected.clear);
    if (group && action != null) {
      return _groupAction(action, _namesOf(entry, group: true));
    }
    if (!mounted || action == null) return;
    final path = _entryPath(entry);
    switch (action) {
      case 'open':
        _open(entry);
      case 'info':
        _showInfo(entry);
      case 'copy-image':
        await _copyImage(entry);
      case 'terminal':
        widget.onOpenTerminal?.call(<String>[
          '/bin/bash',
          '-lc',
          r'cd -- "$1"; exec bash',
          'microos-terminal',
          path,
        ]);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: path));
        _notify('Path copied');
      case 'rename':
        final name = await _askName('Rename', entry.name);
        if (name == null) return;
        if (!_validName(name)) {
          _notify('Enter a valid name.');
          return;
        }
        final folder = entry.folder ?? _path;
        final destination = folder == '/' ? '/${name.trim()}' : '$folder/${name.trim()}';
        try {
          await _runGuest(
            r'if [ -e "$2" ] || [ -L "$2" ]; then echo "A file with that name already exists." >&2; exit 1; fi; mv -- "$1" "$2"',
            <String>[path, destination],
            direct: () => DirectFileOps.rename(widget.runtime, path, destination),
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

  List<String> _namesOf(_FileEntry entry, {required bool group}) {
    if (!group) return <String>[entry.name];
    return <String>[
      for (final e in _entries)
        if (_groupNames.contains(e.name)) e.name,
    ];
  }

  Set<String> _groupNames = <String>{};

  /// Trash, Put Back or delete for several items at once.
  Future<void> _groupAction(String action, List<String> names) async {
    if (names.isEmpty) return;
    final paths = <String>[for (final name in names) _path == '/' ? '/$name' : '$_path/$name'];
    try {
      switch (action) {
        case 'delete':
          await FileOps.moveToTrash(widget.runtime, paths);
          _notify('Moved ${names.length} items to the Trash');
        case 'restore':
          await FileOps.restoreFromTrash(widget.runtime, names);
        case 'destroy':
          final ok = await _confirm(
            title: 'Delete ${names.length} items immediately?',
            message: 'You can’t undo this.',
            action: 'Delete',
          );
          if (ok) await FileOps.deleteFromTrash(widget.runtime, names);
      }
    } catch (error) {
      _notifyActionError(error);
    }
    if (mounted) {
      setState(() {
        _selected.clear();
        _selecting = false;
      });
    }
  }

  void _showInfo(_FileEntry entry) {
    final info = _inTrash ? FileOps.trashInfoFor(widget.runtime, entry.name) : null;
    final rows = <(String, String)>[
      ('Kind', _kindLabel(entry)),
      if (!entry.isDirectory) ('Size', _formatSize(entry.size)),
      ('Modified', _dateLabel(entry.modified)),
      ('Where', _inTrash ? 'Trash' : entry.folder ?? _path),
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
  /// into a folder, onto the desktop or Terminal), together with the rest of
  /// the selection. Holding without moving opens its menu.
  Widget _draggableEntry(_FileEntry entry, Widget child) {
    final group = _selected.contains(entry.name) && _selected.length > 1;
    final names = group ? _selected.toList() : <String>[entry.name];
    final drag = FileDrag(
      group
          ? <String>[for (final name in names) _path == '/' ? '/$name' : '$_path/$name']
          : <String>[_entryPath(entry)],
      label: group ? '${names.length} items' : entry.name,
      isDirectory: entry.isDirectory,
    );
    return MistyDraggable(
      data: drag,
      feedback: FileDragFeedback(drag: drag),
      onMenu: (position) => _showEntryActions(entry, position),
      child: child,
    );
  }

  Widget _withDrop(_FileEntry entry, Widget child, {BorderRadius? radius}) {
    final item = _draggableEntry(entry, child);
    if (!entry.isDirectory || _inTrash) return item;
    return _folderDropTarget(folder: _entryPath(entry), radius: radius, child: item);
  }

  /// A finger opens with one tap. A mouse selects, and opens on the second
  /// click; Ctrl, Shift or Command adds to the selection.
  void _tapped(_FileEntry entry, PointerDeviceKind kind) {
    _focus.requestFocus();
    final mouse = kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad;
    final keys = HardwareKeyboard.instance;
    if (_selecting || (mouse && (keys.isControlPressed || keys.isMetaPressed || keys.isShiftPressed))) {
      setState(() {
        if (!_selected.remove(entry.name)) _selected.add(entry.name);
      });
      return;
    }
    if (!mouse) {
      _open(entry);
      return;
    }
    final now = DateTime.now();
    if (_lastTapped == entry.name && now.difference(_lastTap).inMilliseconds < 450) {
      _lastTapped = null;
      _open(entry);
      return;
    }
    _lastTapped = entry.name;
    _lastTap = now;
    setState(() => _selected
      ..clear()
      ..add(entry.name));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final command = keys.isControlPressed || keys.isMetaPressed;
    final key = event.logicalKey;
    if (command && key == LogicalKeyboardKey.keyA) {
      setState(() => _selected.addAll(_visibleEntries.map((e) => e.name)));
    } else if ((key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) && _selected.isNotEmpty) {
      unawaited(_groupAction(_inTrash ? 'destroy' : 'delete', _selected.toList()));
    } else if (key == LogicalKeyboardKey.enter && _selected.length == 1) {
      for (final entry in _visibleEntries) {
        if (entry.name == _selected.first) {
          _open(entry);
          break;
        }
      }
    } else if (key == LogicalKeyboardKey.escape && _selected.isNotEmpty) {
      setState(_selected.clear);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// The menu of the folder itself: the "⋯" button, or a right-click on the
  /// empty space.
  Future<void> _folderMenu(Offset position) async {
    final action = await showMacMenu<Object>(context, position, <MacMenuItem<Object>>[
      if (_inTrash)
        MacMenuItem('Empty Trash…', 'empty', enabled: _entries.isNotEmpty, destructive: true)
      else ...[
        const MacMenuItem('New Folder', 'folder'),
        const MacMenuItem('Paste Image', 'paste'),
        if (widget.onOpenTerminal != null) const MacMenuItem('Open Terminal Here', 'terminal'),
      ],
      MacMenuItem(_selecting ? 'Done Selecting' : 'Select Items', 'select'),
      if (_touch) ...[
        const MacMenuItem.divider(),
        MacMenuItem('as Icons', 'icons', checked: !_listView),
        MacMenuItem('as List', 'list', checked: _listView),
      ],
      const MacMenuItem.divider(),
      for (final sort in _Sort.values) MacMenuItem('Sort by ${sort.label}', sort, checked: _sortBy == sort),
      const MacMenuItem.divider(),
      MacMenuItem('Show Hidden Files', 'hidden', checked: _showHidden),
    ]);
    if (!mounted || action == null) return;
    if (action is _Sort) {
      setState(() {
        _sortBy = action;
        _sort(_entries);
      });
      return;
    }
    switch (action) {
      case 'empty':
        await _emptyTrash();
      case 'folder':
        await _createFolder();
      case 'paste':
        await _pasteImage();
      case 'terminal':
        widget.onOpenTerminal?.call(<String>['/bin/bash', '-lc', r'cd -- "$1"; exec bash', 'microos-terminal', _path]);
      case 'select':
        setState(() {
          _selecting = !_selecting;
          _selected.clear();
        });
      case 'icons':
        setState(() => _listView = false);
      case 'list':
        setState(() => _listView = true);
      case 'hidden':
        setState(() => _showHidden = !_showHidden);
    }
  }

  // ---------------------------------------------------------------- build

  static const double _toolbarHeight = 52;

  @override
  Widget build(BuildContext context) {
    final chrome = WindowChrome.maybeOf(context);
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _touch = (chrome?.mobile ?? false) && constraints.maxWidth < 600 && constraints.maxHeight >= 420;
          return ColoredBox(
            color: _touch ? Colors.black : _content,
            child: constraints.maxWidth >= 600
                ? _wideLayout(chrome)
                : _touch
                ? _touchLayout(chrome!, constraints.maxWidth)
                : _narrowLayout(chrome, constraints.maxWidth, short: constraints.maxHeight < 330),
          );
        },
      ),
    );
  }

  /// The phone's Finder is on screen (see [_touchLayout]).
  bool _touch = false;

  Widget _handled(WindowChrome? chrome, Widget child) => chrome == null ? child : chrome.handle(child);

  Widget _wideLayout(WindowChrome? chrome) {
    return Row(
      children: [
        SizedBox(width: 188, child: _sidebar(chrome, lights: true)),
        Container(width: 0.8, color: Colors.black.withValues(alpha: 0.7)),
        Expanded(
          child: Column(
            children: [
              _wideToolbar(chrome),
              Expanded(child: _contentArea(wide: true, width: 0)),
              _pathBar(),
            ],
          ),
        ),
      ],
    );
  }

  /// The sidebar and, on a narrow window, what slides over the files.
  Widget _narrowLayout(WindowChrome? chrome, double width, {required bool short}) {
    return Stack(
      children: [
        Column(
          children: [
            _narrowToolbar(chrome, short: short),
            if (_searchOpen)
              Container(
                color: _bar,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
                child: _searchField(autofocus: true),
              ),
            Expanded(child: _contentArea(wide: false, width: width)),
            _pathBar(),
          ],
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_sidebarOpen,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _sidebarOpen = false),
              child: AnimatedOpacity(
                opacity: _sidebarOpen ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: const ColoredBox(color: Color(0x73000000)),
              ),
            ),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          top: 0,
          bottom: 0,
          left: _sidebarOpen ? 0 : -252,
          width: 240,
          child: ExcludeSemantics(excluding: !_sidebarOpen, child: _sidebar(chrome, lights: true)),
        ),
      ],
    );
  }

  Widget _sidebar(WindowChrome? chrome, {required bool lights}) {
    return Glass(
      tint: const Color(0xB81C1B20),
      rim: false,
      sheen: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (chrome != null && lights)
            SizedBox(
              height: _toolbarHeight,
              child: Stack(
                children: [
                  Positioned.fill(child: chrome.handle(const SizedBox.expand())),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(padding: const EdgeInsets.only(left: 8), child: chrome.lights),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 12),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(9, 2, 9, 12),
              children: [
                _sidebarHeader('Favorites'),
                for (final place in _availableFavorites) _sidebarRow(place),
                const SizedBox(height: 14),
                _sidebarHeader('Locations'),
                for (final place in _locations) _sidebarRow(place),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebarHeader(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 0, 8, 4),
      child: Text(
        label,
        style: const TextStyle(color: _tertiary, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _sidebarRow(_Place place) {
    final selected = _path == place.path;
    return _folderDropTarget(
      folder: place.path,
      radius: BorderRadius.circular(6),
      child: Material(
        color: selected ? const Color(0x29FFFFFF) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          hoverColor: const Color(0x0FFFFFFF),
          onTap: () => selected ? setState(() => _sidebarOpen = false) : _navigate(place.path),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Icon(place.icon, size: 17, color: _accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    place.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFFF0F0F2), fontSize: 13.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbarSurface(WindowChrome? chrome, {required double height, required Widget child}) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: _bar,
        border: _searchOpen
            ? null
            : Border(bottom: BorderSide(color: Colors.black.withValues(alpha: 0.6), width: 0.8)),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: _handled(chrome, const SizedBox.expand())),
          Positioned.fill(child: child),
        ],
      ),
    );
  }

  Widget _title({required bool small}) {
    // Taps and drags on the title belong to the window behind it.
    return IgnorePointer(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _titleFor(_path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFF2F2F4), fontSize: 15, fontWeight: FontWeight.w700, height: 1.15),
          ),
          if (small && !_loading)
            Text(
              _statusText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _secondary, fontSize: 11, height: 1.2),
            ),
        ],
      ),
    );
  }

  Widget _menuButton() {
    return Builder(
      builder: (context) => _ToolButton(
        icon: Icons.more_horiz_rounded,
        tooltip: 'More',
        iconSize: 20,
        onTap: () {
          final box = context.findRenderObject()! as RenderBox;
          _folderMenu(box.localToGlobal(Offset(box.size.width / 2, box.size.height + 2)));
        },
      ),
    );
  }

  Widget _wideToolbar(WindowChrome? chrome) {
    return _toolbarSurface(
      chrome,
      height: _toolbarHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            _ToolButton(
              icon: Icons.chevron_left_rounded,
              tooltip: 'Back',
              iconSize: 25,
              onTap: _back.isEmpty ? null : _goBack,
            ),
            _ToolButton(
              icon: Icons.chevron_right_rounded,
              tooltip: 'Forward',
              iconSize: 25,
              onTap: _forward.isEmpty ? null : _goForward,
            ),
            const SizedBox(width: 6),
            Expanded(child: _title(small: false)),
            if (_inTrash) ...[
              _PillButton(
                label: 'Empty',
                destructive: true,
                onTap: _loading || _entries.isEmpty ? null : _emptyTrash,
              ),
              const SizedBox(width: 8),
            ],
            _ViewSwitch(list: _listView, onChanged: (list) => setState(() => _listView = list)),
            const SizedBox(width: 6),
            _menuButton(),
            const SizedBox(width: 6),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: _searchField(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _narrowToolbar(WindowChrome? chrome, {required bool short}) {
    final crumbs = _crumbs(_path);
    final parent = crumbs.length > 1 ? crumbs[crumbs.length - 2] : null;
    return _toolbarSurface(
      chrome,
      height: short ? 42 : _toolbarHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 6),
        child: Row(
          children: [
            if (chrome != null) ...[chrome.lights, const SizedBox(width: 4)],
            if (_back.isNotEmpty || parent != null)
              _ToolButton(
                icon: Icons.chevron_left_rounded,
                tooltip: 'Back',
                iconSize: 26,
                onTap: _back.isNotEmpty ? _goBack : () => _navigate(parent!.path),
              )
            else
              _sidebarButton(),
            const SizedBox(width: 4),
            Expanded(child: _title(small: !short)),
            if (_back.isNotEmpty || parent != null) _sidebarButton(),
            if (_selecting)
              _PillButton(
                label: 'Done',
                onTap: () => setState(() {
                  _selecting = false;
                  _selected.clear();
                }),
              )
            else ...[
              _ToolButton(
                icon: _listView ? Icons.grid_view_rounded : Icons.format_list_bulleted_rounded,
                tooltip: _listView ? 'as Icons' : 'as List',
                iconSize: 19,
                onTap: () => setState(() => _listView = !_listView),
              ),
              _ToolButton(
                icon: Icons.search_rounded,
                tooltip: 'Search',
                iconSize: 20,
                onTap: () => setState(() {
                  _searchOpen = !_searchOpen;
                  if (!_searchOpen) {
                    _search = '';
                    _searchController.clear();
                  }
                }),
              ),
            ],
            _menuButton(),
          ],
        ),
      ),
    );
  }

  Widget _sidebarButton() => _ToolButton(
        icon: Icons.view_sidebar_outlined,
        // Material draws the bar on the right; Finder's is on the left.
        flip: true,
        tooltip: 'Show Sidebar',
        iconSize: 19,
        onTap: () => setState(() => _sidebarOpen = true),
      );

  Widget _pathBar() {
    final crumbs = _crumbs(_path);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: _bar,
        border: Border(top: BorderSide(color: _hairline, width: 0.6)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  children: [
                    for (var i = 0; i < crumbs.length; i++) ...[
                      if (i > 0)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 1),
                          child: Icon(Icons.chevron_right_rounded, size: 14, color: _tertiary),
                        ),
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => _navigate(crumbs[i].path),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FinderItemIcon(kind: crumbs[i].kind, size: 14),
                              const SizedBox(width: 4),
                              Text(
                                crumbs[i].label,
                                style: TextStyle(
                                  color: i == crumbs.length - 1 ? const Color(0xFFE4E4E8) : _secondary,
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
          ),
          const SizedBox(width: 10),
          Text(_loading ? '' : _statusText, style: const TextStyle(color: _secondary, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _searchField({bool autofocus = false}) {
    OutlineInputBorder border(BorderSide side) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: side);
    return SizedBox(
      height: 30,
      child: TextField(
        controller: _searchController,
        autofocus: autofocus,
        onChanged: (value) => setState(() => _search = value),
        style: const TextStyle(color: Colors.white, fontSize: 13),
        cursorColor: _accent,
        cursorHeight: 15,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: const TextStyle(color: _secondary, fontSize: 13),
          prefixIcon: const Icon(Icons.search_rounded, size: 16, color: _secondary),
          prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 30),
          suffixIconConstraints: const BoxConstraints(minWidth: 26, minHeight: 30),
          suffixIcon: _search.isEmpty
              ? null
              : GestureDetector(
                  onTap: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                  child: const Icon(Icons.cancel_rounded, size: 15, color: _secondary),
                ),
          isDense: true,
          isCollapsed: true,
          contentPadding: EdgeInsets.zero,
          filled: true,
          fillColor: const Color(0x1AFFFFFF),
          border: border(BorderSide.none),
          enabledBorder: border(const BorderSide(color: Color(0x14FFFFFF), width: 0.8)),
          focusedBorder: border(const BorderSide(color: _accent, width: 1.6)),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- content

  Widget _contentArea({required bool wide, required double width}) =>
      _folderSurface(_files(wide: wide, width: width));

  Widget _folderSurface(Widget child) {
    // Clicking the empty space clears the selection; a right-click (or a
    // held finger) there is the folder's own menu. Dropping files there moves
    // them into this folder.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        _focus.requestFocus();
        if (_selected.isNotEmpty && !_selecting) setState(_selected.clear);
      },
      onSecondaryTapUp: (details) => _folderMenu(details.globalPosition),
      onLongPressStart: (details) => _folderMenu(details.globalPosition),
      child: DragTarget<MistyDrag>(
        onWillAcceptWithDetails: (details) {
          final data = details.data;
          return data is FileDrag && data.paths.every((path) => path.substring(0, path.lastIndexOf('/')) != _path && path != _path);
        },
        onAcceptWithDetails: (details) => _dropInto(details.data as FileDrag, _path),
        builder: (context, candidates, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: candidates.isEmpty ? null : Border.all(color: _accent, width: 2),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _files({required bool wide, required double width}) {
    final instead = _insteadOfFiles(wide: wide);
    if (instead != null) return instead;
    final entries = _visibleEntries;
    if (_listView) return wide ? _columnsList(entries) : _phoneList(entries);
    return _grid(entries, wide: wide, width: width);
  }

  /// What fills the window when there is nothing to list, or null.
  Widget? _insteadOfFiles({required bool wide}) {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator(color: Colors.white70, radius: 12));
    }
    final error = _error;
    if (error != null) {
      return _Placeholder(
        icon: const Icon(Icons.folder_off_rounded, color: _secondary, size: 54),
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
          icon: const Icon(Icons.search_off_rounded, color: _secondary, size: 54),
          title: 'No Results',
          message: 'Nothing here matches “${_search.trim()}”.',
        );
      }
      if (_page == _Page.recents) {
        return const _Placeholder(
          icon: Icon(Icons.schedule_rounded, color: _secondary, size: 54),
          title: 'No Recents',
          message: 'Files you make or change appear here.',
        );
      }
      if (_inTrash) {
        return _Placeholder(
          icon: Image.asset('assets/icons/apps/trash.png', width: 96, height: 96),
          title: 'Trash is empty',
          message: 'Items you move to the Trash appear here until you empty it.',
        );
      }
      return _Placeholder(
        icon: FinderItemIcon(kind: 'folder', name: _titleFor(_path), size: 80),
        title: 'This folder is empty',
        message: wide ? 'Drop files here to move them in.' : null,
      );
    }
    return null;
  }

  Widget _grid(List<_FileEntry> entries, {required bool wide, required double width}) {
    const iconSize = 64.0;
    final delegate = wide
        ? const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 116,
            mainAxisExtent: 112,
            crossAxisSpacing: 4,
            mainAxisSpacing: 6,
          )
        : SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: width < 350 ? 3 : 4,
            mainAxisExtent: 114,
            crossAxisSpacing: 2,
            mainAxisSpacing: 6,
          );
    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: EdgeInsets.fromLTRB(wide ? 14 : 10, 14, wide ? 14 : 10, 24),
      gridDelegate: delegate,
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        return _withDrop(
          entry,
          _GridTile(
            entry: entry,
            hostPath: _hostPath(entry),
            iconSize: iconSize,
            subtitle: _inTrash
                ? _trashOrigin(entry)
                : entry.isDirectory
                    ? null
                    : _formatSize(entry.size),
            selected: _selected.contains(entry.name),
            onTap: (kind) => _tapped(entry, kind),
            onSecondaryTap: (position) => _showEntryActions(entry, position),
          ),
          radius: BorderRadius.circular(8),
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
    const header = TextStyle(color: _secondary, fontSize: 11, fontWeight: FontWeight.w600);
    return Column(
      children: [
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _hairline, width: 0.6))),
          child: const Row(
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
              const cell = TextStyle(color: Colors.white, fontSize: 12.5);
              const dim = TextStyle(color: _secondary, fontSize: 12);
              return _withDrop(
                entry,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => _tapped(entry, details.kind),
                    onSecondaryTapUp: (details) => _showEntryActions(entry, details.globalPosition),
                    child: Container(
                      decoration: BoxDecoration(
                        color: _selected.contains(entry.name)
                            ? const Color(0xFF0A5BCB)
                            : i.isOdd
                                ? const Color(0x0AFFFFFF)
                                : null,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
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
      separatorBuilder: (context, i) => _rowDivider,
      itemBuilder: (context, i) => _phoneRow(entries[i]),
    );
  }

  static const _rowDivider = Padding(
    padding: EdgeInsets.only(left: 70),
    child: Divider(height: 1, thickness: 0.5, color: _hairline),
  );

  Widget _phoneRow(_FileEntry entry) {
    final details = _inTrash
        ? (_trashOrigin(entry) ?? _kindLabel(entry))
        : entry.isDirectory
            ? _dateLabel(entry.modified)
            : '${_formatSize(entry.size)} · ${_dateLabel(entry.modified)}';
    return _withDrop(
      entry,
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => _tapped(entry, details.kind),
        onSecondaryTapUp: (details) => _showEntryActions(entry, details.globalPosition),
        child: Container(
          color: _selected.contains(entry.name) ? const Color(0xFF0A5BCB) : null,
          padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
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
              if (entry.isDirectory && !_inTrash)
                const Icon(Icons.chevron_right_rounded, color: _tertiary, size: 22)
              else
                Builder(
                  builder: (context) => _ToolButton(
                    icon: Icons.more_horiz_rounded,
                    tooltip: 'Actions',
                    color: _secondary,
                    iconSize: 20,
                    onTap: () {
                      final box = context.findRenderObject()! as RenderBox;
                      _showEntryActions(entry, box.localToGlobal(Offset(0, box.size.height)));
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
      radius: BorderRadius.zero,
    );
  }

  // ----------------------------------------------------------------- phone

  /// The iPhone's Files app, inside Misty's window.
  Widget _touchLayout(WindowChrome chrome, double width) {
    final instead = _page == _Page.places ? null : _insteadOfFiles(wide: false);
    final entries = _visibleEntries;
    final title = switch (_page) {
      _Page.recents => 'Recents',
      _Page.places => 'Browse',
      _Page.folder => _titleFor(_path),
    };
    final list = CustomScrollView(
      key: PageStorageKey<String>('$_page $_path'),
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 33, fontWeight: FontWeight.w700, letterSpacing: -0.4),
            ),
          ),
        ),
        if (_page == _Page.places)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 110),
            sliver: SliverList.list(
              children: [
                _placesGroup('Locations', _locations),
                const SizedBox(height: 26),
                _placesGroup('Favorites', _availableFavorites),
              ],
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 10), child: _touchSearchField()),
          ),
          if (instead != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(padding: const EdgeInsets.only(bottom: 80), child: instead),
            )
          else ...[
            if (_listView)
              SliverList.separated(
                itemCount: entries.length,
                separatorBuilder: (context, i) => _rowDivider,
                itemBuilder: (context, i) => _phoneRow(entries[i]),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisExtent: 84 + 14 + MediaQuery.textScalerOf(context).scale(76),
                    crossAxisSpacing: 4,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => _touchTile(entries[i], (width - 24) / 3),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 110),
                child: Text(
                  _statusText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _secondary, fontSize: 13),
                ),
              ),
            ),
          ],
        ],
      ],
    );
    return Stack(
      children: [
        Column(
          children: [
            _touchBar(chrome),
            Expanded(child: _page == _Page.folder ? _folderSurface(list) : list),
          ],
        ),
        Positioned(left: 0, right: 0, bottom: 12, child: Center(child: _touchTabs())),
      ],
    );
  }

  Widget _touchBar(WindowChrome chrome) {
    final crumbs = _crumbs(_path);
    final parent = crumbs.length > 1 ? crumbs[crumbs.length - 2] : null;
    final folder = _page == _Page.folder;
    return SizedBox(
      height: 58,
      child: Stack(
        children: [
          Positioned.fill(child: chrome.handle(const SizedBox.expand())),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 12),
            child: Row(
              children: [
                chrome.lights,
                const SizedBox(width: 6),
                if (folder)
                  _BarPill(
                    children: [
                      _BarPill.button(
                        icon: Icons.arrow_back_ios_new_rounded,
                        tooltip: 'Back',
                        onTap: _back.isNotEmpty
                            ? _goBack
                            : parent != null
                            ? () => _navigate(parent.path)
                            : () => setState(() => _page = _Page.places),
                      ),
                      _BarPill.button(
                        icon: Icons.arrow_forward_ios_rounded,
                        tooltip: 'Forward',
                        onTap: _forward.isEmpty ? null : _goForward,
                      ),
                    ],
                  ),
                const Spacer(),
                if (_inTrash) ...[
                  _PillButton(
                    label: 'Empty',
                    destructive: true,
                    onTap: _loading || _entries.isEmpty ? null : _emptyTrash,
                  ),
                  const SizedBox(width: 8),
                ],
                if (_selecting) ...[
                  if (_selected.isNotEmpty)
                    _BarPill(
                      children: [
                        _BarPill.button(
                          icon: Icons.delete_outline_rounded,
                          tooltip: _inTrash ? 'Delete' : 'Move to Trash',
                          onTap: () => unawaited(_groupAction(_inTrash ? 'destroy' : 'delete', _selected.toList())),
                        ),
                      ],
                    ),
                  const SizedBox(width: 8),
                  _PillButton(
                    label: 'Done',
                    onTap: () => setState(() {
                      _selecting = false;
                      _selected.clear();
                    }),
                  ),
                ] else if (folder)
                  Builder(
                    builder: (context) => _BarPill(
                      children: [
                        _BarPill.button(
                          icon: Icons.more_horiz_rounded,
                          tooltip: 'More',
                          size: 24,
                          onTap: () {
                            final box = context.findRenderObject()! as RenderBox;
                            _folderMenu(box.localToGlobal(Offset(box.size.width, box.size.height + 4)));
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _touchSearchField() {
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none);
    return SizedBox(
      height: 44,
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _search = value),
        style: const TextStyle(color: Colors.white, fontSize: 17),
        cursorColor: _accent,
        textAlignVertical: TextAlignVertical.center,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: const TextStyle(color: _secondary, fontSize: 17),
          prefixIcon: const Icon(Icons.search_rounded, size: 22, color: Color(0xCCEBEBF5)),
          prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 44),
          suffixIcon: _search.isEmpty
              ? null
              : GestureDetector(
                  onTap: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                  child: const Icon(Icons.cancel_rounded, size: 18, color: _secondary),
                ),
          isDense: true,
          isCollapsed: true,
          contentPadding: EdgeInsets.zero,
          filled: true,
          fillColor: const Color(0xFF1C1C1E),
          border: border,
          enabledBorder: border,
          focusedBorder: border,
        ),
      ),
    );
  }

  /// Long names lose their middle, not their end: "YTSave.to_You…_720p.mp4".
  static String _middle(String name, int max) {
    final letters = name.characters;
    if (letters.length <= max) return name;
    final tail = (max * 0.38).round();
    return '${letters.take(max - tail - 1)}…${letters.takeLast(tail)}';
  }

  String _shortDate(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inHours / 24;
    if (days < 0.5) return '${lockTime(t)} ${meridiem(t)}';
    if (days < 1.5) return 'Yesterday';
    return '${t.month}/${t.day}/${t.year % 100}';
  }

  Widget _touchTile(_FileEntry entry, double width) {
    final selected = _selected.contains(entry.name);
    const small = TextStyle(color: _secondary, fontSize: 12.5, height: 1.3);
    final where = _inTrash
        ? _trashOrigin(entry)
        : entry.folder != null
        ? _titleFor(entry.folder!)
        : entry.isDirectory
        ? null
        : _formatSize(entry.size);
    return _withDrop(
      entry,
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => _tapped(entry, details.kind),
        onSecondaryTapUp: (details) => _showEntryActions(entry, details.globalPosition),
        child: Column(
          children: [
            SizedBox(
              height: 84,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  AnimatedOpacity(
                    opacity: selected ? 0.55 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: _EntryIcon(entry: entry, hostPath: _hostPath(entry), size: 82),
                  ),
                  if (_selecting)
                    Positioned(
                      right: -4,
                      bottom: -2,
                      child: Icon(
                        selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                        color: selected ? _accent : _secondary,
                        size: 24,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _middle(entry.name, (width / 8.2).floor() * 2 - 2),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.22),
            ),
            const SizedBox(height: 2),
            Text(_shortDate(entry.modified), maxLines: 1, style: small),
            if (where != null) Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
          ],
        ),
      ),
      radius: BorderRadius.circular(12),
    );
  }

  Widget _placesGroup(String label, List<_Place> places) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 9),
          child: Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700),
          ),
        ),
        Material(
          color: const Color(0xFF1C1C1E),
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final place in places) ...[
                if (place != places.first)
                  const Padding(
                    padding: EdgeInsets.only(left: 56),
                    child: Divider(height: 1, thickness: 0.5, color: _hairline),
                  ),
                _folderDropTarget(
                  folder: place.path,
                  radius: BorderRadius.zero,
                  child: InkWell(
                    onTap: () => _navigate(place.path),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
                      child: Row(
                        children: [
                          Icon(place.icon, size: 25, color: _accent),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Text(
                              place.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 17),
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: _tertiary, size: 23),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// The floating bar at the bottom of the phone's Finder.
  Widget _touchTabs() {
    final home = _page == _Page.folder && (_path == '/root' || _path.startsWith('/root/'));
    void show(_Page page) {
      _searchController.clear();
      setState(() {
        _page = page;
        _search = '';
        _selected.clear();
        _selecting = false;
      });
      if (page != _Page.places) _load();
    }

    Widget tab(String label, IconData icon, bool selected, VoidCallback onTap) {
      final color = selected ? _accent : Colors.white;
      return Semantics(
        selected: selected,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: 92,
            height: 50,
            decoration: BoxDecoration(
              color: selected ? const Color(0x24FFFFFF) : const Color(0x00FFFFFF),
              borderRadius: BorderRadius.circular(25),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 23, color: color),
                const SizedBox(height: 1),
                Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xF21B1B1E),
        borderRadius: BorderRadius.circular(29),
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: CustomPaint(
        foregroundPainter: GlassRimPainter(BorderRadius.circular(29), strength: 0.7),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              tab('Recents', Icons.schedule_rounded, _page == _Page.recents, () => show(_Page.recents)),
              tab('Home', Icons.home_rounded, home, () => home && _path == '/root' ? null : _navigate('/root')),
              tab(
                'Browse',
                Icons.folder_rounded,
                _page == _Page.places || (_page == _Page.folder && !home),
                () => show(_Page.places),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round dark-glass button, or several in one pill, as at the top of the
/// iPhone's Files app.
class _BarPill extends StatelessWidget {
  const _BarPill({required this.children});

  final List<Widget> children;

  static Widget button({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    double size = 19,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 40,
          child: Icon(icon, size: size, color: onTap == null ? _tertiary : Colors.white),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: const Color(0xFF1C1C1E), borderRadius: BorderRadius.circular(20)),
      child: CustomPaint(
        foregroundPainter: GlassRimPainter(BorderRadius.circular(20), strength: 0.6),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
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

/// An icon with its name. Selected, it looks as it does in Finder: a soft
/// plate behind the icon and the name on blue.
class _GridTile extends StatefulWidget {
  const _GridTile({
    required this.entry,
    required this.hostPath,
    required this.iconSize,
    required this.selected,
    required this.onTap,
    required this.onSecondaryTap,
    this.subtitle,
  });

  final _FileEntry entry;
  final String? hostPath;
  final double iconSize;
  final String? subtitle;
  final bool selected;
  final ValueChanged<PointerDeviceKind> onTap;
  final ValueChanged<Offset> onSecondaryTap;

  @override
  State<_GridTile> createState() => _GridTileState();
}

class _GridTileState extends State<_GridTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final subtitle = widget.subtitle;
    final on = widget.selected || _pressed;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (details) {
        setState(() => _pressed = false);
        widget.onTap(details.kind);
      },
      onTapCancel: () => setState(() => _pressed = false),
      onSecondaryTapUp: (details) => widget.onSecondaryTap(details.globalPosition),
      child: Column(
        children: [
          Container(
            width: widget.iconSize + 10,
            height: widget.iconSize + 4,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? const Color(0x24FFFFFF) : null,
              borderRadius: BorderRadius.circular(6),
            ),
            child: _EntryIcon(entry: widget.entry, hostPath: widget.hostPath, size: widget.iconSize - 2),
          ),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: on ? const Color(0xFF0A5BCB) : null,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              widget.entry.name,
              textAlign: TextAlign.center,
              maxLines: subtitle == null ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFF2F2F4), fontSize: 12, height: 1.2),
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFF6CB4F5), fontSize: 10.5, height: 1.3),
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
    this.color = const Color(0xFFDCDCE0),
    this.iconSize = 19,
    this.flip = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;
  final double iconSize;
  final bool flip;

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
          child: Transform.flip(
            flipX: flip,
            child: Icon(icon, size: iconSize, color: onTap == null ? color.withValues(alpha: 0.3) : color),
          ),
        ),
      ),
    );
  }
}

/// Icons / List segmented control, as in Finder's toolbar.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.list, required this.onChanged});

  final bool list;
  final ValueChanged<bool> onChanged;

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
            width: 32,
            height: 24,
            decoration: BoxDecoration(
              color: selected ? Colors.white.withValues(alpha: 0.2) : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, size: 15, color: selected ? Colors.white : _secondary),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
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
  const _PillButton({required this.label, required this.onTap, this.destructive = false});

  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? _red : Colors.white;
    return Material(
      color: Colors.white.withValues(alpha: onTap == null ? 0.04 : 0.1),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              color: onTap == null ? color.withValues(alpha: 0.35) : color,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Centered icon, title and message for empty folders, the empty Trash,
/// searches with no results and errors.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.icon, required this.title, this.message, this.action});

  final Widget icon;
  final String title;
  final String? message;
  final Widget? action;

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
              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _secondary, fontSize: 13.5, height: 1.35),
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

enum _Page { folder, recents, places }

enum _Sort {
  name('Name'),
  date('Date Modified'),
  size('Size'),
  kind('Kind');

  const _Sort(this.label);

  final String label;
}

class _FileEntry {
  const _FileEntry({
    required this.name,
    required this.isDirectory,
    required this.isLink,
    required this.size,
    this.modified,
    this.folder,
  });

  final String name;

  /// Where it is, when that is not the folder on screen (Recents).
  final String? folder;
  final bool isDirectory;
  final bool isLink;
  final int size;
  final DateTime? modified;
}
