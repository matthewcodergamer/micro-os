import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/wallpapers.dart';

/// Frosted glass for the Misty shell.
///
/// A live [BackdropFilter] is off limits here: blurring a region that
/// contains the native X11 TextureView can blank it on some Android GPUs, and
/// it costs a full-screen blur per frame on 4 GB phones. Instead every
/// wallpaper ships with a tiny, pre-blurred and saturated copy
/// (`assets/wallpapers/blur/`). Glass surfaces paint the part of that copy
/// that lies underneath them, aligned with the real wallpaper, then a tint
/// and a hairline rim on top. Over the desktop this is indistinguishable from
/// macOS/iOS vibrancy, and it is just one scaled image draw.
class WallpaperGlass extends InheritedWidget {
  const WallpaperGlass({
    super.key,
    required this.wallpaper,
    required this.image,
    required super.child,
  });

  final MistyWallpaper wallpaper;

  /// The decoded blurred wallpaper, or null while it is loading.
  final ui.Image? image;

  static WallpaperGlass? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperGlass>();

  @override
  bool updateShouldNotify(WallpaperGlass oldWidget) =>
      !identical(oldWidget.image, image) || oldWidget.wallpaper.id != wallpaper.id;
}

/// Loads the blurred copy of [wallpaper] and provides it to glass surfaces.
class WallpaperGlassScope extends StatefulWidget {
  const WallpaperGlassScope({
    super.key,
    required this.wallpaper,
    required this.child,
  });

  final MistyWallpaper wallpaper;
  final Widget child;

  @override
  State<WallpaperGlassScope> createState() => _WallpaperGlassScopeState();
}

class _WallpaperGlassScopeState extends State<WallpaperGlassScope> {
  ImageStream? _stream;
  ImageInfo? _info;
  late final ImageStreamListener _listener = ImageStreamListener(_onImage);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(WallpaperGlassScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaper.id != widget.wallpaper.id) _resolve();
  }

  void _resolve() {
    final stream = AssetImage(widget.wallpaper.blurAsset)
        .resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool synchronousCall) {
    void apply() {
      _info?.dispose();
      _info = info;
    }

    if (synchronousCall || !mounted) {
      apply();
    } else {
      setState(apply);
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WallpaperGlass(
      wallpaper: widget.wallpaper,
      image: _info?.image,
      child: widget.child,
    );
  }
}

/// Paints the blurred wallpaper exactly where the real wallpaper is, so the
/// box looks like frosted glass over the desktop.
class GlassBackdrop extends LeafRenderObjectWidget {
  const GlassBackdrop({
    super.key,
    required this.image,
    required this.screen,
    required this.alignment,
  });

  final ui.Image image;
  final Size screen;
  final Alignment alignment;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderGlassBackdrop(image, screen, alignment);

  @override
  void updateRenderObject(BuildContext context, RenderGlassBackdrop renderObject) {
    renderObject
      ..image = image
      ..screen = screen
      ..alignment = alignment;
  }
}

class RenderGlassBackdrop extends RenderBox {
  RenderGlassBackdrop(this._image, this._screen, this._alignment);

  ui.Image _image;
  set image(ui.Image value) {
    if (identical(value, _image)) return;
    _image = value;
    markNeedsPaint();
  }

  Size _screen;
  set screen(Size value) {
    if (value == _screen) return;
    _screen = value;
    markNeedsPaint();
  }

  Alignment _alignment;
  set alignment(Alignment value) {
    if (value == _alignment) return;
    _alignment = value;
    markNeedsPaint();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty || _screen.isEmpty) return;
    // Where this box sits on screen; the wallpaper fills the screen with
    // BoxFit.cover, so shifting the screen rect by -origin lines them up.
    final origin = localToGlobal(Offset.zero);
    final canvas = context.canvas;
    canvas.save();
    canvas.clipRect(offset & size);
    paintImage(
      canvas: canvas,
      rect: Rect.fromLTWH(
        offset.dx - origin.dx,
        offset.dy - origin.dy,
        _screen.width,
        _screen.height,
      ),
      image: _image,
      fit: BoxFit.cover,
      alignment: _alignment,
      filterQuality: FilterQuality.medium,
    );
    canvas.restore();
  }
}

