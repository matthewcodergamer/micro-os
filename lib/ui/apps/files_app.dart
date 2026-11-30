import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';

import '../../core/theme.dart';
import '../../services/file_ops.dart';
import '../../services/linux_runtime.dart';
import '../drag_payload.dart';
import '../glass.dart';
import '../mac_icons.dart';

/// Finder-style browser for the real Linux guest filesystem and Android bind mounts.
class FilesApp extends StatefulWidget {
  const FilesApp({
    super.key,
    required this.runtime,
    this.onOpenTerminal,
    this.initialPath,
  });

  final LinuxRuntime runtime;
  final ValueChanged<List<String>>? onOpenTerminal;

  /// Guest folder to open first (desktop folder icons pass one).
  final String? initialPath;

  @override
  State<FilesApp> createState() => _FilesAppState();
}

class _FilesAppState extends State<FilesApp> {
  String _path = '/root';
  List<_FileEntry> _entries = const [];
  bool _loading = true;
  bool _listView = false;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String? _error;
  int _request = 0;

  static const _locations = <({String label, String path, String kind})>[
    (label: 'Home', path: '/root', kind: 'home'),
    (label: 'Downloads', path: '/root/Downloads', kind: 'downloads'),
    (label: 'Phone', path: '/mnt/android', kind: 'phone'),
    (label: 'Linux root', path: '/', kind: 'drive'),
    (label: 'Trash', path: FileOps.trashFiles, kind: 'trash'),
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

  void _onFilesChanged() {
    if (mounted) _load();
  }

  /// Moves dropped files into [folder] (a folder tile, row or sidebar item).
  Future<void> _dropInto(FileDrag drag, String folder) async {
    dropFeedback();
    try {
      await FileOps.moveInto(widget.runtime, drag.paths, folder);
    } catch (error) {
      _notifyActionError(error);
    }
  }

  Future<void> _emptyTrash() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MicroColors.panelSolid,
        title: const Text('Empty the Trash?', style: TextStyle(color: MicroColors.text)),
        content: const Text(
          'Everything in the Trash is deleted for good. You can’t undo this.',
          style: TextStyle(color: MicroColors.subtle),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Empty Trash', style: TextStyle(color: MicroColors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await FileOps.emptyTrash(widget.runtime);
    } catch (error) {
      _notifyActionError(error);
    }
  }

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
            color: candidates.isEmpty ? Colors.transparent : const Color(0xFF0A84FF),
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
      if (entity is Link) {
        final target = widget.runtime.hostPathForGuest(
          _path == '/' ? '/$name' : '$_path/$name',
        );
        final isDirectory = target != null && FileSystemEntity.isDirectorySync(target);
        entries.add(_FileEntry(name: name, isDirectory: isDirectory, isLink: true, size: 0));
      } else if (entity is Directory) {
        entries.add(_FileEntry(name: name, isDirectory: true, isLink: false, size: 4096));
      } else {
        var size = 0;
        try {
          size = entity.statSync().size;
        } catch (_) {}
        entries.add(_FileEntry(name: name, isDirectory: false, isLink: false, size: size));
      }
    }
    return entries;
  }

  @override
  void dispose() {
    FileOps.revision.removeListener(_onFilesChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FilesApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) _load();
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
          _error = 'Install Linux before browsing files.';
        });
      }
      return;
    }

    List<_FileEntry>? direct;
    try {
      direct = _listDirect();
    } catch (_) {
      direct = null; // e.g. storage permission: let Linux try instead.
    }
    if (direct != null) {
      direct.sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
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
find -- "$1" -mindepth 1 -maxdepth 1 -printf '%y\0%s\0%f\0' 2>/dev/null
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
      for (var i = 0; i + 2 < parts.length; i += 3) {
        final type = parts[i];
        final size = int.tryParse(parts[i + 1]) ?? 0;
        final name = parts[i + 2];
        if (name.isEmpty) continue;
        entries.add(_FileEntry(
          name: name,
          isDirectory: type == 'd',
          isLink: type == 'l',
          size: size,
        ));
      }
      entries.sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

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

  String get _parentPath {
    if (_path == '/') return '/';
    final normalized = _path.endsWith('/') ? _path.substring(0, _path.length - 1) : _path;
    final slash = normalized.lastIndexOf('/');
    return slash <= 0 ? '/' : normalized.substring(0, slash);
  }

  void _navigate(String path) {
    if (path == _path) return;
    setState(() => _path = path);
    _load();
  }

  List<_FileEntry> get _visibleEntries {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return _entries;
    return _entries.where((entry) => entry.name.toLowerCase().contains(query)).toList(growable: false);
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  String _entryPath(_FileEntry entry) =>
      _path == '/' ? '/${entry.name}' : '$_path/${entry.name}';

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

  void _notifyActionError(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _createFolder() async {
    final name = await _askName('New Folder', '');
    if (name == null) return;
    if (!_validName(name)) {
      _notifyActionError('Enter a valid folder name.');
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
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MicroColors.panelSolid,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(entry.isDirectory ? Icons.folder_open_rounded : Icons.info_outline_rounded),
              title: Text(entry.isDirectory ? 'Open' : 'Get Info'),
              onTap: () => Navigator.pop(context, 'open'),
            ),
            if (entry.isDirectory && widget.onOpenTerminal != null)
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
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline_rounded),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: MicroColors.red),
              title: const Text('Move to Trash'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    final path = _entryPath(entry);
    if (action == 'open') {
      if (entry.isDirectory) {
        _navigate(path);
      } else {
        _showFileDetails(entry);
      }
    } else if (action == 'terminal') {
      widget.onOpenTerminal?.call(<String>[
        '/bin/bash',
        '-lc',
        r'cd -- "$1"; exec bash',
        'microos-terminal',
        path,
      ]);
    } else if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: path));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Path copied')));
    } else if (action == 'rename') {
      final name = await _askName('Rename', entry.name);
      if (name == null) return;
      if (!_validName(name)) {
        _notifyActionError('Enter a valid name.');
        return;
      }
      final destination = _path == '/' ? '/${name.trim()}' : '$_path/${name.trim()}';
      try {
        await _runGuest(r'if [ -e "$2" ] || [ -L "$2" ]; then echo "A file with that name already exists." >&2; exit 1; fi; mv -- "$1" "$2"', <String>[path, destination]);
        await _load();
      } catch (error) {
        _notifyActionError(error);
      }
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: MicroColors.panelSolid,
          title: const Text('Delete this item?', style: TextStyle(color: MicroColors.text)),
          content: Text('“${entry.name}” will be moved to the Linux Trash. You can restore it from the Trash folder.', style: const TextStyle(color: MicroColors.subtle)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Move to Trash', style: TextStyle(color: MicroColors.red)),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        try {
          // Freedesktop Trash with a .trashinfo, shared with the Linux file
          // manager; FileOps.revision makes this window reload.
          await FileOps.moveToTrash(widget.runtime, <String>[path]);
        } catch (error) {
          _notifyActionError(error);
        }
      }
    }
  }

  void _showFileDetails(_FileEntry entry) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MicroColors.panelSolid,
        title: Text(entry.name, style: const TextStyle(color: MicroColors.text)),
        content: Text(
          '${entry.isLink ? 'Symbolic link' : 'File'} · ${_formatSize(entry.size)}\n\nPath: $_path/${entry.name}',
          style: const TextStyle(color: MicroColors.subtle),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Wide windows get the macOS layout: a translucent sidebar of favourite
    // locations beside the file browser. Narrow ones keep location chips.
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        if (!wide) return _browser(wide: false);
        return Row(
          children: [
            SizedBox(width: 190, child: _sidebar()),
            Container(width: 0.6, color: Colors.black.withValues(alpha: 0.45)),
            Expanded(child: _browser(wide: true)),
          ],
        );
      },
    );
  }

  Widget _sidebar() {
    return Glass(
      tint: const Color(0xC21E1E22),
      rim: false,
      sheen: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Text(
              'Favorites',
              style: TextStyle(color: Color(0x99FFFFFF), fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
          for (final location in _locations)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: _folderDropTarget(
                folder: location.path,
                radius: BorderRadius.circular(7),
                child: Material(
                color: _path == location.path ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                child: InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: () => _navigate(location.path),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                    child: Row(
                      children: [
                        FinderItemIcon(kind: location.kind, size: 18),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            location.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: MicroColors.text, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _browser({required bool wide}) {
    return Column(
      children: [
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          color: MicroColors.sidebar,
          child: Row(
            children: [
              IconButton(
                tooltip: 'Parent folder',
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                color: MicroColors.text,
                onPressed: _path == '/' ? null : () => _navigate(_parentPath),
              ),
              Expanded(
                child: Text(
                  _path,
                  style: const TextStyle(color: MicroColors.subtle, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_inTrash)
                TextButton(
                  onPressed: _loading || _entries.isEmpty ? null : _emptyTrash,
                  child: const Text('Empty'),
                )
              else
                IconButton(
                  tooltip: 'New folder',
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  color: MicroColors.text,
                  onPressed: _loading ? null : _createFolder,
                ),
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded, size: 18),
                color: MicroColors.text,
                onPressed: _loading ? null : _load,
              ),
              IconButton(
                tooltip: _listView ? 'Grid view' : 'List view',
                icon: Icon(_listView ? Icons.grid_view_rounded : Icons.view_list_rounded, size: 18),
                color: MicroColors.text,
                onPressed: () => setState(() => _listView = !_listView),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _search = value),
            style: const TextStyle(color: MicroColors.text, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search this folder',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: _search.isEmpty ? null : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close_rounded, size: 16),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _search = '');
                },
              ),
              isDense: true,
              filled: true,
              fillColor: MicroColors.sidebar,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (!wide)
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            children: [
              for (final location in _locations)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    avatar: FinderItemIcon(kind: location.kind, size: 18),
                    label: Text(location.label),
                    onPressed: () => _navigate(location.path),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder_off_rounded, color: MicroColors.subtle, size: 36),
                            const SizedBox(height: 10),
                            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: MicroColors.red)),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _load,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _visibleEntries.isEmpty
                      ? Center(
                          child: Text(
                            _entries.isEmpty ? 'This folder is empty' : 'No matching files',
                            style: const TextStyle(color: MicroColors.subtle),
                          ),
                        )
                      : _listView
                          ? ListView.builder(
                              itemCount: _visibleEntries.length,
                              itemBuilder: (_, i) => _listTile(_visibleEntries[i]),
                            )
                          : GridView.builder(
                              padding: const EdgeInsets.all(14),
                              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 112,
                                childAspectRatio: 0.88,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                              ),
                              itemCount: _visibleEntries.length,
                              itemBuilder: (_, i) => _gridItem(_visibleEntries[i]),
                            ),
        ),
      ],
    );
  }

  Widget _listTile(_FileEntry entry) {
    final folder = entry.isDirectory;
    final tile = _draggableEntry(entry, _plainListTile(entry));
    return folder ? _folderDropTarget(folder: _entryPath(entry), child: tile) : tile;
  }

  Widget _plainListTile(_FileEntry entry) {
    final folder = entry.isDirectory;
    return ListTile(
      dense: true,
      leading: FinderItemIcon(
        kind: folder ? 'folder' : entry.isLink ? 'link' : 'file',
        name: entry.name,
        size: 30,
      ),
      title: Text(entry.name, style: const TextStyle(color: MicroColors.text), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(folder ? 'Folder' : _formatSize(entry.size), style: const TextStyle(color: MicroColors.subtle, fontSize: 11)),
      onTap: folder ? () => _navigate(_entryPath(entry)) : () => _showFileDetails(entry),
    );
  }

  Widget _gridItem(_FileEntry entry) {
    final folder = entry.isDirectory;
    final item = _draggableEntry(entry, _plainGridItem(entry));
    return folder ? _folderDropTarget(folder: _entryPath(entry), child: item) : item;
  }

  Widget _plainGridItem(_FileEntry entry) {
    final folder = entry.isDirectory;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: folder ? () => _navigate(_entryPath(entry)) : () => _showFileDetails(entry),
      onSecondaryTap: () => _showEntryActions(entry),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FinderItemIcon(
            kind: folder ? 'folder' : entry.isLink ? 'link' : 'file',
            name: entry.name,
            size: 52,
          ),
          const SizedBox(height: 6),
          Text(
            entry.name,
            style: const TextStyle(color: MicroColors.text, fontSize: 11),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (!folder)
            Text(_formatSize(entry.size), style: const TextStyle(color: MicroColors.subtle, fontSize: 9)),
        ],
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
  });

  final String name;
  final bool isDirectory;
  final bool isLink;
  final int size;
}
