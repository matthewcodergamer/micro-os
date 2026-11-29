import 'package:flutter/material.dart';

import '../core/linux_apps.dart';
import '../models/window_state.dart';

/// Outline used for icon shadows. A rounded rectangle is indistinguishable
/// from the artwork's squircle once the shadow is blurred.
ShapeBorder iconShape(double size) => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size * 0.225),
    );

/// The single source of truth for application artwork.
///
/// Misty's own apps use simple, flat squircle icons rendered by
/// `tool/design/` (one white symbol on a soft two-tone colour, like macOS).
/// Apps that already have an icon keep it: the Browser is Chromium, so it
/// shows the real Chrome/Chromium logo, exactly like the Linux apps in
/// Launchpad. Dock, Launchpad, Spotlight, the home screen and window title
/// bars all render [MacAppIcon], which reads this registry.
class AppIconRegistry {
  const AppIconRegistry._();

  static String assetFor(AppId app) => switch (app) {
        AppId.terminal => 'assets/icons/apps/terminal.png',
        AppId.desktop => 'assets/icons/apps/desktop.png',
        AppId.browser => 'assets/icons/linux/chrome.png',
        AppId.files => 'assets/icons/apps/files.png',
        AppId.aiHub => 'assets/icons/apps/aihub.png',
        AppId.settings => 'assets/icons/apps/settings.png',
        AppId.calculator => 'assets/icons/apps/calculator.png',
        AppId.notes => 'assets/icons/apps/notes.png',
      };

  static const String launchpad = 'assets/icons/apps/launchpad.png';

  /// Light squircle behind third-party logos.
  static const String plate = 'assets/icons/apps/plate.png';

  /// Whether the artwork is a Misty squircle or a third-party logo that is
  /// placed on the light [plate].
  static bool isSquircle(AppId app) => app != AppId.browser;

  /// Every asset the shell can show, for precaching.
  static List<String> get all => [
        for (final app in AppId.values) assetFor(app),
        launchpad,
        plate,
        for (final kind in FolderKind.values) kind.asset,
      ];
}

/// A full-bleed squircle icon from [asset] with an optional soft shadow.
class _SquircleArt extends StatelessWidget {
  const _SquircleArt({required this.asset, required this.size, required this.shadow});

  final String asset;
  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decode = (size * dpr).ceil().clamp(16, 512).toInt();
    final image = Image.asset(
      asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      cacheWidth: decode,
      cacheHeight: decode,
      gaplessPlayback: true,
    );
    if (!shadow || size < 22) return image;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: iconShape(size),
        shadows: [
          BoxShadow(
            color: const Color(0x38000000),
            blurRadius: size * 0.10,
            offset: Offset(0, size * 0.045),
          ),
        ],
      ),
      child: image,
    );
  }
}

/// App icon: the app's squircle artwork.
class MacAppIcon extends StatelessWidget {
  const MacAppIcon({super.key, required this.app, required this.size, this.shadow = true});

  final AppId app;
  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    if (!AppIconRegistry.isSquircle(app)) {
      return _PlatedArt(asset: AppIconRegistry.assetFor(app), size: size, shadow: shadow);
    }
    return _SquircleArt(asset: AppIconRegistry.assetFor(app), size: size, shadow: shadow);
  }
}

/// A third-party logo (Chrome, Blender, GIMP, ...) on Misty's light squircle
/// plate. The logo is the app's real artwork; the plate gives every icon the
/// same shape and size, like icons on macOS Big Sur and later.
class _PlatedArt extends StatelessWidget {
  const _PlatedArt({required this.asset, required this.size, this.shadow = true});

  final String asset;
  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final logo = size * 0.70;
    final decode = (logo * dpr).ceil().clamp(16, 256).toInt();
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          _SquircleArt(asset: AppIconRegistry.plate, size: size, shadow: shadow),
          Image.asset(
            asset,
            width: logo,
            height: logo,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            cacheWidth: decode,
            cacheHeight: decode,
            gaplessPlayback: true,
          ),
        ],
      ),
    );
  }
}

/// The Launchpad tile: a grid of coloured tiles on a graphite squircle.
class LaunchpadIcon extends StatelessWidget {
  const LaunchpadIcon({super.key, required this.size, this.shadow = true});

  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return _SquircleArt(asset: AppIconRegistry.launchpad, size: size, shadow: shadow);
  }
}

