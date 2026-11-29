import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_scope.dart';
import '../core/macos_design.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../state/desktop_state.dart';
import 'mac_icons.dart';

/// Geometry of the Dock for a given screen, shared by the Dock itself and by
/// the window manager (which keeps windows from sliding underneath it).
class DockMetrics {
  const DockMetrics._({
    required this.iconSize,
    required this.spacing,
    required this.padding,
    required this.bottomGap,
  });

  factory DockMetrics.of(Size screen) {
    final landscape = screen.width > screen.height;
    final short = screen.height < 480;
    final compact = screen.width < 600;
    final icon = short
        ? 38.0
        : landscape
            ? 46.0
            : compact
                ? (screen.width < 360 ? 42.0 : 48.0)
                : 54.0;
    return DockMetrics._(
      iconSize: icon,
      spacing: compact || short ? 8.0 : 10.0,
      padding: short ? 6.0 : 8.0,
      bottomGap: short ? 4.0 : 8.0,
    );
  }

  final double iconSize;
  final double spacing;
  final double padding;
  final double bottomGap;

  /// Height of the glass shelf (icons + running dots + padding).
  double get shelfHeight => iconSize + padding * 2 + 8;

  /// Space the window manager reserves above the system gesture area.
  double get reserved => shelfHeight + bottomGap + 6;
}

/// Something that can sit in the Dock: an app, or Launchpad.
class _DockEntry {
  const _DockEntry.app(AppId this.app) : launchpad = false;
  const _DockEntry.launchpad()
      : app = null,
        launchpad = true;

  final AppId? app;
  final bool launchpad;

  String get label => launchpad ? 'Launchpad' : app!.title;
}

/// Floating macOS Dock: frosted shelf, cosine magnification under the
/// pointer, name labels on hover, launch bounce, running indicators and a
/// separator before apps that are open but not kept in the Dock.
class Dock extends StatefulWidget {
  const Dock({
    super.key,
    required this.onOpen,
    required this.visible,
    this.onLaunchpad,
    this.onInteraction,
  });

  final ValueChanged<AppId> onOpen;
  final bool visible;
  final VoidCallback? onLaunchpad;

  /// Called when the user touches or hovers the Dock so the owner can keep the
  /// auto-hide timer alive while the Dock is in use.
  final VoidCallback? onInteraction;

  static List<AppId> pinnedFor(Size screen) {
    final roomy = screen.width >= 600;
    return roomy
        ? const <AppId>[
            AppId.files,
            AppId.terminal,
            AppId.browser,
            AppId.aiHub,
            AppId.desktop,
            AppId.notes,
            AppId.settings,
          ]
        : const <AppId>[
            AppId.files,
            AppId.terminal,
            AppId.browser,
            AppId.aiHub,
          ];
  }

  @override
  State<Dock> createState() => _DockState();
}

class _DockState extends State<Dock> with TickerProviderStateMixin {
  late final AnimationController _visibility;
  late final Animation<double> _fade;
  late final Animation<double> _slide;
  final Map<AppId, AnimationController> _bounces = <AppId, AnimationController>{};

  /// Pointer x inside the icon row while hovering, for magnification.
  double? _hoverX;
  int? _hoverIndex;