/// Tints shared by the shell.
class GlassTint {
  const GlassTint._();

  /// Menu bar: barely tinted so the wallpaper colour shows through.
  static const menuBar = Color(0x38000000);

  /// Dock, widgets, Control Center modules (dark appearance).
  static const dark = Color(0x47000000);

  /// Darker panels that hold a lot of text (Spotlight results, menus).
  static const heavy = Color(0x8C101014);

  /// Light frosted plates (iOS-style widgets on bright wallpapers).
  static const light = Color(0x2EFFFFFF);
}

/// A frosted-glass surface. Sizes itself like a [Container]: to [child]
/// under loose constraints, or to the parent's size under tight ones.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    this.child,
    this.borderRadius = BorderRadius.zero,
    this.tint = GlassTint.dark,
    this.padding,
    this.rim = true,
    this.sheen = true,
    this.shadow = false,
    this.fallback = const Color(0xCC2A2A30),
  });

  final Widget? child;
  final BorderRadius borderRadius;
  final Color tint;
  final EdgeInsetsGeometry? padding;

  /// Hairline highlight around the edge, brighter at the top.
  final bool rim;

  /// Soft top-down highlight, the "liquid glass" sheen.
  final bool sheen;

  /// Floating panels cast a wide, soft shadow.
  final bool shadow;

  /// Painted while the blurred wallpaper is still loading.
  final Color fallback;

  @override
  Widget build(BuildContext context) {
    final glass = WallpaperGlass.maybeOf(context);
    final image = glass?.image;
    final screen = MediaQuery.sizeOf(context);
    Widget surface = Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: image == null
              ? ColoredBox(color: fallback)
              : GlassBackdrop(
                  image: image,
                  screen: screen,
                  alignment: glass!.wallpaper.focus,
                ),
        ),
        // Tint and sheen are separate layers: a BoxDecoration ignores its
        // colour once it has a gradient, which would drop the tint.
        Positioned.fill(child: ColoredBox(color: tint)),
        if (sheen)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.10),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  stops: const [0.0, 0.6],
                ),
              ),
            ),
          ),
        if (child != null)
          Padding(padding: padding ?? EdgeInsets.zero, child: child)
        else
          const SizedBox.shrink(),
        if (rim)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: GlassRimPainter(borderRadius)),
            ),
          ),
      ],
    );
    surface = ClipRRect(borderRadius: borderRadius, child: surface);
    if (shadow) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: const [
            BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 14)),
            BoxShadow(color: Color(0x1F000000), blurRadius: 3, offset: Offset(0, 1)),
          ],
        ),
        child: surface,
      );
    }
    return surface;
  }
}

/// A hairline rim that is brighter along the top edge, like light caught on
/// the edge of a glass pane.
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter(this.radius, {this.strength = 1.0});

  final BorderRadius radius;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 0.8;
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.42 * strength),
          Colors.white.withValues(alpha: 0.08 * strength),
          Colors.white.withValues(alpha: 0.16 * strength),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect);
    canvas.drawRRect(radius.toRRect(rect.deflate(width / 2)), paint);
  }

  @override
  bool shouldRepaint(GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.strength != strength;
}

/// Full-screen frosted wallpaper (Launchpad, lock screen, Control Center
/// scrim): the blurred copy covering the whole screen plus a tint.
class FrostedWallpaper extends StatelessWidget {
  const FrostedWallpaper({super.key, this.tint = const Color(0x59000000), this.child});

  final Color tint;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Glass(
      tint: tint,
      rim: false,
      sheen: false,
      fallback: const Color(0xF0141418),
      child: child ?? const SizedBox.expand(),
    );
  }
}
