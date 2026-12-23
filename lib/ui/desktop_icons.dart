import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/linux_apps.dart';
import '../models/window_state.dart';
import '../services/file_ops.dart';
import '../services/linux_runtime.dart';
import '../services/misty_show.dart';
import '../services/settings_store.dart';
import 'app_actions.dart';
import 'apps/terminal_images.dart';
import 'drag_payload.dart';
import 'mac_icons.dart';
import 'mac_menu.dart';
import 'trash.dart';

typedef _Cell = ({int column, int row});

/// One thing on the desktop.
class _Item {
  const _Item.place(this.id, this.label, this.path, this.folder)
      : app = null,
        linux = null,
        file = false,
        directory = true;
  const _Item.app(this.id, this.label, this.app)
      : path = null,
        folder = null,
        linux = null,
        file = false,
        directory = false;
  const _Item.linux(this.id, this.label, this.linux)
      : path = null,
        folder = null,
        app = null,
        file = false,
        directory = false;
  const _Item.file(this.id, this.label, this.path, {required this.directory})
      : folder = null,
        app = null,
        linux = null,
        file = true;

  /// "place:home", "app:notes", "app:linux:gimp", "file:photo.png", "trash".
  final String id;
  final String label;

  /// Guest path of a folder or file.
  final String? path;
  final FolderKind? folder;
  final AppId? app;
  final LinuxApp? linux;

  /// A real file or folder in ~/Desktop.
  final bool file;
  final bool directory;

  bool get isTrash => id == 'trash';
}

const String _desktopPath = '/root/Desktop';

const List<_Item> _places = <_Item>[
  _Item.place('place:home', 'Home', '/root', FolderKind.home),
  _Item.place('place:projects', 'Projects', '/root/Projects', FolderKind.projects),
  _Item.place('place:downloads', 'Downloads', '/root/Downloads', FolderKind.downloads),
  _Item.place('place:phone', 'Phone', '/mnt/android', FolderKind.phone),
];

const _Item _trash = _Item.place('trash', 'Trash', FileOps.trashFiles, FolderKind.generic);

/// The desktop's icons: the standard folders, app shortcuts, everything in
/// ~/Desktop, and the Trash.
///
/// They sit on a grid that starts at the top right, as on a Mac, and stay
/// where they are dropped. With a mouse a click selects, a double click
/// opens, and dragging over the empty desktop selects several at once; with
/// a finger a tap opens and holding picks an icon up.
class DesktopIcons extends StatefulWidget {
  const DesktopIcons({
    super.key,
    required this.runtime,
    required this.settings,
    required this.onOpenFolder,
    required this.onOpenApp,
    required this.onOpenLinux,
  });

  final LinuxRuntime runtime;
  final SettingsStore settings;
  final ValueChanged<String> onOpenFolder;
  final ValueChanged<AppId> onOpenApp;
  final ValueChanged<LinuxApp> onOpenLinux;

  @override
  State<DesktopIcons> createState() => _DesktopIconsState();
}

class _DesktopIconsState extends State<DesktopIcons> {
  List<_Item> _files = <_Item>[];
  final Set<String> _selected = <String>{};
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _reload;

  /// The selection box, while the mouse draws it.
  Offset? _boxFrom;
  Offset? _boxTo;

  String? _lastClicked;
  DateTime _lastClick = DateTime.fromMillisecondsSinceEpoch(0);

  // The layout of the last build, for drops and the selection box.
  Size _area = Size.zero;
  Size _cell = const Size(96, 98);
  Map<String, _Cell> _placed = <String, _Cell>{};

  @override
  void initState() {
    super.initState();
    FileOps.revision.addListener(_loadFiles);
    widget.settings.addListener(_onSettings);
    _loadFiles();
    _follow();
  }

