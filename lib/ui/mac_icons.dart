import 'package:flutter/material.dart';

import '../core/linux_apps.dart';
import '../models/window_state.dart';

ShapeBorder _squircle(double size, {BorderSide side = BorderSide.none}) {
  return ContinuousRectangleBorder(
    borderRadius: BorderRadius.circular(size * 0.44),
    side: side,
  );
}

/// The single source of truth for approved application artwork.
///
/// Dock, Launchpad, Spotlight, Finder, window title bars and the app switcher
/// all render [MacAppIcon], which reads this registry. Add a new PNG here and
/// it appears everywhere at once — no screen may map its own icons.
class AppIconRegistry {
  const AppIconRegistry._();

  static const Map<AppId, String> _assets = <AppId, String>{
    AppId.files: 'assets/icons/dock/finder-icon.png',
    AppId.terminal: 'assets/icons/dock/terminal-icon.png',
    AppId.browser: 'assets/icons/dock/safari-icon.png',
    AppId.settings: 'assets/icons/dock/settings-icon.png',
  };

  /// Approved artwork for [app], or `null` when only the generic squircle
  /// glyph exists yet.
  static String? assetFor(AppId app) => _assets[app];

  static bool hasAsset(AppId app) => _assets.containsKey(app);
}

/// Dock / Spotlight app icon: a glossy squircle with a per-app glyph.
class MacAppIcon extends StatelessWidget {
  const MacAppIcon({super.key, required this.app, required this.size});

  final AppId app;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Use the approved Dock artwork everywhere this icon is shown.
    final asset = AppIconRegistry.assetFor(app);
    if (asset != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22),
        child: Image.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          cacheWidth: (size * 2).round(),
          cacheHeight: (size * 2).round(),
        ),
      );
    }
    final shape = _squircle(size);
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          gradient: _gradient(app),
          shadows: [
            BoxShadow(
              color: const Color(0x44000000),
              blurRadius: size * 0.14,
              offset: Offset(0, size * 0.06),
            ),
          ],
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _glyph(app, size),
              // Top gloss.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment(0, 0.55),
                    colors: [
                      Color(0x55FFFFFF),
                      Color(0x00FFFFFF),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static LinearGradient _gradient(AppId app) {
    const begin = Alignment.topCenter;
    const end = Alignment.bottomCenter;
    return switch (app) {
      AppId.terminal => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFF3A3A3F), Color(0xFF151517)],
        ),
      AppId.desktop => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFF5AC8FA), Color(0xFF0A60FF)],
        ),
      AppId.browser => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFF64D2FF), Color(0xFF0A84FF)],
        ),
      AppId.files => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFF6CC4FF), Color(0xFF1F7BF2)],
        ),
      AppId.aiHub => const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF8A65), Color(0xFFBF5AF2), Color(0xFF3D3AE0)],
          stops: [0.0, 0.55, 1.0],
        ),
      AppId.settings => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFFB4B4BA), Color(0xFF6E6E75)],
        ),
      AppId.calculator => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFF4A4A4F), Color(0xFF1C1C1E)],
        ),
      AppId.notes => const LinearGradient(
          begin: begin,
          end: end,
          colors: [Color(0xFFFFFFFF), Color(0xFFF2F2F2)],
        ),
    };
  }

  static Widget _glyph(AppId app, double size) {
    final iconSize = size * 0.52;
    final shadow = <Shadow>[
      Shadow(
        color: Colors.black.withValues(alpha: 0.28),
        blurRadius: size * 0.05,
        offset: Offset(0, size * 0.02),
      ),
    ];
    if (app == AppId.notes) {
      // macOS Notes: a yellow header over ruled white paper.
      return Column(
        children: [
          Container(
            height: size * 0.30,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFD84D), Color(0xFFF7C325)],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(size * 0.16, size * 0.10, size * 0.16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    Container(height: size * 0.025, color: const Color(0xFFD9D9DE)),
                    SizedBox(height: size * 0.11),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (app == AppId.calculator) {
      // Graphite body with the orange operator keys of the macOS calculator.
      final key = size * 0.17;
      Widget dot(Color color) => Container(
            width: key,
            height: key,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          );
      return Center(
        child: SizedBox(
          width: key * 3.6,
          child: Wrap(
            spacing: key * 0.3,
            runSpacing: key * 0.3,
            children: [
              dot(const Color(0xFFA5A5AA)),
              dot(const Color(0xFFA5A5AA)),
              dot(const Color(0xFFFF9F0A)),
              dot(const Color(0xFF636366)),
              dot(const Color(0xFF636366)),
              dot(const Color(0xFFFF9F0A)),
            ],
          ),
        ),
      );
    }
    final icon = switch (app) {
      AppId.terminal => Icons.terminal_rounded,
      AppId.desktop => Icons.desktop_windows_rounded,
      AppId.browser => Icons.travel_explore_rounded,
      AppId.files => Icons.folder_rounded,
      AppId.aiHub => Icons.auto_awesome_rounded,
      AppId.settings => Icons.settings_rounded,
      AppId.calculator => Icons.calculate_rounded,
      AppId.notes => Icons.sticky_note_2_rounded,
    };
    return Center(
      child: Icon(icon, color: Colors.white, size: iconSize, shadows: shadow),
    );
  }
}

/// Real artwork for a Linux desktop application.
///
/// The PNG is the program's own icon (Blender, Chrome, GIMP, ...), not a
/// recoloured Material glyph. A faint glass plate keeps dark artwork readable
/// on the Launchpad while leaving the original logo untouched.
class LinuxAppIcon extends StatelessWidget {
  const LinuxAppIcon({super.key, required this.app, required this.size});

  final LinuxApp app;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.22;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: Colors.white.withValues(alpha: 0.055),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.10),
          width: 0.7,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: size * 0.10,
            offset: Offset(0, size * 0.045),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(size * 0.055),
        child: Image.asset(
          app.iconAsset,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          cacheWidth: (size * 2.4).round(),
          cacheHeight: (size * 2.4).round(),
        ),
      ),
    );
  }
}

/// Native-looking Finder glyphs shared by sidebar locations and file rows.
class FinderItemIcon extends StatelessWidget {
  const FinderItemIcon({super.key, required this.kind, this.size = 22});

  final String kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (icon, colors) = switch (kind) {
      'home' => (Icons.home_rounded, const [Color(0xFF64D2FF), Color(0xFF0A84FF)]),
      'downloads' => (Icons.download_rounded, const [Color(0xFF64D2FF), Color(0xFF0A84FF)]),
      'phone' => (Icons.phone_iphone_rounded, const [Color(0xFF8E8E93), Color(0xFF48484A)]),
      'drive' => (Icons.storage_rounded, const [Color(0xFF8E8E93), Color(0xFF48484A)]),
      'folder' => (Icons.folder_rounded, const [Color(0xFF64D2FF), Color(0xFF0A84FF)]),
      'link' => (Icons.link_rounded, const [Color(0xFFAEAEB2), Color(0xFF636366)]),
      _ => (Icons.insert_drive_file_rounded, const [Color(0xFFAEAEB2), Color(0xFF636366)]),
    };
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          borderRadius: BorderRadius.circular(size * 0.22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: size * 0.12,
              offset: Offset(0, size * 0.05),
            ),
          ],
        ),
        child: Icon(icon, color: Colors.white, size: size * 0.72),
      ),
    );
  }
}

/// Small running indicator dot under a dock icon.
class RunningDot extends StatelessWidget {
  const RunningDot({super.key, this.active = true});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(
        color: active ? Colors.white : Colors.transparent,
        shape: BoxShape.circle,
      ),
    );
  }
}
