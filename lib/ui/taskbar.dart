import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_scope.dart';
import '../core/format.dart';
import '../core/linux_apps.dart';
import '../models/window_state.dart';
import '../services/linux_runtime.dart';
import '../state/desktop_state.dart';
import 'app_actions.dart';
import 'calendar_sheet.dart';
import 'dock.dart';
import 'drag_payload.dart';
import 'glass.dart';
import 'mac_icons.dart';
import 'mac_menu.dart';
import 'mobile_status_bar.dart' show IosBatteryGlyph;

/// Height of the taskbar, without the system gesture strip under it.
const double kTaskbarHeight = 46;

/// The taskbar desktop layout: Start, search, the pinned and open apps in the
/// middle, and the clock, network and battery on the right.
class Taskbar extends StatefulWidget {
  const Taskbar({
    super.key,
    required this.bottomInset,
    required this.startOpen,
    required this.onStart,
    required this.onSearch,
    required this.onControlCenter,
    required this.onOpen,
  });

  /// The system gesture strip: painted, but kept free of buttons.
  final double bottomInset;
  final bool startOpen;
  final VoidCallback onStart;
  final VoidCallback onSearch;
  final VoidCallback onControlCenter;
  final ValueChanged<AppId> onOpen;

  @override
  State<Taskbar> createState() => _TaskbarState();
}

class _TaskbarState extends State<Taskbar> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  /// Opens an app, brings its window forward, or tucks it away when it is
  /// already in front. With several windows, clicks go through them.
  void _tap(AppId app, DesktopState desktop) {
    HapticFeedback.selectionClick();
    final windows = desktop.ordered.where((w) => w.app == app).toList();
    if (windows.isEmpty) {
      widget.onOpen(app);
      return;
    }
    final focused = desktop.focused;
    if (focused?.app != app) {
      desktop.focus(windows.last.id);
    } else if (windows.length > 1) {
      desktop.focus(windows.first.id);
    } else {
      desktop.minimize(focused!.id);
    }
  }

  Future<void> _menu(AppId app, Offset position, {required bool pinned}) async {
    final scope = AppScope.of(context);
    final desktop = scope.desktop;
    final windows = desktop.windows.where((w) => w.app == app).toList();
    final choice = await showMacMenu<Object>(
      context,
      position,
      title: app.title,
      <MacMenuItem<Object>>[
        for (final window in windows) MacMenuItem(window.title, window.id, checked: desktop.focused?.id == window.id),
        if (windows.isNotEmpty) const MacMenuItem.divider(),
        MacMenuItem(windows.isEmpty ? 'Open' : 'New Window', 'new'),
        MacMenuItem(pinned ? 'Unpin from Taskbar' : 'Pin to Taskbar', 'pin'),
        if (windows.isNotEmpty)
          MacMenuItem(windows.length > 1 ? 'Close All Windows' : 'Close Window', 'close', destructive: true),
      ],
    );
    switch (choice) {
      case final int id:
        desktop.focus(id);
      case 'new':
        windows.isEmpty ? widget.onOpen(app) : desktop.open(app, newWindow: true);
      case 'pin':
        pinned ? await scope.settings.removeFromDock(app.name) : await scope.settings.addToDock(app.name);
      case 'close':
        for (final window in windows) {
          desktop.close(window.id);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final desktop = scope.desktop;
    final stats = scope.stats;
    final screen = MediaQuery.sizeOf(context);
    final pinned = scope.settings.dockApps(Dock.pinnedFor(screen), AppId.values);
    final apps = <AppId>[
      ...pinned,
      for (final app in AppId.values)
        if (!pinned.contains(app) && desktop.isRunning(app)) app,
    ];
    final now = DateTime.now();
    final roomy = screen.width >= 640;
    final focused = desktop.focused?.app;

    return Glass(
      tint: const Color(0xA6141418),
      rim: false,
      sheen: false,
      child: Container(
        height: kTaskbarHeight + widget.bottomInset,
        padding: EdgeInsets.only(bottom: widget.bottomInset),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0x26FFFFFF), width: 0.7)),
        ),
        child: DragTarget<MistyDrag>(
          onWillAcceptWithDetails: (details) {
            final data = details.data;
            return data is AppDrag && !pinned.contains(data.app);
          },
          onAcceptWithDetails: (details) {
            dropFeedback();
            scope.settings.addToDock((details.data as AppDrag).app.name);
          },
          builder: (context, candidates, rejected) => Row(
            children: [
              // Balances the tray so the apps sit in the middle of the screen.
              if (roomy) const SizedBox(width: 172) else const SizedBox(width: 4),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _TaskButton(
                          tooltip: 'Start',
                          active: widget.startOpen,
                          onTap: widget.onStart,
                          child: const LaunchpadIcon(size: 28),
                        ),
                        _TaskButton(
                          tooltip: 'Search',
                          onTap: widget.onSearch,
                          child: const Icon(Icons.search_rounded, size: 22, color: Colors.white),
                        ),
                        for (final app in apps)
                          MistyDraggable(
                            data: AppDrag(app, fromDock: pinned.contains(app)),
                            feedback: AppDragFeedback(app: app, size: 34),
                            onMenu: (position) => _menu(app, position, pinned: pinned.contains(app)),
                            child: _TaskButton(
                              tooltip: app.title,
                              running: desktop.isRunning(app),
                              active: focused == app,
                              onTap: () => _tap(app, desktop),
                              onMenu: (position) => _menu(app, position, pinned: pinned.contains(app)),
                              child: MacAppIcon(app: app, size: 30),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: roomy ? 172 : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ListenableBuilder(
                      listenable: stats,
                      builder: (context, _) => _TrayButton(
                        tooltip: 'Control Center',
                        onTap: widget.onControlCenter,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              stats.connection == 'offline' ? Icons.wifi_off_rounded : Icons.wifi_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 7),
                            const Icon(Icons.volume_up_rounded, size: 16, color: Colors.white),
                            const SizedBox(width: 7),
                            IosBatteryGlyph(level: stats.batteryLevel, charging: stats.charging),
                          ],
                        ),
                      ),
                    ),
                    _TrayButton(
                      tooltip: 'Calendar',
                      onTap: () => showCalendarSheet(context),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${lockTime(now)} ${meridiem(now)}', style: _clockStyle),
                          Text('${now.month}/${now.day}/${now.year}', style: _clockStyle),
                        ],
                      ),
                    ),
                    // The far corner: show the desktop.
                    Tooltip(
                      message: 'Show Desktop',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: desktop.toggleShowDesktop,
                        child: const SizedBox(
                          width: 14,
                          height: kTaskbarHeight,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: SizedBox(width: 1, height: 18, child: ColoredBox(color: Color(0x40FFFFFF))),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const TextStyle _clockStyle = TextStyle(
    color: Colors.white,
    fontSize: 11.5,
    height: 1.25,
    fontWeight: FontWeight.w500,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

class _TrayButton extends StatelessWidget {
  const _TrayButton({required this.tooltip, required this.onTap, required this.child});

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          hoverColor: const Color(0x1FFFFFFF),
          onTap: onTap,
          child: SizedBox(
            height: 38,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Center(widthFactor: 1, child: child)),
          ),
        ),
      ),
    );
  }
}

