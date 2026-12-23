import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/macos_design.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../state/desktop_state.dart';
import 'mac_icons.dart';
import 'window_snapshots.dart';

/// The window's own controls for apps whose toolbar reaches up into the title
/// bar, as Finder's does: the traffic lights, and a wrapper that makes a
/// strip drag the window (or, on Mobile, swipe down to go home).
class WindowChrome extends InheritedWidget {
  const WindowChrome({
    super.key,
    required this.lights,
    required this.handle,
    required this.focused,
    required this.mobile,
    required this.screen,
    required super.child,
  });

  final Widget lights;
  final Widget Function(Widget child) handle;
  final bool focused;
  final bool mobile;
  final Size screen;

  static WindowChrome? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowChrome>();

  @override
  bool updateShouldNotify(WindowChrome oldWidget) =>
      focused != oldWidget.focused || mobile != oldWidget.mobile || screen != oldWidget.screen;
}

/// Window chrome: a macOS title bar with traffic lights, rounded corners, a
/// soft shadow, edge snapping and resize handles (hidden when maximized).
///
/// Mobile keeps the same Mac window, fitted to the phone: it fills the width
/// with a small margin of wallpaper, its lights have finger-sized targets,
/// and swiping the title bar down goes home.
class WindowFrame extends StatelessWidget {
  const WindowFrame({
    super.key,
    required this.window,
    required this.desktop,
    required this.screen,
    required this.child,
    this.mobile = false,
    this.light = false,
  });

  final ManagedWindow window;
  final DesktopState desktop;
  final Size screen;
  final Widget child;
  final bool mobile;

  /// The content is light (the Terminal's white Basic profile): use the
  /// macOS light-appearance chrome so title bar and content match.
  final bool light;

  /// Finder, Notes and Settings draw their toolbar in the title bar, and
  /// Weather's sky reaches the top of its window.
  static bool isUnified(AppId app) =>
      app == AppId.files || app == AppId.notes || app == AppId.settings || app == AppId.weather;

  /// Calculator's title bar is the calculator itself: its colour, no title.
  static Color? plainBar(AppId app, {required bool mobile}) =>
      app == AppId.calculator ? (mobile ? Colors.black : const Color(0xFF1C1C1E)) : null;

  /// Linux programs get every pixel of a phone's width.
  bool get _margins =>
      mobile && !window.edgeToEdge && window.app != AppId.desktop && window.app != AppId.browser;