  @override
  void dispose() {
    FileOps.revision.removeListener(_loadFiles);
    widget.settings.removeListener(_onSettings);
    _watch?.cancel();
    _reload?.cancel();
    super.dispose();
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  /// Linux programs save to the desktop too: follow the folder itself.
  void _follow() {
    try {
      final host = widget.runtime.hostPathForGuest(_desktopPath);
      if (host == null || !Directory(host).existsSync()) return;
      _watch = Directory(host).watch().listen((_) {
        _reload?.cancel();
        _reload = Timer(const Duration(milliseconds: 300), _loadFiles);
      }, onError: (Object _) {});
    } catch (_) {
      // No file watching here; the desktop still follows Misty's own changes.
    }
  }

  void _loadFiles() {
    final files = <_Item>[];
    try {
      final host = widget.runtime.hostPathForGuest(_desktopPath);
      if (host != null && Directory(host).existsSync()) {
        for (final entity in Directory(host).listSync(followLinks: false)) {
          final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
          // .desktop files are the X11 desktop's own launchers.
          if (name.isEmpty || name.startsWith('.') || name.endsWith('.desktop')) continue;
          files.add(_Item.file('file:$name', name, '$_desktopPath/$name', directory: entity is Directory));
        }
      }
    } catch (_) {}
    files.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    if (mounted) setState(() => _files = files);
  }

  List<_Item> get _items {
    final settings = widget.settings;
    return <_Item>[
      for (final place in _places)
        if (!settings.desktopHidden.contains(place.id)) place,
      for (final id in settings.desktopApps)
        if (id.startsWith('linux:'))
          if (linuxAppById(id.substring(6)) case final LinuxApp app)
            _Item.linux('app:$id', app.shortTitle, app)
          else
            ...const <_Item>[]
        else
          for (final app in AppId.values)
            if (app.name == id) _Item.app('app:$id', app.shortTitle, app),
      ..._files,
      _trash,
    ];
  }

  // --------------------------------------------------------------- layout

  int get _columns => math.max(1, (_area.width / _cell.width).floor());
  int get _rows => math.max(1, (_area.height / _cell.height).floor());

  Offset _origin(_Cell cell) =>
      Offset(_area.width - (cell.column + 1) * _cell.width, cell.row * _cell.height);

  _Cell _cellAt(Offset local) => (
        column: ((_area.width - local.dx) / _cell.width).floor().clamp(0, _columns - 1),
        row: (local.dy / _cell.height).floor().clamp(0, _rows - 1),
      );

  /// Every icon's cell: where it was dropped, otherwise the next free one
  /// from the top right.
  Map<String, _Cell> _arrange(List<_Item> items) {
    final placed = <String, _Cell>{};
    final taken = <_Cell>{};
    for (final item in items) {
      final cell = widget.settings.desktopIcons[item.id];
      if (cell == null || cell.column >= _columns || cell.row >= _rows || !taken.add(cell)) continue;
      placed[item.id] = cell;
    }
    // The Trash waits in the bottom corner, as on a Mac.
    if (!placed.containsKey(_trash.id)) {
      final corner = (column: 0, row: _rows - 1);
      if (taken.add(corner)) placed[_trash.id] = corner;
    }
    var next = 0;
    for (final item in items) {
      if (placed.containsKey(item.id)) continue;
      _Cell cell;
      do {
        cell = (column: next ~/ _rows, row: next % _rows);
        next++;
      } while (!taken.add(cell));
      placed[item.id] = cell;
    }
    return placed;
  }

  /// The nearest free cell to [wanted].
  _Cell _free(_Cell wanted, Set<_Cell> taken) {
    if (!taken.contains(wanted)) return wanted;
    for (var distance = 1; distance < _columns + _rows; distance++) {
      for (var dc = -distance; dc <= distance; dc++) {
        for (final dr in <int>{distance - dc.abs(), dc.abs() - distance}) {
          final cell = (column: wanted.column + dc, row: wanted.row + dr);
          if (cell.column < 0 || cell.column >= _columns || cell.row < 0 || cell.row >= _rows) continue;
          if (!taken.contains(cell)) return cell;
        }
      }
    }
    return wanted;
  }

  // ----------------------------------------------------------- drag & drop

  Future<void> _dropped(MistyDrag data, Offset global) async {
    final box = context.findRenderObject()! as RenderBox;
    final cell = _cellAt(box.globalToLocal(global));
    dropFeedback();
    final grabbed = data.desktopId;
    if (grabbed != null) {
      _moveIcons(grabbed, cell);
      return;
    }
    final settings = widget.settings;
    final taken = _placed.values.toSet();
    switch (data) {
      case AppDrag(:final app):
        await settings.addToDesktop(app.name);
        await settings.placeDesktopIcons(<String, _Cell>{'app:${app.name}': _free(cell, taken)});
      case LinuxAppDrag(:final app):
        await settings.addToDesktop('linux:${app.id}');
        await settings.placeDesktopIcons(<String, _Cell>{'app:linux:${app.id}': _free(cell, taken)});
      case FileDrag(:final paths):
        final moved = <String, _Cell>{};
        for (final path in paths) {
          final spot = _free(cell, taken);
          taken.add(spot);
          moved['file:${path.substring(path.lastIndexOf('/') + 1)}'] = spot;
        }
        try {
          await FileOps.moveInto(widget.runtime, paths, _desktopPath);
          await settings.placeDesktopIcons(moved);
        } catch (error) {
          _say('$error');
        }
      case PlaceDrag():
        break;
    }
  }

  /// Moves the grabbed icon to [to], and the rest of the selection with it.
  void _moveIcons(String grabbed, _Cell to) {
    final from = _placed[grabbed];
    if (from == null) return;
    final ids = _selected.contains(grabbed) ? <String>[grabbed, ..._selected.where((id) => id != grabbed)] : <String>[grabbed];
    // Icons that never moved keep their place once the others are pinned.
    final cells = <String, _Cell>{..._placed}..removeWhere((id, _) => ids.contains(id));
    final taken = cells.values.toSet();
    for (final id in ids) {
      final now = _placed[id];
      if (now == null) continue;
      final wanted = (
        column: (now.column + to.column - from.column).clamp(0, _columns - 1),
        row: (now.row + to.row - from.row).clamp(0, _rows - 1),
      );
      final cell = _free(wanted, taken);
      taken.add(cell);
      cells[id] = cell;
    }
    unawaited(widget.settings.placeDesktopIcons(cells));
  }

  MistyDrag _dragFor(_Item item) {
    if (item.file) {
      final group = _selected.contains(item.id)
          ? <_Item>[
              item,
              for (final other in _files)
                if (other.id != item.id && _selected.contains(other.id)) other,
            ]
          : <_Item>[item];
      return FileDrag(
        <String>[for (final file in group) file.path!],
        label: group.length > 1 ? '${group.length} items' : item.label,
        isDirectory: item.directory,
        desktopId: item.id,
      );
    }
    final app = item.app;
    if (app != null) return AppDrag(app, desktopId: item.id);
    final linux = item.linux;
    if (linux != null) return LinuxAppDrag(linux, desktopId: item.id);
    return PlaceDrag(desktopId: item.id);
  }

  // --------------------------------------------------------------- actions

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message.replaceFirst('Bad state: ', ''))));
  }

  static bool _isImage(String name) =>
      RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false).hasMatch(name);

  void _open(_Item item) {
    final app = item.app;
    final linux = item.linux;
    if (app != null) {
      widget.onOpenApp(app);
    } else if (linux != null) {
      widget.onOpenLinux(linux);
    } else if (item.directory) {
      widget.onOpenFolder(item.path!);
    } else if (_isImage(item.label)) {
      final host = widget.runtime.hostPathForGuest(item.path!);
      if (host == null) return;
      unawaited(showScreenshotViewer(
        context,
        images: <ShownImage>[ShownImage(hostPath: host, guestPath: item.path!)],
        service: MistyShowService.forRuntime(widget.runtime),
        initialIndex: 0,
      ));
    } else {
      widget.onOpenFolder(_desktopPath);
    }
  }

  void _tapped(_Item item, PointerDeviceKind kind) {
    final mouse = kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad;
    if (!mouse) {
      _open(item);
      return;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isShiftPressed) {
      setState(() {
        if (!_selected.remove(item.id)) _selected.add(item.id);
      });
      return;
    }
    final now = DateTime.now();
    if (_lastClicked == item.id && now.difference(_lastClick).inMilliseconds < 450) {
      _lastClicked = null;
      setState(_selected.clear);
      _open(item);
      return;
    }
    _lastClicked = item.id;
    _lastClick = now;
    setState(() => _selected
      ..clear()
      ..add(item.id));
  }

  Future<void> _menu(_Item item, Offset position) async {
    if (!_selected.contains(item.id)) {
      setState(() => _selected
        ..clear()
        ..add(item.id));
    }
    final chosen = <_Item>[
      for (final other in _items)
        if (_selected.contains(other.id) && !other.isTrash) other,
    ];
    final group = chosen.length > 1;
    final action = await showMacMenu<String>(
      context,
      position,
      title: group ? '${chosen.length} items' : item.label,
      <MacMenuItem<String>>[
        if (!group) const MacMenuItem('Open', 'open'),
        if (!group && item.file) const MacMenuItem('Rename', 'rename'),
        if (item.isTrash)
          MacMenuItem('Empty Trash…', 'empty', enabled: FileOps.trashHasItems(widget.runtime), destructive: true),
        if (!item.isTrash) ...[
          const MacMenuItem.divider(),
          if (!group && item.linux != null && canDeleteLinuxApp(item.linux!))
            MacMenuItem('Delete ${item.linux!.shortTitle}…', 'delete-app', destructive: true),
          MacMenuItem(
            chosen.any((i) => i.file) ? 'Move to Trash' : 'Remove from Desktop',
            'remove',
            destructive: true,
          ),
        ],
      ],
    );
    if (!mounted) return;
    setState(_selected.clear);
    switch (action) {
      case 'open':
        _open(item);
      case 'rename':
        final name = await askForName(context, 'Rename', item.label);
        if (name == null || name == item.label) return;
        try {
          await FileOps.rename(widget.runtime, item.path!, '$_desktopPath/$name');
          final cell = _placed[item.id];
          if (cell != null) await widget.settings.placeDesktopIcons(<String, _Cell>{'file:$name': cell});
        } catch (error) {
          _say('$error');
        }
      case 'delete-app':
        await deleteLinuxApp(context, item.linux!);
      case 'empty':
        widget.onOpenFolder(FileOps.trashFiles);
      case 'remove':
        final files = <String>[
          for (final i in chosen)
            if (i.file) i.path!,
        ];
        for (final i in chosen) {
          if (!i.file) await widget.settings.removeFromDesktop(i.id);
        }
        if (files.isEmpty) return;
        try {
          await FileOps.moveToTrash(widget.runtime, files);
        } catch (error) {
          _say('$error');
        }
    }
  }

  // -------------------------------------------------------- selection box

  Rect? get _box => _boxFrom == null || _boxTo == null ? null : Rect.fromPoints(_boxFrom!, _boxTo!);

  void _boxMoved(Offset to) {
    setState(() {
      _boxTo = to;
      final box = _box!;
      _selected.clear();
      for (final MapEntry(:key, :value) in _placed.entries) {
        if (box.overlaps((_origin(value) & _cell).deflate(18))) _selected.add(key);
      }
    });
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _area = constraints.biggest;
        final icon = _area.height < 420 ? 50.0 : 60.0;
        _cell = Size(icon + 34, icon + 38);
        final items = _items;
        _placed = _arrange(items);
        final box = _box;
        return DragTarget<MistyDrag>(
          onWillAcceptWithDetails: (_) => true,
          onAcceptWithDetails: (details) => _dropped(details.data, details.offset),
          builder: (context, candidates, rejected) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
                  onTap: () {
                    if (_selected.isNotEmpty) setState(_selected.clear);
                  },
                  onPanStart: (details) => setState(() {
                    _boxFrom = details.localPosition;
                    _boxTo = details.localPosition;
                    _selected.clear();
                  }),
                  onPanUpdate: (details) => _boxMoved(details.localPosition),
                  onPanEnd: (_) => setState(() => _boxFrom = _boxTo = null),
                  onPanCancel: () => setState(() => _boxFrom = _boxTo = null),
                ),
              ),
              for (final item in items)
                AnimatedPositioned(
                  key: ValueKey<String>(item.id),
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  left: _origin(_placed[item.id]!).dx,
                  top: _origin(_placed[item.id]!).dy,
                  width: _cell.width,
                  height: _cell.height,
                  child: _iconFor(item, icon),
                ),
              if (box != null)
                Positioned.fromRect(
                  rect: box,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x330A84FF),
                        border: Border.all(color: const Color(0xB30A84FF), width: 0.8),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _iconFor(_Item item, double size) {
    final selected = _selected.contains(item.id);
    final Widget art;
    if (item.isTrash) {
      art = TrashIcon(size: size, onOpen: () {}, showLabel: false, interactive: false);
    } else if (item.app != null) {
      art = MacAppIcon(app: item.app!, size: size);
    } else if (item.linux != null) {
      art = LinuxAppIcon(app: item.linux!, size: size);
    } else if (item.folder != null) {
      art = MacFolderIcon(size: size, kind: item.folder!);
    } else {
      art = _FileArt(item: item, runtime: widget.runtime, size: size);
    }
    final tile = _IconTile(
      label: item.label,
      selected: selected,
      onTap: (kind) => _tapped(item, kind),
      onMenu: (position) => _menu(item, position),
      child: art,
    );
    final drag = _dragFor(item);
    final draggable = MistyDraggable(
      data: drag,
      feedback: SizedBox.square(dimension: size, child: Center(child: art)),
      onMenu: (position) => _menu(item, position),
      child: tile,
    );
    // The Trash takes its drops itself; folders take files.
    if (item.isTrash || !item.directory) return draggable;
    return DragTarget<MistyDrag>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        return data is FileDrag && data.desktopId != item.id && !data.paths.contains(item.path);
      },
      onAcceptWithDetails: (details) async {
        dropFeedback();
        try {
          await FileOps.moveInto(widget.runtime, (details.data as FileDrag).paths, item.path!);
        } catch (error) {
          _say('$error');
        }
      },
      builder: (context, candidates, _) => AnimatedScale(
        scale: candidates.isEmpty ? 1 : 1.12,
        duration: const Duration(milliseconds: 140),
        child: draggable,
      ),
    );
  }
}