/// A taskbar button: a soft plate while its app is in front, and a line under
/// it while the app runs (longer for the one in front).
class _TaskButton extends StatelessWidget {
  const _TaskButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.onMenu,
    this.running = false,
    this.active = false,
  });

  final String tooltip;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  final bool running;
  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1.5),
        child: Material(
          color: active ? const Color(0x29FFFFFF) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            hoverColor: const Color(0x1FFFFFFF),
            onTap: onTap,
            onSecondaryTapUp: onMenu == null ? null : (details) => onMenu!(details.globalPosition),
            child: SizedBox(
              width: 42,
              height: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  child,
                  Positioned(
                    bottom: 1,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: !running ? 0 : (active ? 16 : 6),
                      height: 3,
                      decoration: BoxDecoration(
                        color: active ? const Color(0xFF4CB2FF) : const Color(0xB3FFFFFF),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Start menu: search, pinned apps, every app, recent files, and the
/// person with the lock button.
class StartMenu extends StatefulWidget {
  const StartMenu({
    super.key,
    required this.bottom,
    required this.top,
    required this.onClose,
    required this.onOpen,
    required this.onOpenLinux,
    required this.onOpenFolder,
    required this.onLock,
  });

  /// Space the taskbar takes under the menu, and what is kept above it.
  final double bottom;
  final double top;
  final VoidCallback onClose;
  final ValueChanged<AppId> onOpen;
  final ValueChanged<LinuxApp> onOpenLinux;
  final ValueChanged<String> onOpenFolder;
  final VoidCallback onLock;

  @override
  State<StartMenu> createState() => _StartMenuState();
}

class _StartMenuState extends State<StartMenu> {
  final TextEditingController _search = TextEditingController();
  bool _all = false;
  List<({String name, String folder, DateTime modified})>? _recent;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The files changed last in the usual folders.
  List<({String name, String folder, DateTime modified})> _findRecent(LinuxRuntime runtime) {
    final files = <({String name, String folder, DateTime modified})>[];
    for (final folder in const <String>['/root', '/root/Desktop', '/root/Documents', '/root/Downloads', '/root/Notes', '/root/Pictures']) {
      try {
        final host = runtime.hostPathForGuest(folder);
        if (host == null || !Directory(host).existsSync()) continue;
        for (final entity in Directory(host).listSync(followLinks: false).take(400)) {
          if (entity is! File) continue;
          final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
          if (name.startsWith('.')) continue;
          files.add((name: name, folder: folder, modified: entity.statSync().modified));
        }
      } catch (_) {}
    }
    files.sort((a, b) => b.modified.compareTo(a.modified));
    return files.take(6).toList();
  }

  static String _ago(DateTime time) {
    final gap = DateTime.now().difference(time);
    if (gap.inMinutes < 1) return 'Just now';
    if (gap.inMinutes < 60) return '${gap.inMinutes}m ago';
    if (gap.inHours < 24) return '${gap.inHours}h ago';
    if (gap.inDays < 7) return '${gap.inDays}d ago';
    return '${time.month}/${time.day}/${time.year}';
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(580.0, screen.width - 24);
    final height = math.min(600.0, screen.height - widget.bottom - widget.top - 20);
    final query = _search.text.trim().toLowerCase();
    final recent = _recent ??= _findRecent(scope.runtime);
    final columns = width >= 520 ? 6 : 4;

    final linux = <LinuxApp>[
      for (final app in kLinuxApps)
        if (app.id != 'chrome' && linuxAppPresent(scope.runtime, app)) app,
    ];
    bool matches(String title, String subtitle) =>
        query.isEmpty || title.toLowerCase().contains(query) || subtitle.toLowerCase().contains(query);
    final entries = <({MistyDrag drag, Widget icon, String label, String title, VoidCallback open})>[
      for (final app in AppId.values)
        if (matches(app.title, app.subtitle))
          (
            drag: AppDrag(app),
            icon: MacAppIcon(app: app, size: 40),
            label: app.shortTitle,
            title: app.title,
            open: () => widget.onOpen(app),
          ),
      for (final app in linux)
        if (matches(app.title, app.subtitle))
          (
            drag: LinuxAppDrag(app),
            icon: LinuxAppIcon(app: app, size: 40),
            label: app.shortTitle,
            title: app.title,
            open: () => widget.onOpenLinux(app),
          ),
    ];
    final everything = _all || query.isNotEmpty;
    final short = height < 440;
    final shown = everything ? entries : entries.take(columns * (short ? 2 : 3)).toList();

    Widget header(String title, String? action, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.fromLTRB(26, 14, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
              ),
              if (action != null)
                Material(
                  color: const Color(0x1FFFFFFF),
                  borderRadius: BorderRadius.circular(5),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(5),
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text(action, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500)),
                    ),
                  ),
                ),
            ],
          ),
        );

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onClose),
        ),
        Positioned(
          left: (screen.width - width) / 2,
          bottom: widget.bottom + 10,
          width: width,
          height: height,
          child: Glass(
            borderRadius: BorderRadius.circular(12),
            tint: const Color(0xC21A1A20),
            shadow: true,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 20, 22, 2),
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) {
                          if (entries.isNotEmpty) entries.first.open();
                        },
                        style: const TextStyle(color: Colors.white, fontSize: 13.5),
                        textAlignVertical: TextAlignVertical.center,
                        decoration: InputDecoration(
                          hintText: 'Search apps',
                          hintStyle: const TextStyle(color: Color(0x99FFFFFF)),
                          prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xB3FFFFFF)),
                          prefixIconConstraints: const BoxConstraints(minWidth: 36),
                          isCollapsed: true,
                          filled: true,
                          fillColor: const Color(0x24FFFFFF),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide.none),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide.none),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(17),
                            borderSide: const BorderSide(color: Color(0xFF4CB2FF), width: 1.4),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 8),
                      children: [
                        header(
                          query.isNotEmpty ? 'Results' : (_all ? 'All apps' : 'Pinned'),
                          query.isNotEmpty ? null : (_all ? 'Back' : 'All apps'),
                          () => setState(() => _all = !_all),
                        ),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            mainAxisExtent: 80,
                          ),
                          itemCount: shown.length,
                          itemBuilder: (context, i) {
                            final entry = shown[i];
                            return MistyDraggable(
                              data: entry.drag,
                              feedback: entry.icon,
                              onMoved: widget.onClose,
                              child: Tooltip(
                                message: entry.title,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  hoverColor: const Color(0x1FFFFFFF),
                                  onTap: entry.open,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      entry.icon,
                                      const SizedBox(height: 6),
                                      Text(
                                        entry.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Colors.white, fontSize: 11.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        if (!everything && recent.isNotEmpty) ...[
                          header('Recent', null, null),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Wrap(
                              children: [
                                for (final file in recent)
                                  SizedBox(
                                    width: (width - 36) / 2,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(6),
                                      hoverColor: const Color(0x1FFFFFFF),
                                      onTap: () => widget.onOpenFolder(file.folder),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                        child: Row(
                                          children: [
                                            FinderItemIcon(kind: 'file', name: file.name, size: 32),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    file.name,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                                                  ),
                                                  Text(
                                                    _ago(file.modified),
                                                    style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Container(
                    height: 50,
                    padding: const EdgeInsets.only(left: 24, right: 16),
                    decoration: const BoxDecoration(
                      color: Color(0x33000000),
                      border: Border(top: BorderSide(color: Color(0x1FFFFFFF), width: 0.7)),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: const Color(0xFF5E6BE8),
                          child: Text(
                            scope.settings.userName.characters.first.toUpperCase(),
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            scope.settings.userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                        ),
                        _TrayButton(
                          tooltip: 'System Settings',
                          onTap: () => widget.onOpen(AppId.settings),
                          child: const Icon(Icons.settings_rounded, size: 18, color: Colors.white),
                        ),
                        _TrayButton(
                          tooltip: 'Lock',
                          onTap: widget.onLock,
                          child: const Icon(Icons.power_settings_new_rounded, size: 18, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