  @override
  Widget build(BuildContext context) {
    final focused = desktop.focused?.id == window.id;
    final maxed = window.maximized || mobile;
    final radius = _margins
        ? BorderRadius.circular(14)
        : maxed
            ? BorderRadius.zero
            : BorderRadius.circular(Sequoia.windowRadius);

    final lights = _TrafficLights(
      focused: focused,
      light: light,
      touch: mobile,
      onClose: () => desktop.close(window.id),
      onMinimize: () => mobile ? desktop.goHome() : desktop.minimize(window.id),
      onZoom: () => mobile
          ? desktop.toggleEdgeToEdge(window.id)
          : desktop.toggleMaximize(window.id, screen),
    );
    Widget handle(Widget child) => mobile
        ? _MobileHandle(desktop: desktop, child: child)
        : _DragHandle(window: window, desktop: desktop, screen: screen, child: child);

    final body = Offstage(
      // A minimized window keeps its state (shell, OpenCode, X11 surface)
      // but is neither painted nor hit-tested until it is restored.
      offstage: window.minimized,
      // No Opacity/Transform animation here: both break Android platform
      // views (the native X11 TextureView) and turn the window into a
      // blank surface. Entry motion is handled by AnimatedPositioned.
      child: Listener(
        onPointerDown: (_) => desktop.focus(window.id),
        child: Padding(
          padding: _margins ? const EdgeInsets.fromLTRB(6, 2, 6, 0) : EdgeInsets.zero,
          child: SnapshotWindow(
            id: window.id,
            minimized: window.minimized,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                // Sequoia casts one wide, soft shadow per window and lifts
                // the focused window instead of recolouring its chrome.
                boxShadow: maxed && !_margins
                    ? null
                    : Sequoia.panelShadow(opacity: focused ? 0.5 : 0.28),
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Material(
                  color: light ? Colors.white : MicroColors.windowBody,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Column(
                        children: [
                          if (!isUnified(window.app))
                            _TitleBar(
                              plain: plainBar(window.app, mobile: mobile),
                              window: window,
                              focused: focused,
                              light: light,
                              lights: lights,
                              handle: handle,
                            ),
                          Expanded(
                            child: WindowChrome(
                              lights: lights,
                              handle: handle,
                              focused: focused,
                              mobile: mobile,
                              screen: screen,
                              child: RepaintBoundary(child: child),
                            ),
                          ),
                        ],
                      ),
                      // The hairline rim macOS draws around every window:
                      // light on dark windows, dark on light ones.
                      if (!maxed || _margins)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: radius,
                                border: Border.all(
                                  color: light
                                      ? Colors.black.withValues(alpha: 0.18)
                                      : Colors.white.withValues(alpha: 0.16),
                                  width: 0.7,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (!maxed) ..._resizeHandles(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return ValueListenableBuilder<Rect>(
      valueListenable: window.geometry,
      child: body,
      builder: (context, rect, child) => AnimatedPositioned(
        // Dragging and resizing follow the pointer exactly; layout changes
        // (open, zoom, snap, rotation) glide.
        duration: desktop.interactingId == window.id
            ? Duration.zero
            : const Duration(milliseconds: 230),
        curve: Curves.easeOutCubic,
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: child!,
      ),
    );
  }

  /// Edges and corners. The edges are thin strips for a mouse (or the
  /// desktop cursor); the bottom corners keep a visible, finger-sized grip.
  List<Widget> _resizeHandles() {
    void resize({double? left, double? top, double? right, double? bottom}) {
      desktop.resizeEdges(window.id, screen, left: left, top: top, right: right, bottom: bottom);
    }

    Widget edge({
      required MouseCursor cursor,
      required void Function(Offset delta) onDelta,
      Widget? child,
    }) {
      return MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => desktop.beginInteraction(window.id),
          onPanUpdate: (d) => onDelta(d.delta),
          onPanEnd: (_) => desktop.endInteraction(),
          onPanCancel: desktop.endInteraction,
          child: child,
        ),
      );
    }

    return [
      Positioned(
        left: 0,
        top: Sequoia.titleBarHeight,
        bottom: 24,
        width: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeLeftRight,
          onDelta: (d) => resize(left: window.rect.left + d.dx),
        ),
      ),
      Positioned(
        right: 0,
        top: Sequoia.titleBarHeight,
        bottom: 24,
        width: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeLeftRight,
          onDelta: (d) => resize(right: window.rect.right + d.dx),
        ),
      ),
      Positioned(
        left: 24,
        right: 24,
        bottom: 0,
        height: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeUpDown,
          onDelta: (d) => resize(bottom: window.rect.bottom + d.dy),
        ),
      ),
      Positioned(
        left: 0,
        bottom: 0,
        width: 24,
        height: 24,
        child: edge(
          cursor: SystemMouseCursors.resizeDownLeft,
          onDelta: (d) => resize(left: window.rect.left + d.dx, bottom: window.rect.bottom + d.dy),
          child: Transform.flip(
            flipX: true,
            child: CustomPaint(painter: _ResizeGripPainter(light: light)),
          ),
        ),
      ),
      Positioned(
        right: 0,
        bottom: 0,
        width: 24,
        height: 24,
        child: edge(
          cursor: SystemMouseCursors.resizeDownRight,
          onDelta: (d) => resize(right: window.rect.right + d.dx, bottom: window.rect.bottom + d.dy),
          child: CustomPaint(painter: _ResizeGripPainter(light: light)),
        ),
      ),
    ];
  }
}

/// Mobile: swiping the title bar down goes back to the home screen, the
/// gesture people already use on a phone.
class _MobileHandle extends StatelessWidget {
  const _MobileHandle({required this.desktop, required this.child});

  final DesktopState desktop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 280) {
          HapticFeedback.lightImpact();
          desktop.goHome();
        }
      },
      child: child,
    );
  }
}

/// Moves the window with the pointer, snaps it at the screen edges, and zooms
/// it on a double click.
class _DragHandle extends StatefulWidget {
  const _DragHandle({
    required this.window,
    required this.desktop,
    required this.screen,
    required this.child,
  });

  final ManagedWindow window;
  final DesktopState desktop;
  final Size screen;
  final Widget child;

  @override
  State<_DragHandle> createState() => _DragHandleState();
}

class _DragHandleState extends State<_DragHandle> {
  static const double _edge = 6;

  SnapZone? _zoneFor(Offset global) {
    final screen = widget.screen;
    if (global.dy <= widget.desktop.topReserve + 2) return SnapZone.maximize;
    // Near a corner the window takes a quarter, along the side a half.
    final low = global.dy > screen.height * 0.78;
    final high = global.dy < widget.desktop.topReserve + screen.height * 0.16;
    if (global.dx <= _edge) {
      return low ? SnapZone.bottomLeft : (high ? SnapZone.topLeft : SnapZone.left);
    }
    if (global.dx >= screen.width - _edge) {
      return low ? SnapZone.bottomRight : (high ? SnapZone.topRight : SnapZone.right);
    }
    return null;
  }

  void _onPanStart(DragStartDetails details) {
    final desktop = widget.desktop;
    desktop.beginInteraction(widget.window.id);
    if (widget.window.maximized) {
      // Dragging a zoomed window out of its zoom, like macOS.
      desktop.toggleMaximize(widget.window.id, widget.screen);
      desktop.beginInteraction(widget.window.id);
    } else {
      desktop.unsnap(widget.window.id, details.globalPosition);
    }
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final desktop = widget.desktop;
    desktop.move(widget.window.id, details.delta, widget.screen);
    desktop.setSnapZone(_zoneFor(details.globalPosition));
  }