  @override
  void initState() {
    super.initState();
    _visibility = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      reverseDuration: const Duration(milliseconds: 240),
      value: widget.visible ? 1 : 0,
    );
    _fade = CurvedAnimation(
      parent: _visibility,
      curve: const Interval(0, 0.8, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    _slide = CurvedAnimation(
      parent: _visibility,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(Dock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _visibility.forward();
    } else {
      _visibility.reverse();
      _hoverX = null;
      _hoverIndex = null;
    }
  }

  @override
  void dispose() {
    _visibility.dispose();
    for (final controller in _bounces.values) {
      controller.dispose();
    }
    super.dispose();
  }

  AnimationController _bounceFor(AppId app) {
    return _bounces.putIfAbsent(
      app,
      () => AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      ),
    );
  }

  void _activate(_DockEntry entry, DesktopState desktop) {
    HapticFeedback.selectionClick();
    widget.onInteraction?.call();
    if (entry.launchpad) {
      widget.onLaunchpad?.call();
      return;
    }
    final app = entry.app!;
    if (!desktop.isRunning(app)) {
      // The macOS launch bounce, played once while the window appears.
      _bounceFor(app).forward(from: 0);
    }
    widget.onOpen(app);
  }

  /// Context menu for a running app (long-press or right-click).
  Future<void> _showAppMenu(
    BuildContext context,
    DesktopState desktop,
    AppId app,
    Offset globalPosition,
  ) async {
    if (!desktop.isRunning(app)) return;
    HapticFeedback.mediumImpact();
    final windows = desktop.windows.where((w) => w.app == app).toList();
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromCenter(center: globalPosition, width: 1, height: 1),
      Offset.zero & overlay.size,
    );
    final choice = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 30,
          child: Text(
            app.title,
            style: const TextStyle(color: MicroColors.subtle, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        for (final window in windows)
          PopupMenuItem<String>(
            value: 'focus:${window.id}',
            height: 38,
            child: Text(
              window.title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: 'new', height: 38, child: Text('New Window')),
        const PopupMenuItem<String>(value: 'hide', height: 38, child: Text('Minimize')),
        const PopupMenuItem<String>(
          value: 'quit',
          height: 38,
          child: Text('Quit', style: TextStyle(color: Sequoia.closeLight)),
        ),
      ],
    );
    if (choice == null) return;
    if (choice.startsWith('focus:')) {
      desktop.focus(int.parse(choice.substring(6)));
    } else if (choice == 'new') {
      desktop.open(app, newWindow: true);
    } else if (choice == 'hide') {
      for (final window in windows) {
        desktop.minimize(window.id);
      }
    } else if (choice == 'quit') {
      for (final window in windows) {
        desktop.close(window.id);
      }
    }
  }

  /// Cosine magnification: 1.0 far away, up to 1.45 right under the pointer.
  double _magnification(double centerX, double iconSize) {
    final hover = _hoverX;
    if (hover == null) return 1;
    final distance = (hover - centerX).abs();
    final reach = iconSize * 2.6;
    if (distance >= reach) return 1;
    return 1 + 0.45 * (math.cos(math.pi * distance / reach) + 1) / 2;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = AppScope.of(context).desktop;
    final screen = MediaQuery.sizeOf(context);
    final metrics = DockMetrics.of(screen);
    final pinned = Dock.pinnedFor(screen);
    final entries = <_DockEntry>[
      _DockEntry.app(pinned.first),
      const _DockEntry.launchpad(),
      for (final app in pinned.skip(1)) _DockEntry.app(app),
    ];
    final extras = <AppId>[
      for (final app in AppId.values)
        if (!pinned.contains(app) && desktop.isRunning(app)) app,
    ];
    final allEntries = <_DockEntry>[
      ...entries,
      for (final app in extras) _DockEntry.app(app),
    ];

    final size = metrics.iconSize;
    final slot = size + metrics.spacing;
    final separatorWidth = extras.isEmpty ? 0.0 : metrics.spacing * 2 + 1;
    final rowWidth = slot * allEntries.length - metrics.spacing + separatorWidth;
    final maxWidth = screen.width - 16;
    // Shrink icons rather than overflow on very narrow screens.
    final fit = rowWidth + metrics.padding * 2 > maxWidth
        ? (maxWidth - metrics.padding * 2) / rowWidth
        : 1.0;
    final iconSize = size * fit;
    final spacing = metrics.spacing * fit;

    double centerOf(int index) {
      var x = index * (iconSize + spacing) + iconSize / 2;
      if (extras.isNotEmpty && index >= entries.length) x += separatorWidth * fit;
      return x;
    }

    final labelIndex = _hoverIndex;
    final row = Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var index = 0; index < allEntries.length; index++) ...[
            if (index == entries.length && extras.isNotEmpty)
              Container(
                width: 1,
                height: iconSize * 0.8,
                margin: EdgeInsets.symmetric(horizontal: spacing, vertical: 6),
                color: Colors.white.withValues(alpha: 0.22),
              ),
            _DockItem(
              entry: allEntries[index],
              size: iconSize,
              running: allEntries[index].app != null && desktop.isRunning(allEntries[index].app!),
              scale: _magnification(centerOf(index), iconSize),
              bounce: allEntries[index].app == null ? null : _bounceFor(allEntries[index].app!),
              onTap: () => _activate(allEntries[index], desktop),
              onMenu: allEntries[index].app == null
                  ? null
                  : (position) => _showAppMenu(context, desktop, allEntries[index].app!, position),
            ),
            if (index != allEntries.length - 1) SizedBox(width: spacing),
          ],
        ],
      );

    return AnimatedBuilder(
      animation: _visibility,
      builder: (context, child) {
        return IgnorePointer(
          ignoring: !widget.visible,
          child: ExcludeSemantics(
            excluding: !widget.visible,
            child: Opacity(
              opacity: _fade.value.clamp(0.0, 1.0).toDouble(),
              child: Transform.translate(
                offset: Offset(0, (1 - _slide.value) * (metrics.shelfHeight + 24)),
                child: child,
              ),
            ),
          ),
        );
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: metrics.bottomGap),
        child: Center(
          child: MouseRegion(
            onEnter: (_) => widget.onInteraction?.call(),
            onHover: (event) {
              final x = event.localPosition.dx - metrics.padding;
              var index = (x / (iconSize + spacing)).floor();
              index = index.clamp(0, allEntries.length - 1).toInt();
              setState(() {
                _hoverX = x;
                _hoverIndex = index;
              });
            },
            onExit: (_) => setState(() {
              _hoverX = null;
              _hoverIndex = null;
            }),
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) {
                widget.onInteraction?.call();
                // Fingers get the same lift feedback as the hover magnifier.
                if (event.kind == PointerDeviceKind.touch) {
                  final x = event.localPosition.dx - metrics.padding;
                  setState(() => _hoverX = x);
                }
              },
              onPointerUp: (event) {
                if (event.kind == PointerDeviceKind.touch) {
                  setState(() => _hoverX = null);
                }
              },
              onPointerCancel: (_) => setState(() => _hoverX = null),
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.bottomCenter,
                children: [
                  // The glass shelf. No BackdropFilter: blurring over the
                  // native X11 surface can blank it on some GPUs.
                  Container(
                    padding: EdgeInsets.all(metrics.padding),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xC73A3A40), Color(0xD91C1C21)],
                      ),
                      borderRadius: BorderRadius.circular(metrics.iconSize * 0.42),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 0.8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.38),
                          blurRadius: 30,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: row,
                  ),
                  if (labelIndex != null && labelIndex < allEntries.length)
                    Positioned(
                      bottom: metrics.shelfHeight + iconSize * 0.55,
                      left: metrics.padding + centerOf(labelIndex) - 80,
                      width: 160,
                      child: IgnorePointer(
                        child: Center(child: _DockLabel(allEntries[labelIndex].label)),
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

class _DockLabel extends StatelessWidget {
  const _DockLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xE6303035),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.6),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _DockItem extends StatefulWidget {
  const _DockItem({
    required this.entry,
    required this.size,
    required this.running,
    required this.scale,
    required this.onTap,
    this.bounce,
    this.onMenu,
  });

  final _DockEntry entry;
  final double size;
  final bool running;
  final double scale;
  final AnimationController? bounce;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;

  @override
  State<_DockItem> createState() => _DockItemState();
}

class _DockItemState extends State<_DockItem> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final icon = widget.entry.launchpad
        ? LaunchpadIcon(size: size)
        : MacAppIcon(app: widget.entry.app!, size: size);
    final bounce = widget.bounce;
    Widget art = AnimatedScale(
      scale: widget.scale * (_pressed ? 0.88 : 1),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: icon,
    );
    if (bounce != null) {
      art = AnimatedBuilder(
        animation: bounce,
        builder: (context, child) {
          // Two decaying hops, like a launching macOS app.
          final t = bounce.value;
          final hop = t == 0 || t == 1 ? 0.0 : (math.sin(t * math.pi * 2).abs() * (1 - t));
          return Transform.translate(offset: Offset(0, -hop * size * 0.55), child: child);
        },
        child: art,
      );
    }
    return Semantics(
      button: true,
      label: widget.entry.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onTap,
          onLongPressStart: widget.onMenu == null
              ? null
              : (details) => widget.onMenu!(details.globalPosition),
          onSecondaryTapUp: widget.onMenu == null
              ? null
              : (details) => widget.onMenu!(details.globalPosition),
          child: SizedBox(
            width: size,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                art,
                const SizedBox(height: 3),
                RunningDot(active: widget.running),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Launchpad tile: a grid of coloured dots on a graphite squircle.
class LaunchpadIcon extends StatelessWidget {
  const LaunchpadIcon({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    const colors = <Color>[
      Color(0xFFFF5F57), Color(0xFFFEBC2E), Color(0xFF28C840),
      Color(0xFF0A84FF), Color(0xFFBF5AF2), Color(0xFF64D2FF),
      Color(0xFFFF9F0A), Color(0xFF30D158), Color(0xFFFF375F),
    ];
    final dot = size * 0.15;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.22),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF55555C), Color(0xFF2A2A2F)],
        ),
        boxShadow: [
          BoxShadow(color: const Color(0x44000000), blurRadius: size * 0.12, offset: Offset(0, size * 0.05)),
        ],
      ),
      alignment: Alignment.center,
      child: SizedBox(
        width: dot * 3 + dot * 0.7 * 2,
        child: Wrap(
          spacing: dot * 0.7,
          runSpacing: dot * 0.7,
          children: [
            for (final color in colors)
              Container(
                width: dot,
                height: dot,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(dot * 0.3)),
              ),
          ],
        ),
      ),
    );
  }
}
