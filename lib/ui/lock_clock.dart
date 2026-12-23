import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'glass.dart';

/// The tall lock-screen clock, cut out of frosted glass.
///
/// The digits are drawn here rather than taken from a font: only their
/// straight parts stretch, so they keep even strokes and round corners at any
/// height, which a scaled font would not.
class LockClock extends StatelessWidget {
  const LockClock({super.key, required this.text, required this.height, required this.maxWidth});

  final String text;

  /// How tall the digits are; less when they would be wider than [maxWidth].
  final double height;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final glyphs = LockGlyphs.of(text, height, maxWidth);
    final glass = WallpaperGlass.maybeOf(context);
    final image = glass?.image;
    return Semantics(
      label: text,
      child: ExcludeSemantics(
        child: SizedBox(
          width: glyphs.size.width,
          height: glyphs.size.height,
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                CustomPaint(painter: _ClockShadow(glyphs)),
                ClipPath(
                  clipper: _ClockClipper(glyphs),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (image != null)
                        GlassBackdrop(
                          image: image,
                          screen: MediaQuery.sizeOf(context),
                          alignment: glass!.wallpaper.focus,
                        ),
                      CustomPaint(painter: _ClockGlass(glyphs)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The outlines of a time such as "11:35".
class LockGlyphs {
  LockGlyphs._(this.text, this.path, this.size, this.stroke);

  final String text;
  final Path path;
  final Size size;
  final double stroke;

  static LockGlyphs? _last;
  static double _lastHeight = 0;
  static double _lastWidth = 0;

  /// Outlines of [text], [height] tall and at most [maxWidth] wide.
  factory LockGlyphs.of(String text, double height, double maxWidth) {
    final last = _last;
    if (last != null && last.text == text && _lastHeight == height && _lastWidth == maxWidth) return last;
    // The width a digit has at this height; the strokes follow it.
    var w = height * 0.32;
    double total(double w) {
      var x = 0.0;
      for (final c in text.split('')) {
        x += _advance(c, w) + w * _gap;
      }
      return x - w * _gap;
    }

    w = math.min(w, w * maxWidth / total(w));
    // Below this the round parts of a digit no longer fit above one another.
    final h = math.min(height, w * 4.2);
    final path = Path()..fillType = PathFillType.evenOdd;
    var x = 0.0;
    for (final c in text.split('')) {
      final glyph = _glyph(c, w, h, w * _weight);
      if (glyph != null) path.addPath(glyph, Offset(x, 0));
      x += _advance(c, w) + w * _gap;
    }
    _lastHeight = height;
    _lastWidth = maxWidth;
    return _last = LockGlyphs._(text, path, Size(x - w * _gap, h), w * _weight);
  }

  static const _weight = 0.27;
  static const _gap = 0.17;

  static double _advance(String c, double w) => switch (c) {
    '1' => w * 0.66,
    ':' => w * _weight * 1.24,
    ' ' => w * 0.3,
    _ => w,
  };

  static Path _union(List<Path> parts) => parts.reduce((a, b) => Path.combine(PathOperation.union, a, b));

  static Path _box(double left, double top, double right, double bottom) =>
      Path()..addRect(Rect.fromLTRB(left, top, right, bottom));

  /// A closed loop with fully round ends.
  static Path _ring(double left, double top, double right, double bottom, double s) {
    final radius = (right - left) / 2;
    return Path.combine(
      PathOperation.difference,
      Path()..addRRect(RRect.fromLTRBR(left, top, right, bottom, Radius.circular(radius))),
      Path()
        ..addRRect(
          RRect.fromLTRBR(left + s, top + s, right - s, bottom - s, Radius.circular(math.max(radius - s, 0))),
        ),
    );
  }

  /// A band of width [s] along [line].
  static Path _ribbon(List<Offset> line, double s) {
    final left = <Offset>[], right = <Offset>[];
    for (var i = 0; i < line.length; i++) {
      final d = line[math.min(i + 1, line.length - 1)] - line[math.max(i - 1, 0)];
      final normal = Offset(-d.dy, d.dx) / math.max(d.distance, 1e-6) * (s / 2);
      left.add(line[i] + normal);
      right.add(line[i] - normal);
    }
    return Path()..addPolygon([...left, ...right.reversed], true);
  }

  static List<Offset> _arc(Offset center, double r, double from, double to) => [
    for (var i = 0; i <= 28; i++)
      center + Offset.fromDirection((from + (to - from) * i / 28) * math.pi / 180, r),
  ];

  static List<Offset> _curve(Offset a, Offset b, Offset c, Offset d) => [
    for (var i = 0; i <= 40; i++)
      () {
        final t = i / 40, u = 1 - t;
        return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t);
      }(),
  ];

  static Path? _glyph(String c, double w, double h, double s) {
    final r = (w - s) / 2, left = s / 2, right = w - s / 2, middle = w / 2;
    Offset p(double x, double y) => Offset(x, y);
    switch (c) {
      case '0':
        return _ring(0, 0, w, h, s);
      case '1':
        final ww = w * 0.66, k = (ww - s) * 0.86;
        return Path()..addPolygon([
          p(ww - s * 1.02, 0),
          p(ww, 0),
          p(ww, h),
          p(ww - s, h),
          p(ww - s, s * 1.42),
          p(0, s * 1.42 + k),
          p(0, k),
        ], true);
      case '2':
        return _union([
          _ribbon([
            p(left, h * 0.27),
            p(left, left + r),
            ..._arc(p(middle, left + r), r, 180, 360),
            ..._curve(p(right, left + r), p(right, h * 0.47), p(left, h * 0.50), p(left, h * 0.80)),
            p(left, h),
          ], s),
          _box(0, h - s, w, h),
        ]);
      case '3':
        final m = h * 0.485, q = r * 0.92;
        return _union([
          _ribbon([
            p(left, h * 0.285),
            p(left, left + r),
            ..._arc(p(middle, left + r), r, 180, 360),
            p(right, m - q),
            ..._arc(p(right - q, m - q), q, 0, 90),
          ], s),
          _ribbon([
            ..._arc(p(right - q, m + q), q, -90, 0),
            p(right, h - left - r),
            ..._arc(p(middle, h - left - r), r, 0, 180),
            p(left, h * 0.715),
          ], s),
          _box(w * 0.30, m - s / 2, right - q + 1, m + s / 2),
        ]);
      case '4':
        final y = h * 0.66, k = w * 0.40;
        return _union([
          Path()..addPolygon([p(k, 0), p(k + s * 1.07, 0), p(s * 1.07, y + 1), p(0, y + 1)], true),
          _box(0, y, w, y + s),
          _box(w - s * 1.45, h * 0.40, w - s * 0.45, h),
        ]);
      case '5':
        final y = h * 0.37 + left + r;
        return _union([
          _box(0, 0, w * 0.97, s),
          _box(0, 0, s, h * 0.565),
          _ribbon([
            ..._arc(p(middle, y), r, 196, 360),
            p(right, h - left - r),
            ..._arc(p(middle, h - left - r), r, 0, 180),
            p(left, h * 0.715),
          ], s),
        ]);
      case '6':
        return _union([
          _ring(0, h * 0.40, w, h, s),
          _ribbon([
            p(right, h * 0.24),
            p(right, left + r),
            ..._arc(p(middle, left + r), r, 360, 180),
            p(left, h - left - r),
          ], s),
        ]);
      case '7':
        return _union([
          _box(0, 0, w, s),
          _ribbon([
            p(right, 0),
            p(right, s * 1.1),
            ..._curve(p(right, s * 1.1), p(right, h * 0.40), p(w * 0.38, h * 0.46), p(w * 0.38, h * 0.92)),
            p(w * 0.38, h),
          ], s),
        ]);
      case '8':
        return _union([
          _ring(w * 0.025, 0, w * 0.975, h * 0.485 + s / 2, s),
          _ring(0, h * 0.485 - s / 2, w, h, s),
        ]);
      case '9':
        // A 6 turned upside down.
        return _glyph('6', w, h, s)!.transform(
          (Matrix4.translationValues(w, h, 0)..rotateZ(math.pi)).storage,
        );
      case ':':
        final k = s * 0.62;
        return Path()
          ..addOval(Rect.fromCircle(center: p(k, h * 0.29), radius: k))
          ..addOval(Rect.fromCircle(center: p(k, h * 0.71), radius: k));
    }
    return null;
  }
}

class _ClockClipper extends CustomClipper<Path> {
  const _ClockClipper(this.glyphs);

  final LockGlyphs glyphs;

  @override
  Path getClip(Size size) => glyphs.path;

  @override
  bool shouldReclip(_ClockClipper old) => !identical(old.glyphs, glyphs);
}

/// A soft shadow, so the clock also reads on a white sky.
class _ClockShadow extends CustomPainter {
  const _ClockShadow(this.glyphs);

  final LockGlyphs glyphs;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    glyphs.path,
    Paint()
      ..color = const Color(0x45000000)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, glyphs.stroke * 0.36),
  );

  @override
  bool shouldRepaint(_ClockShadow old) => !identical(old.glyphs, glyphs);
}

/// The glass itself: milky at the top and bottom, clearer in between, and
/// with light caught along its edges. Painted inside the outlines.
class _ClockGlass extends CustomPainter {
  const _ClockGlass(this.glyphs);

  final LockGlyphs glyphs;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawRect(
      box,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-1, -1),
          end: Alignment(-0.5, 1),
          colors: [Color(0xE0FFFFFF), Color(0x8CFFFFFF), Color(0x80FFFFFF), Color(0xC7FFFFFF)],
          stops: [0, 0.42, 0.68, 1],
        ).createShader(box),
    );
    final edge = glyphs.stroke * 0.10;
    canvas
      ..drawPath(
        glyphs.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = edge * 2.4
          ..color = const Color(0x52FFFFFF)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, edge * 0.8),
      )
      ..drawPath(
        glyphs.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xF2FFFFFF), Color(0x80FFFFFF), Color(0xCCFFFFFF)],
          ).createShader(box),
      );
  }

  @override
  bool shouldRepaint(_ClockGlass old) => !identical(old.glyphs, glyphs);
}