  void _onPanEnd() {
    final desktop = widget.desktop;
    final zone = desktop.snapZone;
    desktop.endInteraction();
    if (zone != null) {
      desktop.snap(widget.window.id, zone, widget.screen);
    } else {
      desktop.setSnapZone(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () => widget.desktop.toggleMaximize(widget.window.id, widget.screen),
      onPanStart: _onPanStart,
      onPanUpdate: _onPanUpdate,
      onPanEnd: (_) => _onPanEnd(),
      onPanCancel: _onPanEnd,
      child: widget.child,
    );
  }
}

/// The macOS title bar: traffic lights, and the title in the middle. The
/// Terminal puts its folder in front of it ("📁 root — -bash — 80×24").
class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.window,
    required this.focused,
    required this.light,
    required this.lights,
    required this.handle,
    this.plain,
  });

  /// Only this colour and the lights: no title and no line under it.
  final Color? plain;
  final ManagedWindow window;
  final bool focused;
  final bool light;
  final Widget lights;
  final Widget Function(Widget child) handle;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: Sequoia.titleBarHeight,
      child: DecoratedBox(
        // macOS dark windows: a flat title bar a step lighter than the
        // content with a dark line under it, and no gradient.
        decoration: BoxDecoration(
          color: plain ??
              (light
                  ? (focused ? LightChrome.titleBar : LightChrome.titleBarInactive)
                  : (focused ? Sequoia.titleBar : Sequoia.titleBarInactive)),
          border: plain != null ? null : Border(
            bottom: BorderSide(
              color: light ? LightChrome.hairline : Colors.black.withValues(alpha: 0.75),
              width: 0.8,
            ),
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: handle(
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 82),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (window.app.isTerminal) ...[
                        Opacity(
                          opacity: focused ? 1 : 0.5,
                          child: Image.asset(
                            FolderKind.home.asset,
                            width: 18,
                            height: 18,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          plain != null ? '' : window.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: light
                                ? (focused ? LightChrome.title : LightChrome.titleInactive)
                                : (focused ? Sequoia.title : Sequoia.titleInactive),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(padding: const EdgeInsets.only(left: 8), child: lights),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrafficLights extends StatefulWidget {
  const _TrafficLights({
    required this.focused,
    this.light = false,
    this.touch = false,
    required this.onClose,
    required this.onMinimize,
    required this.onZoom,
  });

  final bool focused;
  final bool light;

  /// Under a finger: slightly larger lights with wide targets.
  final bool touch;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onZoom;

  @override
  State<_TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<_TrafficLights> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.focused || _hover;
    final idle = widget.light ? LightChrome.inactiveLight : MicroColors.inactiveLight;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Light(
            label: 'Close',
            touch: widget.touch,
            color: active ? Sequoia.closeLight : idle,
            glyph: _hover ? CupertinoIcons.xmark : null,
            onTap: widget.onClose,
          ),
          _Light(
            label: 'Minimize',
            touch: widget.touch,
            color: active ? Sequoia.miniLight : idle,
            glyph: _hover ? Icons.remove_rounded : null,
            onTap: widget.onMinimize,
          ),
          _Light(
            label: 'Zoom',
            touch: widget.touch,
            color: active ? Sequoia.zoomLight : idle,
            glyph: _hover ? Icons.unfold_more_rounded : null,
            onTap: widget.onZoom,
          ),
        ],
      ),
    );
  }
}

class _Light extends StatelessWidget {
  const _Light({
    required this.label,
    required this.color,
    required this.onTap,
    required this.touch,
    this.glyph,
  });

  final String label;
  final Color color;
  final IconData? glyph;
  final bool touch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final size = touch ? 14.0 : Sequoia.trafficLightSize;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        // The targets touch each other, so there is no dead gap between two
        // lights, and they are as tall as the title bar.
        child: SizedBox(
          width: touch ? 24 : Sequoia.trafficLightSize + Sequoia.trafficLightGap,
          height: Sequoia.titleBarHeight,
          child: Center(
            child: Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black.withValues(alpha: 0.18), width: 0.5),
              ),
              child: glyph == null
                  ? null
                  : Icon(glyph, size: 9, color: Colors.black.withValues(alpha: 0.6)),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResizeGripPainter extends CustomPainter {
  const _ResizeGripPainter({this.light = false});

  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = light
          ? Colors.black.withValues(alpha: 0.24)
          : Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(size.width - 13, size.height - 3)
      ..lineTo(size.width - 3, size.height - 13)
      ..moveTo(size.width - 8, size.height - 3)
      ..lineTo(size.width - 3, size.height - 8);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ResizeGripPainter oldDelegate) => oldDelegate.light != light;
}
