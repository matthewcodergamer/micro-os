import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/wallpapers.dart';

/// Full-bleed desktop wallpaper.
///
/// Drawn with [BoxFit.cover] around the wallpaper's focal point, and decoded
/// at the size the screen actually needs (never above the asset's own size)
/// to keep memory sane on 4 GB phones.
class Wallpaper extends StatelessWidget {
  const Wallpaper({super.key, required this.wallpaper});

  final MistyWallpaper wallpaper;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final dpr = media.devicePixelRatio;
    final screenW = media.size.width * dpr;
    final screenH = media.size.height * dpr;
    // BoxFit.cover scales by the larger of the two ratios; decode the source
    // width that ratio needs. Only cacheWidth is given so the decoder keeps
    // the image's own aspect ratio.
    final decodeWidth = math
        .max(screenW, screenH * wallpaper.aspect)
        .ceil()
        .clamp(1, 2880)
        .toInt();
    return Image.asset(
      wallpaper.asset,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      alignment: wallpaper.focus,
      cacheWidth: decodeWidth,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      // Keep a deterministic local fallback if an asset fails to decode.
      errorBuilder: (context, error, stackTrace) => const CustomPaint(
        painter: _MistySkyPainter(),
        size: Size.infinite,
      ),
    );
  }
}

/// A calm Misty sky, used only when the wallpaper asset cannot be decoded.
class _MistySkyPainter extends CustomPainter {
  const _MistySkyPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final sky = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFFB6CFEE),
          Color(0xFF8FB4E3),
          Color(0xFF7BA3D6),
          Color(0xFF9FB4D9),
          Color(0xFFE3C4C6),
        ],
        stops: [0.0, 0.28, 0.58, 0.82, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, sky);

    final haze = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.55, 0.92),
        radius: 0.9,
        colors: [
          const Color(0xFFFFD9D9).withValues(alpha: 0.55),
          const Color(0xFFFFD9D9).withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, haze);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Small preview tile used by the wallpaper picker.
class WallpaperThumbnail extends StatelessWidget {
  const WallpaperThumbnail({
    super.key,
    required this.wallpaper,
    required this.selected,
    required this.onTap,
  });

  final MistyWallpaper wallpaper;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? Colors.white : Colors.white24,
                  width: selected ? 2.5 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  wallpaper.asset,
                  fit: BoxFit.cover,
                  cacheWidth: 320,
                  filterQuality: FilterQuality.low,
                  errorBuilder: (context, error, stackTrace) => const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF8FB4E3), Color(0xFFE3C4C6)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            wallpaper.name,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}
