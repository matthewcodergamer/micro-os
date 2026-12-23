import 'package:flutter/material.dart';

/// Layout constants shared by the shell and the window manager.
const double kMenuBarHeight = 28;

/// Height of the Mobile experience's iPhone-style status bar row.
const double kMobileStatusBarHeight = 30;
const double kStatusBarHeight = kMenuBarHeight; // legacy alias
const double kCompactBreakpoint = 720;
const double kDockHeight = 92; // legacy
const double kDockReserved = 108; // legacy

/// macOS "Golden Gate" palette: dark chrome, Liquid-Glass translucency.
class MicroColors {
  const MicroColors._();

  static const accent = Color(0xFF0A84FF);
  static const panel = Color(0xCC1C1C1E);
  static const panelSolid = Color(0xFF1E1E21);
  // Opaque: a 5% see-through body let the home screen ghost through apps.
  static const windowBody = Color(0xFF1E1E21);
  static const windowHeader = Color(0xFF2B2B2F);
  static const sidebar = Color(0xFF28282C);
  static const border = Color(0x33FFFFFF);
  static const hairline = Color(0x1AFFFFFF);
  static const text = Color(0xFFF2F2F7);
  static const subtle = Color(0xFF9A9AA3);
  static const green = Color(0xFF28C840);
  static const amber = Color(0xFFFEBC2E);
  static const red = Color(0xFFFF5F57);
  static const inactiveLight = Color(0xFF4A4A4D);
}

/// macOS / iOS light-appearance chrome, used around light app content (the
/// Terminal's white Basic profile) so the window reads as one surface.
class LightChrome {
  const LightChrome._();

  /// Desktop title bar (focused / background window).
  static const titleBar = Color(0xFFE9E9E9);
  static const titleBarInactive = Color(0xFFF6F6F6);
  static const title = Color(0xFF3C3C3C);
  static const titleInactive = Color(0xFFAAAAAA);
  static const hairline = Color(0x26000000);

  /// iOS navigation bar and the solid status bar above it.
  static const navBar = Color(0xFFF7F7F7);
  static const navSeparator = Color(0x33000000);
  static const tint = Color(0xFF007AFF);

  /// Terminal tab bar, accessory keys and the home-indicator strip.
  static const tabBar = Color(0xFFDADADA);
  static const tabSelected = Color(0xFFEFEFEF);
  static const accessory = Color(0xFFF2F2F4);
  static const label = Color(0xFF1C1C1E);
  static const secondaryLabel = Color(0xFF6E6E73);
  static const inactiveLight = Color(0xFFDCDCDC);
}

/// Frosted "Liquid Glass" decoration used by the dock, Control Center tiles,
/// Spotlight and the lock screen controls.
BoxDecoration glassDecoration({
  double radius = 24,
  double topAlpha = 0.30,
  double bottomAlpha = 0.12,
  double borderAlpha = 0.35,
}) {
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: topAlpha),
        Colors.white.withValues(alpha: bottomAlpha),
      ],
    ),
    border: Border.all(
      color: Colors.white.withValues(alpha: borderAlpha),
      width: 0.8,
    ),
  );
}

ThemeData buildMicroTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: MicroColors.accent,
    brightness: Brightness.dark,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    fontFamily: 'Inter',
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.compact,
    // Material spaces its letters out; Apple's text is set tight.
    textTheme: const TextTheme(
      bodyLarge: TextStyle(letterSpacing: -0.2),
      bodyMedium: TextStyle(color: MicroColors.text, fontSize: 14, letterSpacing: -0.1),
      bodySmall: TextStyle(color: MicroColors.subtle, fontSize: 12, letterSpacing: 0),
      labelLarge: TextStyle(letterSpacing: -0.1),
      labelMedium: TextStyle(letterSpacing: 0),
      labelSmall: TextStyle(letterSpacing: 0),
      titleMedium: TextStyle(
        color: MicroColors.text,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
      titleSmall: TextStyle(letterSpacing: -0.1),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xFB2B2B30),
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: MicroColors.border, width: 0.8),
      ),
      textStyle: const TextStyle(color: MicroColors.text, fontSize: 14),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
        return states.contains(WidgetState.selected)
            ? MicroColors.green
            : const Color(0xFF48484C);
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: MicroColors.accent,
      thumbColor: Colors.white,
      inactiveTrackColor: Color(0xFF48484C),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: const Color(0x14FFFFFF),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: MicroColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: MicroColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: MicroColors.accent, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: MicroColors.accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: const StadiumBorder(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: MicroColors.text,
        side: const BorderSide(color: MicroColors.border),
        shape: const StadiumBorder(),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: MicroColors.accent),
    ),
    dividerColor: MicroColors.hairline,
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: MicroColors.accent,
      linearTrackColor: Color(0x22FFFFFF),
    ),
  );
}
