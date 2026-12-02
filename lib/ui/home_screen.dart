import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_scope.dart';
import '../core/format.dart';
import '../core/linux_apps.dart';
import '../models/window_state.dart';
import '../services/file_ops.dart';
import '../services/linux_runtime.dart';
import '../services/system_stats.dart';
import 'calendar_sheet.dart';
import 'drag_payload.dart';
import 'glass.dart';
import 'mac_icons.dart';
import 'trash.dart';

/// Everything behind the windows.
///
/// The Desktop experience gets a macOS desktop: glass widgets on the left and
/// folder icons on the right. The Mobile experience gets an iPhone-style home
/// screen: widgets, a 4-column icon grid, a Linux apps page, a Search pill and
/// a glass Dock.
class HomeLayer extends StatelessWidget {
  const HomeLayer({
    super.key,
    required this.mobile,
    required this.cursorMode,
    required this.topInset,
    required this.bottomInset,
    required this.stats,
    required this.runtime,
    required this.onOpenApp,
    required this.onOpenLinux,
    required this.onOpenFolder,
    this.onControlCenter,
    required this.onLaunchpad,
    required this.onSpotlight,
  });

  final bool mobile;
  final bool cursorMode;
  final double topInset;
  final double bottomInset;
  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<AppId> onOpenApp;
  final ValueChanged<LinuxApp> onOpenLinux;
  final ValueChanged<String> onOpenFolder;

  /// Opens Control Center (the expanded system widget).
  final VoidCallback? onControlCenter;
  final VoidCallback onLaunchpad;
  final VoidCallback onSpotlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: topInset, bottom: bottomInset),
      child: mobile
          ? MobileHome(
              stats: stats,
              runtime: runtime,
              onOpenApp: onOpenApp,
              onOpenLinux: onOpenLinux,
              onLaunchpad: onLaunchpad,
              onSpotlight: onSpotlight,
              onOpenFolder: onOpenFolder,
              onControlCenter: onControlCenter,
            )
          : _DesktopHome(
              cursorMode: cursorMode,
              stats: stats,
              runtime: runtime,
              onOpenFolder: onOpenFolder,
              onControlCenter: onControlCenter,
            ),
    );
  }
}

const _labelShadow = [
  Shadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 1)),
];

/// Rebuilds its child every 20 seconds so clocks stay current.
class _Ticker extends StatefulWidget {
  const _Ticker({required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, DateTime.now());
}

// ============================================================= Desktop home

class _DesktopFolder {
  const _DesktopFolder(this.label, this.path, this.kind);

  final String label;
  final String path;
  final FolderKind kind;
}

const _desktopFolders = <_DesktopFolder>[
  _DesktopFolder('Home', '/root', FolderKind.home),
  _DesktopFolder('Projects', '/root/Projects', FolderKind.projects),
  _DesktopFolder('Downloads', '/root/Downloads', FolderKind.downloads),
  _DesktopFolder('Phone', '/mnt/android', FolderKind.phone),
];

class _DesktopHome extends StatelessWidget {
  const _DesktopHome({
    required this.cursorMode,
    required this.stats,
    required this.runtime,
    required this.onOpenFolder,
    this.onControlCenter,
  });