/// A file on the desktop: a thumbnail for pictures, else its Finder icon.
class _FileArt extends StatelessWidget {
  const _FileArt({required this.item, required this.runtime, required this.size});

  final _Item item;
  final LinuxRuntime runtime;
  final double size;

  @override
  Widget build(BuildContext context) {
    final plain = FinderItemIcon(kind: item.directory ? 'folder' : 'file', name: item.label, size: size);
    if (item.directory || !_DesktopIconsState._isImage(item.label)) return plain;
    final host = runtime.hostPathForGuest(item.path!);
    if (host == null) return plain;
    return Container(
      constraints: BoxConstraints(maxWidth: size, maxHeight: size),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 5, offset: Offset(0, 2))],
      ),
      child: Image.file(
        File(host),
        fit: BoxFit.contain,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (context, error, stack) => plain,
      ),
    );
  }
}

class _IconTile extends StatefulWidget {
  const _IconTile({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    required this.child,
  });

  final String label;
  final bool selected;
  final ValueChanged<PointerDeviceKind> onTap;
  final ValueChanged<Offset> onMenu;
  final Widget child;

  @override
  State<_IconTile> createState() => _IconTileState();
}

class _IconTileState extends State<_IconTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.selected || _pressed;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (details) {
          setState(() => _pressed = false);
          widget.onTap(details.kind);
        },
        onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              decoration: BoxDecoration(
                color: on ? const Color(0x47000000) : null,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: on ? const Color(0x59FFFFFF) : Colors.transparent,
                  width: 0.8,
                ),
              ),
              child: widget.child,
            ),
            const SizedBox(height: 1),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: on ? const Color(0xFF0A5BCB) : null,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  shadows: on ? null : const [Shadow(color: Color(0xB3000000), blurRadius: 4, offset: Offset(0, 1))],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
