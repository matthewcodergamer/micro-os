import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../core/format.dart';
import '../core/theme.dart';
import 'calendar_sheet.dart';

/// iPhone-style status bar for the Mobile experience: the time on the left,
/// network and battery on the right. Tapping it, or pulling down from it,
/// opens Control Center, like pulling down from the top-right on an iPhone.
class MobileStatusBar extends StatefulWidget {
  const MobileStatusBar({
    super.key,
    required this.height,
    required this.topInset,
    required this.solid,
    this.light = false,
    required this.onControlCenter,
  });

  /// Total height, including the cutout inset.
  final double height;
  final double topInset;

  /// An app fills the screen: paint the app chrome colour behind the bar so
  /// it reads as one surface with the app's title bar.
  final bool solid;

  /// The app in front is light (e.g. the white Terminal): a light bar with
  /// dark glyphs, like iOS over a light app.
  final bool light;
  final VoidCallback onControlCenter;

  @override
  State<MobileStatusBar> createState() => _MobileStatusBarState();
}

class _MobileStatusBarState extends State<MobileStatusBar> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stats = AppScope.of(context).stats;
    final now = DateTime.now();
    final dark = widget.solid && widget.light;
    final ink = dark ? Colors.black : Colors.white;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onControlCenter,
      onVerticalDragUpdate: (details) {
        if (details.delta.dy > 4) widget.onControlCenter();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        height: widget.height,
        padding: EdgeInsets.only(top: widget.topInset, left: 28, right: 22),
        decoration: BoxDecoration(
          color: widget.solid
              ? (widget.light ? LightChrome.navBar : const Color(0xFF1C1C1E))
              : null,
          gradient: widget.solid
              ? null
              : const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0x00000000)],
                ),
        ),
        child: Row(
          children: [
            // Tapping the clock opens the clock and calendar; the rest of the
            // bar opens Control Center.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => showCalendarSheet(context),
              child: Padding(
                // Wider target without making the bar any taller.
                padding: const EdgeInsets.only(right: 14),
                child: Text(
                  lockTime(now),
                  style: TextStyle(
                    color: ink,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const Spacer(),
            ListenableBuilder(
              listenable: stats,
              builder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _NetworkGlyph(connection: stats.connection, ink: ink),
                  const SizedBox(width: 7),
                  IosBatteryGlyph(
                    level: stats.batteryLevel,
                    charging: stats.charging,
                    ink: ink,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NetworkGlyph extends StatelessWidget {
  const _NetworkGlyph({required this.connection, this.ink = Colors.white});

  final String connection;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final icon = switch (connection) {
      'wifi' => Icons.wifi_rounded,
      'mobile' => Icons.signal_cellular_alt_rounded,
      'ethernet' => Icons.settings_ethernet_rounded,
      'offline' => Icons.wifi_off_rounded,
      _ => Icons.wifi_rounded,
    };
    return Icon(
      icon,
      size: 17,
      color: connection == 'offline' ? ink.withValues(alpha: 0.54) : ink,
    );
  }
}

/// iOS 17-style battery: the level fills the body and the percentage sits
/// inside it.
class IosBatteryGlyph extends StatelessWidget {
  const IosBatteryGlyph({
    super.key,
    required this.level,
    required this.charging,
    this.ink = Colors.white,
  });

  final int level;
  final bool charging;

  /// Glyph colour: white over wallpaper and dark apps, black over light apps.
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 27,
      height: 13,
      child: CustomPaint(
        painter: _IosBatteryPainter(level.clamp(0, 100).toInt(), charging, ink),
      ),
    );
  }
}

class _IosBatteryPainter extends CustomPainter {
  const _IosBatteryPainter(this.level, this.charging, this.ink);

  final int level;
  final bool charging;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final body = Rect.fromLTWH(0, 0, size.width - 2.5, size.height);
    final radius = Radius.circular(size.height * 0.32);
    final bodyRRect = RRect.fromRectAndRadius(body, radius);
    canvas.drawRRect(bodyRRect, Paint()..color = ink.withValues(alpha: 0.35));
    final fillColor = charging
        ? const Color(0xFF32D74B)
        : level <= 20 && level > 0
            ? const Color(0xFFFF453A)
            : ink;
    if (level > 0) {
      canvas.save();
      canvas.clipRRect(bodyRRect);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, body.width * level / 100, body.height),
        Paint()..color = fillColor,
      );
      canvas.restore();
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width - 1.8, size.height * 0.32, 1.8, size.height * 0.36),
        const Radius.circular(1),
      ),
      Paint()..color = ink.withValues(alpha: 0.4),
    );
    if (level > 0) {
      final text = TextPainter(
        text: TextSpan(
          text: '$level',
          style: TextStyle(
            // Painters do not inherit DefaultTextStyle; name the UI font.
            fontFamily: 'Inter',
            // Over a full fill the number knocks out of it (black on a white
            // fill, white on a black one); over a low battery it uses the ink.
            color: charging
                ? Colors.black
                : level > 40
                    ? (ink.computeLuminance() > 0.5 ? Colors.black : Colors.white)
                    : ink,
            fontSize: size.height * 0.78,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(
        canvas,
        Offset(body.center.dx - text.width / 2, body.center.dy - text.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(_IosBatteryPainter oldDelegate) =>
      oldDelegate.level != level ||
      oldDelegate.charging != charging ||
      oldDelegate.ink != ink;
}
