import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/macos_design.dart';
import '../core/shell_mode.dart';

/// First-run choice between the two ways to use Misty OS.
///
/// Shown once after the first unlock; the same choice lives in Control
/// Center and System Settings afterwards.
class ExperienceChooser extends StatelessWidget {
  const ExperienceChooser({super.key, required this.onChoose});

  final ValueChanged<Experience> onChoose;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 640;
    final cards = [
      for (final experience in Experience.values)
        _ExperienceCard(
          experience: experience,
          onTap: () {
            HapticFeedback.mediumImpact();
            onChoose(experience);
          },
        ),
    ];
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 760 : 440),
              child: Container(
                padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xF52B2B31), Color(0xF5161619)],
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.5),
                      blurRadius: 50,
                      offset: const Offset(0, 22),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Welcome to Misty OS',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'How do you want to use your Linux workstation?',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    if (wide)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: cards[0]),
                            const SizedBox(width: 14),
                            Expanded(child: cards[1]),
                          ],
                        ),
                      )
                    else ...[
                      cards[0],
                      const SizedBox(height: 12),
                      cards[1],
                    ],
                    const SizedBox(height: 16),
                    const Text(
                      'You can switch at any time in Control Center or System Settings.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExperienceCard extends StatelessWidget {
  const _ExperienceCard({required this.experience, required this.onTap});

  final Experience experience;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExperiencePreview(experience: experience, height: 128),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    experience == Experience.desktop
                        ? Icons.mouse_rounded
                        : Icons.touch_app_rounded,
                    color: experience == Experience.desktop ? Sequoia.blue : Sequoia.green,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    experience.title,
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                experience.tagline,
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 6),
              Text(
                experience.description,
                style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: experience == Experience.desktop ? Sequoia.blue : Sequoia.green,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  ),
                  child: Text('Use ${experience.title}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small drawing of what each experience looks like.
class ExperiencePreview extends StatelessWidget {
  const ExperiencePreview({super.key, required this.experience, this.height = 120});

  final Experience experience;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(painter: _PreviewPainter(experience)),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  const _PreviewPainter(this.experience);

  final Experience experience;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8FB4E3), Color(0xFF5E7FC4), Color(0xFFD9B8C4)],
        ).createShader(rect),
    );
    // Menu bar.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height * 0.08),
      Paint()..color = const Color(0x99202024),
    );
    final w = size.width;
    final h = size.height;
    if (experience == Experience.desktop) {
      _window(canvas, Rect.fromLTWH(w * 0.06, h * 0.16, w * 0.52, h * 0.5), const Color(0xFF151518));
      _window(canvas, Rect.fromLTWH(w * 0.36, h * 0.28, w * 0.5, h * 0.46), const Color(0xFF26262B));
      // Dock.
      final dock = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(w / 2, h * 0.9), width: w * 0.5, height: h * 0.12),
        Radius.circular(h * 0.05),
      );
      canvas.drawRRect(dock, Paint()..color = const Color(0xB0202024));
      const colors = [Color(0xFF3D8BFF), Color(0xFF2C2C2E), Color(0xFF64D2FF), Color(0xFFBF5AF2), Color(0xFF8E8E93)];
      for (var i = 0; i < colors.length; i++) {
        final cx = dock.left + dock.width * (i + 0.5) / colors.length;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(cx, dock.center.dy), width: h * 0.075, height: h * 0.075),
            Radius.circular(h * 0.02),
          ),
          Paint()..color = colors[i],
        );
      }
      // Pointer.
      final tip = Offset(w * 0.66, h * 0.55);
      final s = h / 100;
      final arrow = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(tip.dx, tip.dy + 17 * s)
        ..lineTo(tip.dx + 4.3 * s, tip.dy + 13.4 * s)
        ..lineTo(tip.dx + 7.2 * s, tip.dy + 19.9 * s)
        ..lineTo(tip.dx + 10.1 * s, tip.dy + 18.6 * s)
        ..lineTo(tip.dx + 7.3 * s, tip.dy + 12.3 * s)
        ..lineTo(tip.dx + 13.2 * s, tip.dy + 12.3 * s)
        ..close();
      canvas.drawPath(arrow, Paint()..color = Colors.white);
      canvas.drawPath(
        arrow,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    } else {
      // A phone: one full-screen app with a big header and thumb-size keys.
      final phone = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(w / 2, h * 0.56), width: h * 0.52, height: h * 0.84),
        Radius.circular(h * 0.07),
      );
      canvas.drawRRect(phone, Paint()..color = const Color(0xFF0E0E10));
      final screen = phone.deflate(h * 0.025);
      canvas.drawRRect(screen, Paint()..color = const Color(0xFF1E1E21));
      canvas.drawRect(
        Rect.fromLTWH(screen.left, screen.top + h * 0.04, screen.width, h * 0.08),
        Paint()..color = const Color(0xFF2E2E33),
      );
      final line = Paint()..color = const Color(0xFF30D158);
      for (var i = 0; i < 4; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(screen.left + h * 0.04, screen.top + h * (0.18 + i * 0.07), screen.width * (0.7 - i * 0.12), h * 0.025),
            Radius.circular(h * 0.01),
          ),
          i == 0 ? line : (Paint()..color = const Color(0xFF6E6E75)),
        );
      }
      final keys = Paint()..color = const Color(0xFF3A3A3F);
      for (var r = 0; r < 2; r++) {
        for (var c = 0; c < 4; c++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                screen.left + h * 0.025 + c * screen.width / 4.1,
                screen.bottom - h * (0.2 - r * 0.08),
                screen.width / 4.6,
                h * 0.06,
              ),
              Radius.circular(h * 0.012),
            ),
            keys,
          );
        }
      }
      // A fingertip.
      canvas.drawCircle(
        Offset(phone.right + h * 0.02, phone.center.dy + h * 0.1),
        h * 0.07,
        Paint()..color = Colors.white.withValues(alpha: 0.55),
      );
    }
  }

  void _window(Canvas canvas, Rect rect, Color body) {
    final r = Radius.circular(rect.height * 0.06);
    canvas.drawShadow(Path()..addRRect(RRect.fromRectAndRadius(rect, r)), Colors.black, 4, false);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, r), Paint()..color = body);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(rect.left, rect.top, rect.width, rect.height * 0.16),
        topLeft: r,
        topRight: r,
      ),
      Paint()..color = const Color(0xFF34343A),
    );
    const lights = [Color(0xFFFF5F57), Color(0xFFFEBC2E), Color(0xFF28C840)];
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(rect.left + rect.height * (0.09 + i * 0.09), rect.top + rect.height * 0.08),
        rect.height * 0.03,
        Paint()..color = lights[i],
      );
    }
    final text = Paint()..color = const Color(0xFF5F5F66);
    for (var i = 0; i < 4; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left + rect.width * 0.06, rect.top + rect.height * (0.28 + i * 0.15), rect.width * (0.8 - i * 0.14), rect.height * 0.05),
          Radius.circular(rect.height * 0.02),
        ),
        i == 0 ? (Paint()..color = const Color(0xFF30D158)) : text,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewPainter oldDelegate) => oldDelegate.experience != experience;
}
