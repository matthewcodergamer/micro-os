import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Every application that can be hosted in a desktop window.
///
/// Each one is a real, working app. (Earlier builds listed Maps, Mail,
/// Photos, Music and an App Store that only showed a "coming soon" card.)
///
/// The coding agents (OpenCode, Claude Code, Codex, Gemini CLI) are apps of
/// their own: each opens a Terminal window running that agent, installing it
/// first if needed, the way they run in Terminal on a Mac.
enum AppId {
  terminal,
  opencode,
  claude,
  codex,
  gemini,
  desktop,
  browser,
  files,
  settings,
  calculator,
  notes,
  weather,
}

/// Apps that render a real, working surface today.
const List<AppId> kAvailableApps = AppId.values;

bool isAppAvailable(AppId app) => kAvailableApps.contains(app);

extension AppIdInfo on AppId {
  String get title => switch (this) {
        AppId.terminal => 'Terminal',
        AppId.desktop => 'Linux Desktop',
        AppId.browser => 'Browser',
        AppId.files => 'Finder',
        AppId.opencode => 'OpenCode',
        AppId.claude => 'Claude Code',
        AppId.codex => 'Codex',
        AppId.gemini => 'Gemini CLI',
        AppId.settings => 'System Settings',
        AppId.calculator => 'Calculator',
        AppId.notes => 'Notes',
        AppId.weather => 'Weather',
      };

  /// Short name used under Dock and home-screen icons.
  String get shortTitle => switch (this) {
        AppId.desktop => 'Desktop',
        AppId.settings => 'Settings',
        AppId.claude => 'Claude',
        AppId.gemini => 'Gemini',
        _ => title,
      };

  String get subtitle => switch (this) {
        AppId.terminal => 'Linux shell',
        AppId.desktop => 'X11 desktop session',
        AppId.browser => 'Chromium on the Linux desktop',
        AppId.files => 'Files on Linux and your phone',
        AppId.opencode => 'Open-source coding agent, any model',
        AppId.claude => "Anthropic's coding agent",
        AppId.codex => "OpenAI's coding agent",
        AppId.gemini => "Google's coding agent",
        AppId.settings => 'Preferences',
        AppId.calculator => 'Quick maths',
        AppId.notes => 'Notes saved in ~/Notes',
        AppId.weather => 'Forecasts from Open-Meteo',
      };

  /// Sensible default window size on a tablet-sized screen.
  Size get defaultSize => switch (this) {
        AppId.terminal => const Size(700, 440),
        AppId.desktop => const Size(860, 560),
        AppId.browser => const Size(900, 600),
        AppId.files => const Size(780, 500),
        AppId.opencode ||
        AppId.claude ||
        AppId.codex ||
        AppId.gemini =>
          const Size(760, 500),
        AppId.settings => const Size(760, 540),
        AppId.calculator => const Size(320, 500),
        AppId.notes => const Size(680, 460),
        AppId.weather => const Size(400, 680),
      };
}

extension AgentAppId on AppId {
  /// True for the coding-agent apps, which are Terminal windows underneath.
  bool get isAgent =>
      this == AppId.opencode ||
      this == AppId.claude ||
      this == AppId.codex ||
      this == AppId.gemini;

  /// Apps whose content is the Terminal (and so follows its colour profile).
  bool get isTerminal => this == AppId.terminal || isAgent;
}

/// A single managed window. Mutable on purpose: the window manager updates
/// geometry and stacking order many times per drag.
class ManagedWindow {
  ManagedWindow({
    required this.id,
    required this.app,
    required this.title,
    required Rect rect,
    required this.zIndex,
    this.args,
  }) : geometry = ValueNotifier<Rect>(rect);

  final int id;
  final AppId app;
  final List<String>? args;
  String title;
  int zIndex;

  /// Where the window is. Its frame listens to this alone, so dragging or
  /// resizing one window repaints that window, not the whole desktop.
  final ValueNotifier<Rect> geometry;
  Rect get rect => geometry.value;
  set rect(Rect value) => geometry.value = value;

  bool minimized = false;
  bool maximized = false;
  Rect? restoreRect;

  /// True when the window is locked to the usable area (phone portrait).
  bool pinned = false;

  /// Mobile: the green light lets the window use the full width, without the
  /// margin of wallpaper around it.
  bool edgeToEdge = false;
}
