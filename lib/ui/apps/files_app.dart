import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';

import '../../core/format.dart';
import '../../core/macos_design.dart';
import '../../core/theme.dart';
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
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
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

  Future<void> _runGuest(String script, List<String> args) async {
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
      await _runGuest(r'mkdir -- "$1"', <String>[path]);
      await _load();
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _showEntryActions(_FileEntry entry) async {
    final trash = _inTrash;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      builder: (context) => SafeArea(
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
            if (!trash && entry.isDirectory && widget.onOpenTerminal != null)
              ListTile(
                leading: const Icon(Icons.terminal_rounded),
                title: const Text('Open in Terminal'),
                onTap: () => Navigator.pop(context, 'terminal'),
              ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy Path'),
              onTap: () => Navigator.pop(context, 'copy'),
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
    );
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
          else
            _ToolButton(
              icon: Icons.create_new_folder_outlined,
              tooltip: 'New Folder',
              color: _palette.toolIcon,
              onTap: _loading ? null : _createFolder,
            ),
          if (!_inTrash)
            _ToolButton(
              icon: Icons.content_paste_rounded,
              tooltip: 'Paste Image',
              color: _palette.toolIcon,
              onTap: _loading ? null : _pasteImage,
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

  Widget _phoneHeader() {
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
                    icon: Icons.create_new_folder_outlined,
                    tooltip: 'New Folder',
                    color: _accent,
                    iconSize: 22,
                    onTap: _loading ? null : _createFolder,
                  ),
                if (!_inTrash)
                  _ToolButton(
                    icon: Icons.content_paste_rounded,
                    tooltip: 'Paste Image',
                    color: _accent,
                    iconSize: 22,
                    onTap: _loading ? null : _pasteImage,
                  ),
                _ToolButton(
                  icon: _showHidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  tooltip: _showHidden ? 'Hide Hidden Files' : 'Show Hidden Files',
                  color: _accent,
                  iconSize: 21,
                  onTap: () => setState(() => _showHidden = !_showHidden),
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
        return _withDrop(
          entry,
          _GridTile(
            entry: entry,
            hostPath: _hostPath(entry),
            iconSize: iconSize,
            light: light,
            subtitle: _inTrash
                ? _trashOrigin(entry)
                : entry.isDirectory
                    ? null
                    : _formatSize(entry.size),
            onTap: () => _open(entry),
            onSecondaryTap: () => _showEntryActions(entry),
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
              final cell = TextStyle(color: _palette.fg, fontSize: 12.5);
              final dim = TextStyle(color: _palette.fgSecondary, fontSize: 12);
              return _withDrop(
                entry,
                Material(
                  color: i.isOdd ? _palette.zebra : Colors.transparent,
                  child: InkWell(
                    onTap: () => _open(entry),
                    onSecondaryTap: () => _showEntryActions(entry),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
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
        return _withDrop(
          entry,
          InkWell(
            onTap: () => _open(entry),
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
                  if (entry.isDirectory && !_inTrash)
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
          radius: BorderRadius.zero,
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
  });

  final _FileEntry entry;
  final String? hostPath;
  final double iconSize;
  final String? subtitle;
  final VoidCallback onTap;
  final VoidCallback onSecondaryTap;
  final bool light;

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
          AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: _pressed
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
          const SizedBox(height: 3),
          AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: EdgeInsets.symmetric(horizontal: light ? 3 : 4, vertical: 1),
            decoration: BoxDecoration(
              color: _pressed ? _accent : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              widget.entry.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _pressed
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