/// Folders that have their own engraved symbol.
enum FolderKind { home, projects, downloads, phone, documents, pictures, music, desktop, generic }

extension FolderKindAsset on FolderKind {
  String get asset => 'assets/icons/folders/$name.png';

  /// The symbol Finder shows for a folder name, like macOS does for the
  /// standard home folders.
  static FolderKind forName(String name) => switch (name.toLowerCase()) {
        'home' || 'root' || '~' => FolderKind.home,
        'projects' || 'code' || 'src' || 'repos' || 'developer' => FolderKind.projects,
        'downloads' => FolderKind.downloads,
        'phone' || 'android' || 'mnt' => FolderKind.phone,
        'documents' || 'notes' => FolderKind.documents,
        'pictures' || 'photos' || 'screenshots' => FolderKind.pictures,
        'music' => FolderKind.music,
        'desktop' => FolderKind.desktop,
        _ => FolderKind.generic,
      };
}

/// macOS-style blue folder with an engraved symbol.
class MacFolderIcon extends StatelessWidget {
  const MacFolderIcon({super.key, required this.size, this.kind = FolderKind.generic});

  final double size;
  final FolderKind kind;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decode = (size * dpr).ceil().clamp(16, 384).toInt();
    return Image.asset(
      kind.asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      cacheWidth: decode,
      cacheHeight: decode,
      gaplessPlayback: true,
    );
  }
}

/// Real artwork for a Linux desktop application (Blender, Chrome, GIMP, ...)
/// on the shared light plate, so it lines up with every other icon.
class LinuxAppIcon extends StatelessWidget {
  const LinuxAppIcon({super.key, required this.app, required this.size, this.shadow = true});

  final LinuxApp app;
  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) => _PlatedArt(asset: app.iconAsset, size: size, shadow: shadow);
}

/// Icons for Finder's sidebar, list and grid.
///
/// Folders use the engraved folder artwork (with the symbol for standard
/// folders such as Downloads or Pictures); files get a paper document with
/// their extension; small sidebar sizes use a tinted glyph like macOS.
class FinderItemIcon extends StatelessWidget {
  const FinderItemIcon({super.key, required this.kind, this.size = 22, this.name});

  /// 'home', 'downloads', 'phone', 'drive', 'folder', 'link' or 'file'.
  final String kind;
  final double size;

  /// File or folder name, used to pick the folder symbol or file extension.
  final String? name;

  @override
  Widget build(BuildContext context) {
    if (size <= 22) {
      final glyph = switch (kind) {
        'home' => Icons.home_rounded,
        'downloads' => Icons.download_for_offline_rounded,
        'phone' => Icons.phone_iphone_rounded,
        'drive' => Icons.storage_rounded,
        'folder' => Icons.folder_rounded,
        'link' => Icons.link_rounded,
        _ => Icons.insert_drive_file_rounded,
      };
      return Icon(glyph, size: size, color: const Color(0xFF3B9EFF));
    }
    final folderKind = switch (kind) {
      'home' => FolderKind.home,
      'downloads' => FolderKind.downloads,
      'phone' => FolderKind.phone,
      'folder' => FolderKindAsset.forName(name ?? ''),
      'drive' => FolderKind.generic,
      _ => null,
    };
    if (folderKind != null) return MacFolderIcon(size: size, kind: folderKind);
    return DocumentIcon(size: size, name: name ?? '', link: kind == 'link');
  }
}

/// A paper document with a folded corner and the file's extension.
class DocumentIcon extends StatelessWidget {
  const DocumentIcon({super.key, required this.size, required this.name, this.link = false});

  final double size;
  final String name;
  final bool link;

  @override
  Widget build(BuildContext context) {
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && dot < name.length - 1
        ? name.substring(dot + 1).toUpperCase()
        : '';
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _DocumentPainter(ext.length > 4 ? ext.substring(0, 4) : ext, link),
      ),
    );
  }
}

class _DocumentPainter extends CustomPainter {
  const _DocumentPainter(this.ext, this.link);

  final String ext;
  final bool link;

