import 'package:flutter/material.dart';

import '../core/desktop_cursor.dart';

/// Paints the Desktop-mode pointer above every window, menu and dialog.
///
/// It never takes part in hit testing and repaints only its own layer when
/// the pointer moves.
class DesktopCursorOverlay extends StatelessWidget {
  const DesktopCursorOverlay({
    super.key,
    required this.cursor,
    required this.child,
  });

  final DesktopCursor cursor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isFinite) {
          // Keep the pointer on screen across rotation and resizing.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            cursor.setBounds(size);
          });
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _CursorPainter(cursor),
                  size: Size.infinite,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.cursor) : super(repaint: cursor);

  final DesktopCursor cursor;

  // macOS-style arrow, tip at the origin, in logical pixels.
  static final Path _arrow = Path()
    ..moveTo(0, 0)
    ..lineTo(0, 17.5)
    ..lineTo(4.3, 13.4)
    ..lineTo(7.2, 19.9)
    ..lineTo(10.1, 18.6)
    ..lineTo(7.3, 12.3)
    ..lineTo(13.2, 12.3)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    if (!cursor.enabled) return;
    final position = cursor.position;
    canvas.save();
    canvas.translate(position.dx, position.dy);

    if (cursor.held) {
      // A soft ring tells the user the hold registered (lift = right-click,
      // move = drag).
      canvas.drawCircle(
        Offset.zero,
        17,
        Paint()
          ..color = const Color(0x330A84FF)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        Offset.zero,
        17,
        Paint()
          ..color = const Color(0xCC0A84FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    final scale = cursor.pressed ? 0.9 : 1.0;
    canvas.scale(scale);
    canvas.drawShadow(_arrow, Colors.black, 3, false);
    canvas.drawPath(
      _arrow,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(_arrow, Paint()..color = Colors.white);
    canvas.drawPath(
      _arrow,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CursorPainter oldDelegate) =>
      oldDelegate.cursor != cursor;
}
