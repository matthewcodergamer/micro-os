import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/macos_design.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../state/desktop_state.dart';
import 'mac_icons.dart';

/// Window chrome: unified title bar with traffic lights, rounded corners,
/// soft shadow, edge snapping and resize handles (hidden when maximized).
///
/// In the mobile presentation the window is edge-to-edge and the traffic
/// lights become a thumb-sized mobile header, keeping the macOS palette while
/// giving the content the rest of the screen.
class WindowFrame extends StatelessWidget {
  const WindowFrame({
    super.key,
    required this.window,
    required this.desktop,
    required this.screen,
    required this.child,
    this.mobile = false,
    this.light = false,
    this.unified = false,
    this.sidebarWidth = Sequoia.sidebarWidth,
  });

  final ManagedWindow window;
  final DesktopState desktop;
  final Size screen;
  final Widget child;
  final bool mobile;

  /// The content is light (the Terminal's white Basic profile): use the
  /// macOS/iOS light-appearance chrome so title bar and content match.
  final bool light;

  /// Finder draws one row: traffic lights over the sidebar, the app's own
  /// toolbar in the content column. The child then fills the whole window and
  /// [sidebarWidth] tells the transparent drag strip how wide it is.
  final bool unified;
  final double sidebarWidth;

  @override
  Widget build(BuildContext context) {
    final focused = desktop.focused?.id == window.id;
    final maxed = window.maximized || mobile;
    final radius = maxed
        ? BorderRadius.zero
        : BorderRadius.circular(Sequoia.windowRadius);
    // Dragging and resizing follow the pointer exactly; layout changes
    // (open, zoom, snap, rotation) glide.
    final interacting = desktop.interactingId == window.id;

    return AnimatedPositioned(
      duration: interacting ? Duration.zero : const Duration(milliseconds: 230),
      curve: Curves.easeOutCubic,
      left: window.rect.left,
      top: window.rect.top,
      width: window.rect.width,
      height: window.rect.height,
      child: Offstage(
        // A minimized window keeps its state (shell, OpenCode, X11 surface)
        // but is neither painted nor hit-tested until it is restored.
        offstage: window.minimized,
        // No Opacity/Transform animation here: both break Android platform
        // views (the native X11 TextureView) and turn the window into a
        // blank surface. Entry motion is handled by AnimatedPositioned.
        child: Listener(
          onPointerDown: (_) => desktop.focus(window.id),
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                // Sequoia casts one wide, soft shadow per window and lifts
                // the focused window instead of recolouring its chrome.
                boxShadow: maxed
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
                      if (unified && !mobile)
                        Positioned.fill(
                          child: RepaintBoundary(child: child),
                        )
                      else
                        Column(
                          children: [
                            if (mobile)
                              _MobileTitleBar(
                                window: window,
                                desktop: desktop,
                                focused: focused,
                                light: light,
                              )
                            else
                              _TitleBar(
                                window: window,
                                desktop: desktop,
                                screen: screen,
                                focused: focused,
                                light: light,
                              ),
                            Expanded(child: RepaintBoundary(child: child)),
                          ],
                        ),
                      if (unified && !mobile)
                        Positioned(
                          left: 0,
                          top: 0,
                          width: sidebarWidth,
                          height: Sequoia.finderToolbarHeight,
                          child: _TitleBar(
                            window: window,
                            desktop: desktop,
                            screen: screen,
                            focused: focused,
                            light: light,
                            unified: true,
                          ),
                        ),
                      // The hairline rim macOS draws around every window:
                      // light on dark windows, dark on light ones.
                      if (!maxed)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: radius,
                                border: Border.all(
                                  color: light
                                      ? Colors.black.withValues(alpha: 0.18)
                                      : Colors.white.withValues(alpha: 0.13),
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

    final rect = window.rect;
    return [
      Positioned(
        left: 0,
        top: unified ? Sequoia.finderToolbarHeight : Sequoia.titleBarHeight,
        bottom: 24,
        width: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeLeftRight,
          onDelta: (d) => resize(left: rect.left + d.dx),
        ),
      ),
      Positioned(
        right: 0,
        top: unified ? Sequoia.finderToolbarHeight : Sequoia.titleBarHeight,
        bottom: 24,
        width: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeLeftRight,
          onDelta: (d) => resize(right: rect.right + d.dx),
        ),
      ),
      Positioned(
        left: 24,
        right: 24,
        bottom: 0,
        height: 6,
        child: edge(
          cursor: SystemMouseCursors.resizeUpDown,
          onDelta: (d) => resize(bottom: rect.bottom + d.dy),
        ),
      ),
      Positioned(
        left: 0,
        bottom: 0,
        width: 24,
        height: 24,
        child: edge(
          cursor: SystemMouseCursors.resizeDownLeft,
          onDelta: (d) => resize(left: rect.left + d.dx, bottom: rect.bottom + d.dy),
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
          onDelta: (d) => resize(right: rect.right + d.dx, bottom: rect.bottom + d.dy),
          child: CustomPaint(painter: _ResizeGripPainter(light: light)),
        ),
      ),
    ];
  }
}

/// Touch-first header for the full-screen presentation.
///
/// It keeps the graphite chrome and the app's artwork, but uses 44 px targets
/// instead of 12 px traffic lights. Swiping down on the header goes back to
/// the home screen (minimize), matching the gesture people use on phones.
class _MobileTitleBar extends StatelessWidget {
  const _MobileTitleBar({
    required this.window,
    required this.desktop,
    required this.focused,
    this.light = false,
  });

  final ManagedWindow window;
  final DesktopState desktop;
  final bool focused;
  final bool light;

  void _close() {
    HapticFeedback.lightImpact();
    desktop.close(window.id);
  }

  void _home() {
    HapticFeedback.lightImpact();
    desktop.goHome();
  }

  @override
  Widget build(BuildContext context) {
    // An iOS navigation bar: "‹ Home" on the left, the title centred, a round
    // close button on the right. Swiping the bar down also goes home.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 280) _home();
      },
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: light ? LightChrome.navBar : const Color(0xFF1C1C1E),
          border: Border(
            bottom: BorderSide(
              color: light
                  ? LightChrome.navSeparator
                  : Colors.white.withValues(alpha: 0.09),
              width: 0.6,
            ),
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 92),
              child: Text(
                window.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: light
                      ? (focused ? Colors.black : LightChrome.secondaryLabel)
                      : (focused ? Colors.white : MicroColors.subtle),
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: 'Home',
                child: InkWell(
                  onTap: _home,
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    height: 46,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6, right: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chevron_left_rounded,
                            size: 30,
                            color: light ? LightChrome.tint : Sequoia.blue,
                          ),
                          Text(
                            'Home',
                            style: TextStyle(
                              color: light ? LightChrome.tint : Sequoia.blue,
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Tooltip(
                  message: 'Close',
                  child: InkResponse(
                    onTap: _close,
                    radius: 20,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: light
                            ? Colors.black.withValues(alpha: 0.06)
                            : Colors.white.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: light ? const Color(0xFF6E6E73) : const Color(0xFFD1D1D6),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TitleBar extends StatefulWidget {
  const _TitleBar({
    required this.window,
    required this.desktop,
    required this.screen,
    required this.focused,
    this.light = false,
    this.unified = false,
  });

  final ManagedWindow window;
  final DesktopState desktop;
  final Size screen;
  final bool focused;
  final bool light;

  /// Transparent strip over the sidebar: only the traffic lights and the drag
  /// gesture, so Finder's sidebar background runs to the window's top edge.
  final bool unified;

  @override
  State<_TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<_TitleBar> {
  static const double _edge = 6;

  SnapZone? _zoneFor(Offset global) {
    final screen = widget.screen;
    if (global.dy <= widget.desktop.topReserve + 2) return SnapZone.maximize;
    if (global.dx <= _edge) return SnapZone.left;
    if (global.dx >= screen.width - _edge) return SnapZone.right;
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
    final window = widget.window;
    final desktop = widget.desktop;
    final focused = widget.focused;
    final light = widget.light;
    final titleStyle = TextStyle(
      color: light
          ? (focused ? LightChrome.title : LightChrome.titleInactive)
          : (focused ? const Color(0xFFE5E5EA) : const Color(0x80FFFFFF)),
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    final lights = _TrafficLights(
      focused: focused,
      light: light,
      onClose: () => desktop.close(window.id),
      onMinimize: () => desktop.minimize(window.id),
      onZoom: () => desktop.toggleMaximize(window.id, widget.screen),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: GestureDetector(
        onDoubleTap: () => desktop.toggleMaximize(window.id, widget.screen),
        onPanStart: _onPanStart,
        onPanUpdate: _onPanUpdate,
        onPanEnd: (_) => _onPanEnd(),
        onPanCancel: _onPanEnd,
        child: widget.unified
            ? Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 17, top: 16),
                  child: lights,
                ),
              )
            : Container(
          height: Sequoia.titleBarHeight,
          // macOS dark windows: a flat title bar one step lighter than the
          // content, a hairline under it, and no gradient.
          decoration: BoxDecoration(
            color: light
                ? (focused ? LightChrome.titleBar : LightChrome.titleBarInactive)
                : (focused ? const Color(0xFF2C2C2E) : const Color(0xFF242426)),
            border: Border(
              bottom: BorderSide(
                color: light
                    ? LightChrome.hairline
                    : Colors.black.withValues(alpha: focused ? 0.5 : 0.35),
                width: 0.6,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13),
          child: Row(
            children: [
              lights,
              const SizedBox(width: 10),
              Expanded(
                // Terminal.app puts the working folder's proxy icon in
                // front of the title ("📁 root — -bash — 80×24").
                child: light
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Opacity(
                            opacity: focused ? 1 : 0.5,
                            child: Image.asset(
                              FolderKind.home.asset,
                              width: 16,
                              height: 16,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              window.title,
                              style: titleStyle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      )
                    : Text(
                        window.title,
                        textAlign: TextAlign.center,
                        style: titleStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              // Balances the traffic lights so the title stays centred.
              const SizedBox(width: 62),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrafficLights extends StatefulWidget {
  const _TrafficLights({
    required this.focused,
    this.light = false,
    required this.onClose,
    required this.onMinimize,
    required this.onZoom,
  });

  final bool focused;
  final bool light;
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
            color: active ? Sequoia.closeLight : idle,
            glyph: _hover ? Icons.close_rounded : null,
            onTap: widget.onClose,
          ),
          const SizedBox(width: Sequoia.trafficLightGap),
          _Light(
            color: active ? Sequoia.miniLight : idle,
            glyph: _hover ? Icons.remove_rounded : null,
            onTap: widget.onMinimize,
          ),
          const SizedBox(width: Sequoia.trafficLightGap),
          _Light(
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
  const _Light({required this.color, required this.onTap, this.glyph});

  final Color color;
  final IconData? glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      // A finger-sized hit area around the 12 px light.
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Container(
          width: Sequoia.trafficLightSize,
          height: Sequoia.trafficLightSize,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.black.withValues(alpha: 0.18),
              width: 0.5,
            ),
          ),
          child: glyph == null
              ? null
              : Icon(glyph, size: 9, color: Colors.black.withValues(alpha: 0.6)),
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