  static Color _labelColor(String ext) => switch (ext) {
        'SH' || 'BASH' || 'ZSH' => const Color(0xFF34C759),
        'PY' => const Color(0xFF3B82F6),
        'JS' || 'TS' || 'JSON' => const Color(0xFFF5B800),
        'MD' || 'TXT' => const Color(0xFF8E8E93),
        'PNG' || 'JPG' || 'JPEG' || 'GIF' || 'WEBP' || 'SVG' => const Color(0xFFAF52DE),
        'PDF' => const Color(0xFFFF453A),
        'ZIP' || 'TAR' || 'GZ' || 'XZ' || 'DEB' => const Color(0xFF8D6E63),
        'HTML' || 'CSS' => const Color(0xFFFF7A45),
        _ => const Color(0xFF0A84FF),
      };

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final pageW = w * 0.68;
    final left = (w - pageW) / 2;
    final top = h * 0.06;
    final bottom = h * 0.94;
    final fold = pageW * 0.30;
    final r = w * 0.04;
    final page = Path()
      ..moveTo(left + r, top)
      ..lineTo(left + pageW - fold, top)
      ..lineTo(left + pageW, top + fold)
      ..lineTo(left + pageW, bottom - r)
      ..quadraticBezierTo(left + pageW, bottom, left + pageW - r, bottom)
      ..lineTo(left + r, bottom)
      ..quadraticBezierTo(left, bottom, left, bottom - r)
      ..lineTo(left, top + r)
      ..quadraticBezierTo(left, top, left + r, top)
      ..close();
    canvas.drawShadow(page, Colors.black, w * 0.03, false);
    canvas.drawPath(
      page,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFFFFF), Color(0xFFE8EBF0)],
        ).createShader(Offset.zero & size),
    );
    final corner = Path()
      ..moveTo(left + pageW - fold, top)
      ..lineTo(left + pageW - fold, top + fold - r)
      ..quadraticBezierTo(left + pageW - fold, top + fold, left + pageW - fold + r, top + fold)
      ..lineTo(left + pageW, top + fold)
      ..close();
    canvas.drawPath(corner, Paint()..color = const Color(0xFFCDD2DA));
    // Text lines.
    final line = Paint()..color = const Color(0xFFD5D9E0);
    for (var i = 0; i < 3; i++) {
      final y = top + fold + h * 0.08 + i * h * 0.085;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left + pageW * 0.16, y, pageW * (i == 2 ? 0.46 : 0.68), h * 0.032),
          Radius.circular(h * 0.016),
        ),
        line,
      );
    }
    if (ext.isNotEmpty) {
      final label = Rect.fromLTWH(left + pageW * 0.12, bottom - h * 0.24, pageW * 0.76, h * 0.15);
      canvas.drawRRect(
        RRect.fromRectAndRadius(label, Radius.circular(h * 0.035)),
        Paint()..color = _labelColor(ext),
      );
      final text = TextPainter(
        text: TextSpan(
          text: ext,
          style: TextStyle(
            // Painters do not inherit DefaultTextStyle; name the UI font.
            fontFamily: 'Inter',
            color: Colors.white,
            fontSize: h * 0.095,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: label.width);
      text.paint(
        canvas,
        Offset(label.center.dx - text.width / 2, label.center.dy - text.height / 2),
      );
    }
    if (link) {
      final c = Offset(left + pageW * 0.18, bottom - h * 0.07);
      canvas.drawCircle(c, w * 0.09, Paint()..color = Colors.white);
      final arrow = Path()
        ..moveTo(c.dx - w * 0.04, c.dy + w * 0.03)
        ..lineTo(c.dx + w * 0.035, c.dy - w * 0.035)
        ..moveTo(c.dx - w * 0.005, c.dy - w * 0.04)
        ..lineTo(c.dx + w * 0.04, c.dy - w * 0.04)
        ..lineTo(c.dx + w * 0.04, c.dy + w * 0.005);
      canvas.drawPath(
        arrow,
        Paint()
          ..color = const Color(0xFF1C1C1E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.022
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_DocumentPainter oldDelegate) =>
      oldDelegate.ext != ext || oldDelegate.link != link;
}

/// Small running indicator dot under a dock icon.
class RunningDot extends StatelessWidget {
  const RunningDot({super.key, this.active = true});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 4,
      height: 4,
      decoration: BoxDecoration(
        color: active ? Colors.white.withValues(alpha: 0.86) : Colors.transparent,
        shape: BoxShape.circle,
      ),
    );
  }
}
