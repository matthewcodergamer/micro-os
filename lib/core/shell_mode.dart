import 'dart:ui';

/// How the shell presents application windows.
///
/// Misty OS is a desktop that also has to feel native on a phone. Instead of
/// choosing one compromise, the user can pick the experience that fits them:
///
/// * [automatic] gives phones immersive, full-screen apps and keeps floating
///   macOS windows on tablets and desktop-sized screens.
/// * [desktop] always uses draggable, resizable macOS windows.
/// * [mobile] always uses edge-to-edge, touch-first full-screen apps.
enum ShellMode { automatic, desktop, mobile }

extension ShellModeInfo on ShellMode {
  String get storageValue => name;

  String get title => switch (this) {
    ShellMode.automatic => 'Automatic',
    ShellMode.desktop => 'Desktop',
    ShellMode.mobile => 'Mobile',
  };

  String get description => switch (this) {
    ShellMode.automatic =>
      'Full-screen, touch-friendly apps on phones. Floating macOS windows on '
          'tablets and larger screens.',
    ShellMode.desktop =>
      'The complete macOS experience everywhere: movable, resizable windows '
          'and a persistent Dock on larger screens.',
    ShellMode.mobile =>
      'Every app opens edge to edge with a compact mobile header and larger '
          'touch targets. Best for one-handed use.',
  };
}

ShellMode shellModeFromStorage(String? value) {
  for (final mode in ShellMode.values) {
    if (mode.storageValue == value) return mode;
  }
  return ShellMode.automatic;
}

/// Resolves [mode] against the current screen size.
///
/// The shortest side is used instead of the width so a phone stays in the
/// full-screen layout when it is rotated to landscape.
bool resolveMobileShell(ShellMode mode, Size size) {
  return switch (mode) {
    ShellMode.mobile => true,
    ShellMode.desktop => false,
    // `shortestSide == 0` happens on the first frame. Treat it as desktop so
    // windows opened before layout still get sensible floating geometry; the
    // first real layout pass immediately reflows them.
    ShellMode.automatic => size.shortestSide > 0 && size.shortestSide < 600,
  };
}

/// How the Desktop experience arranges its bars.
enum DesktopLayout {
  mac('Mac', 'Menu bar and Dock'),
  taskbar('Taskbar', 'Start menu, open windows and the clock in one bar');

  const DesktopLayout(this.title, this.description);

  final String title;
  final String description;

  static DesktopLayout fromStorage(String? value) {
    for (final layout in values) {
      if (layout.name == value) return layout;
    }
    return mac;
  }
}

/// The two ways to use Misty OS, offered on first launch and switchable at
/// any time from Control Center or System Settings.
enum Experience { desktop, mobile }

extension ExperienceInfo on Experience {
  String get title => switch (this) {
    Experience.desktop => 'Desktop',
    Experience.mobile => 'Mobile',
  };

  String get tagline => switch (this) {
    Experience.desktop => 'A real desktop with a mouse cursor',
    Experience.mobile => 'The same desktop, made for touch',
  };

  String get description => switch (this) {
    Experience.desktop =>
      'Movable, resizable windows and an on-screen pointer. Drag one finger '
          'to move it, tap to click, two fingers to scroll or right-click.',
    Experience.mobile =>
      'Apps open full screen with large touch targets. Tap things directly; '
          'the keyboard appears when you need it.',
  };
}