  final bool cursorMode;
  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<String> onOpenFolder;
  final VoidCallback? onControlCenter;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final showWidgets = width >= 560 && height >= 300;
        final iconSize = height < 360 ? 52.0 : 64.0;
        final widgetSize = math.min(170.0, (height - 40) / 2 - 8);
        return Stack(
          children: [
            if (showWidgets)
              Positioned(
                left: 20,
                top: 18,
                child: Column(
                  children: [
                    SizedBox.square(dimension: widgetSize, child: const CalendarWidget()),
                    const SizedBox(height: 16),
                    SizedBox.square(
                      dimension: widgetSize,
                      child: SystemWidget(stats: stats, runtime: runtime, onTap: onControlCenter),
                    ),
                  ],
                ),
              ),
            Positioned(
              right: 14,
              top: 14,
              bottom: 8,
              child: Wrap(
                direction: Axis.vertical,
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final folder in _desktopFolders)
                    // Files dragged from Finder onto a desktop folder move
                    // into it.
                    DragTarget<MistyDrag>(
                      onWillAcceptWithDetails: (details) => details.data is FileDrag,
                      onAcceptWithDetails: (details) async {
                        dropFeedback();
                        try {
                          await FileOps.moveInto(
                            AppScope.of(context).runtime,
                            (details.data as FileDrag).paths,
                            folder.path,
                          );
                        } catch (_) {}
                      },
                      builder: (context, candidates, _) => AnimatedScale(
                        scale: candidates.isEmpty ? 1 : 1.12,
                        duration: const Duration(milliseconds: 140),
                        child: _DesktopIcon(
                          folder: folder,
                          iconSize: iconSize,
                          cursorMode: cursorMode,
                          onOpen: () => onOpenFolder(folder.path),
                        ),
                      ),
                    ),
                  // The Trash sits with the desktop icons: drop files or a
                  // Dock app on it.
                  SizedBox(
                    width: iconSize + 30,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TrashIcon(
                        size: iconSize + 4,
                        onOpen: () => onOpenFolder(FileOps.trashFiles),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DesktopIcon extends StatefulWidget {
  const _DesktopIcon({
    required this.folder,
    required this.iconSize,
    required this.cursorMode,
    required this.onOpen,
  });

  final _DesktopFolder folder;
  final double iconSize;
  final bool cursorMode;
  final VoidCallback onOpen;

  @override
  State<_DesktopIcon> createState() => _DesktopIconState();
}

class _DesktopIconState extends State<_DesktopIcon> {
  bool _selected = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final highlight = _selected || _hover;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // With a mouse cursor a single click selects and a double click
        // opens, like Finder; with direct touch one tap opens.
        onTap: widget.cursorMode
            ? () => setState(() => _selected = !_selected)
            : widget.onOpen,
        onDoubleTap: widget.cursorMode ? widget.onOpen : null,
        child: SizedBox(
          width: widget.iconSize + 30,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: highlight ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: MacFolderIcon(size: widget.iconSize, kind: widget.folder.kind),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: _selected ? const Color(0xFF0A64D6) : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  widget.folder.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    shadows: _labelShadow,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================================================================ Widgets

/// Calendar widget: weekday, the date and the time.
class CalendarWidget extends StatelessWidget {
  const CalendarWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      onTap: () => showCalendarSheet(context),
      semanticsLabel: 'Calendar',
      child: Glass(
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: _Ticker(
          builder: (context, now) => LayoutBuilder(
            builder: (context, constraints) {
              final big = math.min(64.0, constraints.maxHeight * 0.46);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    weekdayLong(now).toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFFFF6961),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  Text(
                    '${now.day}',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: big,
                      fontWeight: FontWeight.w300,
                      height: 1.05,
                      letterSpacing: -1,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    monthLong(now),
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${lockTime(now)} ${meridiem(now)}',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Battery, memory and Linux status at a glance.
class SystemWidget extends StatelessWidget {
  const SystemWidget({super.key, required this.stats, required this.runtime, this.onTap});

  final SystemStats stats;
  final LinuxRuntime runtime;

  /// Expands the widget (opens Control Center with battery, memory, Linux).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final widget = Glass(
      borderRadius: BorderRadius.circular(22),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: ListenableBuilder(
        listenable: Listenable.merge([stats, runtime]),
        builder: (context, _) {
          final battery = stats.batteryLevel.clamp(0, 100).toInt();
          final memory = stats.ramTotalMb == 0
              ? 0.0
              : (stats.ramUsedMb / stats.ramTotalMb).clamp(0.0, 1.0).toDouble();
          final ready = runtime.status == RuntimeStatus.ready;
          return LayoutBuilder(
            builder: (context, constraints) {
              final ring = math.min(58.0, (constraints.maxWidth - 12) / 2);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _Ring(
                        size: ring,
                        value: battery / 100,
                        color: battery <= 20 ? const Color(0xFFFF453A) : const Color(0xFF32D74B),
                        icon: stats.charging ? Icons.bolt_rounded : Icons.battery_full_rounded,
                      ),
                      _Ring(
                        size: ring,
                        value: memory,
                        color: const Color(0xFF64D2FF),
                        icon: Icons.memory_rounded,
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    battery > 0 ? 'Battery $battery%' : 'Battery',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: ready ? const Color(0xFF32D74B) : const Color(0xFFFFD60A),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          ready ? 'Ubuntu ready' : 'Ubuntu starting',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          );
        },
      ),
    );
    if (onTap == null) return widget;
    return _Pressable(onTap: onTap!, semanticsLabel: 'System status', child: widget);
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, required this.value, required this.color, required this.icon});

  final double size;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RingPainter(value: value, color: color),
        child: Center(child: Icon(icon, color: Colors.white, size: size * 0.38)),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.value, required this.color});

  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.11;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = Colors.white.withValues(alpha: 0.18),
    );
    if (value > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.color != color;
}

// ================================================================ Mobile home

/// The Dock under every home page: the apps Misty is built around.
const _mobileDockApps = <AppId>[
  AppId.files,
  AppId.browser,
  AppId.terminal,
  AppId.claude,
];

/// The rest of Misty's apps on the first page. Like iOS, apps in the Dock
/// are not repeated in the grid.
const _homeApps = <AppId>[
  AppId.opencode,
  AppId.codex,
  AppId.gemini,
  AppId.notes,
  AppId.torrents,
  AppId.calculator,
  AppId.settings,
  AppId.desktop,
];

/// iPhone-style home screen for the Mobile experience.
class MobileHome extends StatefulWidget {
  const MobileHome({
    super.key,
    required this.stats,
    required this.runtime,
    required this.onOpenApp,
    required this.onOpenLinux,
    required this.onLaunchpad,
    required this.onSpotlight,
    this.onOpenFolder,
    this.onControlCenter,
  });

  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<AppId> onOpenApp;
  final ValueChanged<LinuxApp> onOpenLinux;
  final VoidCallback onLaunchpad;
  final VoidCallback onSpotlight;

  /// Opens Finder at a folder (the Trash on the home grid).
  final ValueChanged<String>? onOpenFolder;

  /// Opens Control Center from the system widget.
  final VoidCallback? onControlCenter;

  @override
  State<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends State<MobileHome> {
  final PageController _pages = PageController();
  int _page = 0;

  /// An app icon is being dragged: the Remove target shows at the top.
  bool _dragging = false;

  void _setDragging(bool value) {
    if (_dragging != value) setState(() => _dragging = value);
  }

  /// Hold an icon still to get its menu (Remove from Home Screen).
  Future<void> _showIconMenu(AppId app, Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromCenter(center: position, width: 1, height: 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(value: 'open', child: Text('Open ${app.shortTitle}')),
        const PopupMenuItem<String>(
          value: 'remove',
          child: Text('Remove from Home Screen', style: TextStyle(color: Color(0xFFFF453A))),
        ),
      ],
    );
    if (!mounted) return;
    if (choice == 'open') _openApp(app);
    if (choice == 'remove') await AppScope.of(context).settings.hideFromHome(app.name);
  }

  /// A home or Dock icon that can be held and dragged to Remove.
  Widget _draggableApp(AppId app, double size, Widget child) {
    return MistyDraggable(
      data: AppDrag(app, fromHome: true),
      feedback: AppDragFeedback(app: app, size: size),
      onDragStarted: () => _setDragging(true),
      onDragEnded: () => _setDragging(false),
      onMenu: (position) => _showIconMenu(app, position),
      child: child,
    );
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _openApp(AppId app) {
    HapticFeedback.selectionClick();
    widget.onOpenApp(app);
  }

  void _openLinux(LinuxApp app) {
    HapticFeedback.selectionClick();
    widget.onOpenLinux(app);
  }

  /// Opens the Linux folder the way iOS opens a folder: the home screen blurs
  /// and the folder grows into a panel with every Linux app.
  Future<void> _openLinuxFolder(double iconSize) {
    HapticFeedback.selectionClick();
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close the Linux folder',
      barrierColor: Colors.black.withValues(alpha: 0.18),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (context, animation, secondaryAnimation) => _LinuxFolderSheet(
        iconSize: iconSize,
        onOpen: (app) {
          Navigator.of(context).pop();
          _openLinux(app);
        },
        onAllApps: () {
          Navigator.of(context).pop();
          widget.onLaunchpad();
        },
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return AnimatedBuilder(
          animation: curved,
          builder: (context, child) => BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 14 * curved.value, sigmaY: 14 * curved.value),
            child: child,
          ),
          child: FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.82, end: 1).animate(curved),
              child: child,
            ),
          ),
        );
      },
    );
  }

  void _goToPage(int page) {
    _pages.animateToPage(page, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final landscape = width > height;
        // Icon size and columns follow the iPhone/iPad grid: 4 columns on a
        // phone, more on wide screens, ~60pt icons.
        final columns = landscape
            ? math.max(5, math.min(8, (width - 40) ~/ 96))
            : width >= 700
                ? 6
                : (width >= 520 ? 5 : 4);
        final iconSize = math.min(landscape ? 54.0 : 62.0, (width - 40) / columns * 0.68);
        final dockIcon = math.min(iconSize, 60.0);
        final dockHeight = dockIcon + 28;
        final hidden = AppScope.of(context).settings.homeHidden;
        final dockApps = [
          for (final app in _mobileDockApps)
            if (!hidden.contains(app.name)) app,
        ];
        return Stack(
          fit: StackFit.expand,
          children: [
        Column(
          children: [
            Expanded(
              // No per-page repaint boundaries: pages repaint while they
              // slide, so their glass stays aligned with the wallpaper.
              child: PageView.custom(
                controller: _pages,
                onPageChanged: (page) => setState(() => _page = page),
                childrenDelegate: SliverChildListDelegate(
                  addRepaintBoundaries: false,
                  [
                  _HomePage(
                    columns: columns,
                    iconSize: iconSize,
                    landscape: landscape,
                    stats: widget.stats,
                    runtime: widget.runtime,
                    onOpenApp: _openApp,
                    onOpenLinuxFolder: () => _openLinuxFolder(iconSize),
                    onControlCenter: widget.onControlCenter,
                    apps: [
                      for (final app in _homeApps)
                        if (!hidden.contains(app.name)) app,
                    ],
                    wrapApp: (app, child) => _draggableApp(app, iconSize, child),
                    onOpenTrash: widget.onOpenFolder == null
                        ? null
                        : () => widget.onOpenFolder!(FileOps.trashFiles),
                  ),
                  _LinuxPage(
                    columns: columns,
                    iconSize: iconSize,
                    onOpenLinux: _openLinux,
                    onAllApps: widget.onLaunchpad,
                  ),
                  ],
                ),
              ),
            ),
            _PagePill(page: _page, pages: 2, onSearch: widget.onSpotlight, onPage: _goToPage),
            SizedBox(height: landscape ? 4 : 10),
            Padding(
              padding: EdgeInsets.fromLTRB(landscape ? width * 0.18 : 12, 0, landscape ? width * 0.18 : 12, 8),
              child: Glass(
                borderRadius: BorderRadius.circular(dockHeight * 0.36),
                tint: GlassTint.dark,
                child: SizedBox(
                  height: dockHeight,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final app in dockApps)
                        _draggableApp(
                          app,
                          dockIcon,
                          _Pressable(
                            onTap: () => _openApp(app),
                            semanticsLabel: app.shortTitle,
                            child: MacAppIcon(app: app, size: dockIcon),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
            // While an icon is dragged: drop it here to take it off the Home
            // Screen (it stays in Launchpad and Search).
            Positioned(
              top: 6,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_dragging,
                child: AnimatedOpacity(
                  opacity: _dragging ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Center(
                    child: DragTarget<MistyDrag>(
                      onWillAcceptWithDetails: (details) {
                        final data = details.data;
                        return data is AppDrag && data.fromHome;
                      },
                      onAcceptWithDetails: (details) {
                        dropFeedback();
                        AppScope.of(context).settings.hideFromHome((details.data as AppDrag).app.name);
                      },
                      builder: (context, candidates, _) => AnimatedScale(
                        scale: candidates.isEmpty ? 1 : 1.1,
                        duration: const Duration(milliseconds: 140),
                        child: Glass(
                          borderRadius: BorderRadius.circular(26),
                          tint: candidates.isEmpty ? GlassTint.dark : const Color(0xCCFF3B30),
                          padding: const EdgeInsets.fromLTRB(10, 6, 18, 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.asset(
                                candidates.isEmpty
                                    ? 'assets/icons/apps/trash.png'
                                    : 'assets/icons/apps/trash_full.png',
                                width: 34,
                                height: 34,
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'Remove',
                                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HomePage extends StatelessWidget {
  const _HomePage({
    required this.columns,
    required this.iconSize,
    required this.landscape,
    required this.stats,
    required this.runtime,
    required this.onOpenApp,
    required this.onOpenLinuxFolder,
    required this.apps,
    required this.wrapApp,
    this.onOpenTrash,
    this.onControlCenter,
  });

  final int columns;
  final double iconSize;
  final bool landscape;
  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<AppId> onOpenApp;
  final VoidCallback onOpenLinuxFolder;

  /// Apps on this page (the home grid minus any the user removed).
  final List<AppId> apps;

  /// Makes an icon draggable (to Remove) with a hold-for-menu.
  final Widget Function(AppId app, Widget child) wrapApp;

  /// Opens the Trash in Finder (the Trash icon on the home grid).
  final VoidCallback? onOpenTrash;

  /// Opens Control Center from the system widget.
  final VoidCallback? onControlCenter;

  @override
  Widget build(BuildContext context) {
    final icons = <Widget>[
      for (final app in apps)
        wrapApp(
          app,
          _HomeIcon(
            label: app.shortTitle,
            size: iconSize,
            onTap: () => onOpenApp(app),
            child: MacAppIcon(app: app, size: iconSize),
          ),
        ),
      _HomeIcon(
        label: 'Linux',
        size: iconSize,
        onTap: onOpenLinuxFolder,
        child: _LinuxFolderIcon(size: iconSize),
      ),
      if (onOpenTrash != null)
        SizedBox(
          width: iconSize + 22,
          child: TrashIcon(
            size: iconSize,
            onOpen: onOpenTrash!,
            labelStyle: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              shadows: _labelShadow,
            ),
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 18.0;
        final widgetSide = (constraints.maxWidth - 44 - gap) / 2;
        final showWidgets = !landscape && constraints.maxHeight > widgetSide + iconSize * 4;
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(22, landscape ? 10 : 16, 22, 12),
          child: Column(
            children: [
              if (showWidgets) ...[
                Row(
                  children: [
                    SizedBox.square(dimension: widgetSide, child: const CalendarWidget()),
                    SizedBox(width: gap),
                    SizedBox.square(
                      dimension: widgetSide,
                      child: SystemWidget(stats: stats, runtime: runtime, onTap: onControlCenter),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
              ],
              _IconGrid(columns: columns, iconSize: iconSize, children: icons),
            ],
          ),
        );
      },
    );
  }
}

/// The open Linux folder: its name above a frosted panel of app icons.
class _LinuxFolderSheet extends StatelessWidget {
  const _LinuxFolderSheet({
    required this.iconSize,
    required this.onOpen,
    required this.onAllApps,
  });

  final double iconSize;
  final ValueChanged<LinuxApp> onOpen;
  final VoidCallback onAllApps;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final panelWidth = math.min(size.width - 48, 420.0);
    final columns = panelWidth >= 380 ? 4 : 3;
    final icon = math.min(iconSize, (panelWidth - 40) / columns * 0.66);
    return SafeArea(
      child: Center(
        child: SizedBox(
          width: panelWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Linux',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          decoration: TextDecoration.none,
                          shadows: _labelShadow,
                        ),
                      ),
                    ),
                    _Pressable(
                      onTap: onAllApps,
                      semanticsLabel: 'All apps',
                      child: Glass(
                        borderRadius: BorderRadius.circular(16),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: const Text(
                          'All Apps',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.height * 0.62),
                child: Glass(
                  borderRadius: BorderRadius.circular(38),
                  tint: GlassTint.light,
                  padding: const EdgeInsets.fromLTRB(14, 22, 14, 6),
                  child: Material(
                    type: MaterialType.transparency,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: _IconGrid(
                        columns: columns,
                        iconSize: icon,
                        children: [
                          for (final app in kLinuxApps)
                            _HomeIcon(
                              label: app.shortTitle,
                              size: icon,
                              onTap: () => onOpen(app),
                              child: LinuxAppIcon(app: app, size: icon),
                            ),
                        ],
                      ),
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
}

class _LinuxPage extends StatelessWidget {
  const _LinuxPage({
    required this.columns,
    required this.iconSize,
    required this.onOpenLinux,
    required this.onAllApps,
  });

  final int columns;
  final double iconSize;
  final ValueChanged<LinuxApp> onOpenLinux;
  final VoidCallback onAllApps;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 14),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Linux Apps',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      shadows: _labelShadow,
                    ),
                  ),
                ),
                _Pressable(
                  onTap: onAllApps,
                  semanticsLabel: 'All apps',
                  child: Glass(
                    borderRadius: BorderRadius.circular(16),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: const Text(
                      'All Apps',
                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _IconGrid(
            columns: columns,
            iconSize: iconSize,
            children: [
              for (final app in kLinuxApps)
                _HomeIcon(
                  label: app.shortTitle,
                  size: iconSize,
                  onTap: () => onOpenLinux(app),
                  child: LinuxAppIcon(app: app, size: iconSize),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A fixed-column grid that sizes rows to the icons, not to the screen.
class _IconGrid extends StatelessWidget {
  const _IconGrid({required this.columns, required this.iconSize, required this.children});

  final int columns;
  final double iconSize;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final slice = children.sublist(i, math.min(i + columns, children.length));
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: iconSize * 0.36),
          child: Row(
            children: [
              for (var c = 0; c < columns; c++)
                Expanded(child: c < slice.length ? Center(child: slice[c]) : const SizedBox.shrink()),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _HomeIcon extends StatelessWidget {
  const _HomeIcon({required this.label, required this.size, required this.onTap, required this.child});

  final String label;
  final double size;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      onTap: onTap,
      semanticsLabel: label,
      child: SizedBox(
        width: size + 22,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            child,
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                shadows: _labelShadow,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An iOS folder: a glass squircle holding tiny previews of its apps.
class _LinuxFolderIcon extends StatelessWidget {
  const _LinuxFolderIcon({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final mini = size * 0.24;
    final gap = size * 0.06;
    return SizedBox.square(
      dimension: size,
      child: Glass(
        borderRadius: BorderRadius.circular(size * 0.225),
        tint: GlassTint.light,
        child: Center(
          child: SizedBox(
            width: mini * 3 + gap * 2,
            child: Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final app in kLinuxApps.take(9)) LinuxAppIcon(app: app, size: mini),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The "Search" capsule above the Dock; it doubles as the page indicator.
class _PagePill extends StatelessWidget {
  const _PagePill({required this.page, required this.pages, required this.onSearch, required this.onPage});

  final int page;
  final int pages;
  final VoidCallback onSearch;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Pressable(
          onTap: onSearch,
          semanticsLabel: 'Search',
          child: Glass(
            borderRadius: BorderRadius.circular(16),
            tint: GlassTint.dark,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.search_rounded, color: Colors.white, size: 15),
                const SizedBox(width: 5),
                const Text(
                  'Search',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                for (var i = 0; i < pages; i++)
                  GestureDetector(
                    onTap: () => onPage(i),
                    child: Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: i == page ? 0.95 : 0.35),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Shrinks slightly while pressed, like iOS springboard icons.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.onTap, required this.child, required this.semanticsLabel});

  final VoidCallback onTap;
  final Widget child;
  final String semanticsLabel;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  void _set(bool value) {
    if (_down != value) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.9 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _down ? 0.75 : 1,
            duration: const Duration(milliseconds: 110),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
