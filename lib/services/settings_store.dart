import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/desktop_input.dart';
import '../core/opencode_themes.dart';
import '../core/display_scale.dart';
import '../core/shell_mode.dart';
import '../core/terminal_profiles.dart';
import '../core/wallpapers.dart';

/// Stores ordinary UI settings separately from secrets.
///
/// The optional lock-screen password uses Android encrypted storage backed by
/// the platform keystore. It gates the Misty OS shell only; it does not encrypt
/// Linux files or replace Android device authentication.
class SettingsStore extends ChangeNotifier {
  static const _kSingleProcess = 'browser.single_process';
  static const _kInstalledAt = 'runtime.installed_at';
  static const _kOpenCodeTheme = 'opencode.theme';
  static const _kOpenCodeSmartMode = 'opencode.smart_mode';
  static const _kTerminalFontSize = 'terminal.font_size';
  static const _kTerminalProfile = 'terminal.profile';
  static const _kTerminalLook = 'terminal.look';
  static const _kDockAutoHide = 'dock.auto_hide';
  static const _kDockVisibility = 'dock.visibility';
  static const _kShellMode = 'shell.mode';
  static const _kSystemBarsVisible = 'system.bars_visible';
  static const _kUserName = 'user.name';
  static const _kLoginPassword = 'user.lock_password';
  static const _kWallpaper = 'desktop.wallpaper';
  static const _kDesktopPointerMode = 'desktop.pointer_mode';
  static const _kDesktopCursorSpeed = 'desktop.cursor_speed';
  static const _kCursorMode = 'shell.cursor_mode';
  static const _kDesktopDensity = 'desktop.density';
  static const _kDesktopLandscape = 'desktop.landscape';
  static const _kExperienceChosen = 'shell.experience_chosen';
  static const _kLinuxDisplayScale = 'desktop.display_scale';
  static const _kBrowserGpu = 'browser.gpu';
  static const _kDockRemoved = 'dock.removed';
  static const _kDockAdded = 'dock.added';
  static const _kHomeHidden = 'home.hidden';
  static const _kDesktopLayout = 'desktop.layout';
  static const _kDesktopIcons = 'desktop.icons';
  static const _kDesktopApps = 'desktop.apps';
  static const _kDesktopHidden = 'desktop.hidden';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  bool singleProcessBrowser = false;
  String? installedAt;
  String openCodeTheme = kDefaultOpenCodeTheme;

  /// OpenCode Smart Mode (skills, rules, thinking and docs tools, the
  /// screenshot plugin). On unless the user switches it off.
  bool openCodeSmartMode = true;
  double terminalFontSize = 13;
  String terminalProfile = kDefaultTerminalProfile;
  String userName = 'Misty OS User';
  String wallpaper = kDefaultWallpaperId;
  String? loginPassword;
  bool loginPasswordStorageUnavailable = false;
  bool loginPasswordMigrationPending = false;
  bool systemBarsVisible = false;
  DockVisibilityMode dockVisibilityMode = DockVisibilityMode.automatic;
  ShellMode shellMode = ShellMode.automatic;
  DesktopPointerMode desktopPointerMode = DesktopPointerMode.trackpad;
  double desktopCursorSpeed = 1.35;

  /// Desktop experience: fingers drive an on-screen mouse cursor everywhere
  /// (Flutter shell and Linux desktop alike). Off = direct touch.
  bool cursorMode = false;

  /// How much fits on a phone screen in the Desktop experience.
  DesktopDensity desktopDensity = DesktopDensity.standard;

  /// Turn a phone to landscape for the Desktop experience.
  bool desktopLandscape = true;

  /// Whether the first-run "Desktop or Mobile" choice has been made.
  bool experienceChosen = false;

  /// Linux desktop pixels per Android dp. 0 = automatic (1.0 on phones,
  /// 1.25 on tablets). Larger values fit more on screen with smaller text.
  double linuxDisplayScale = 0;

  /// Opt-in Chromium GPU rasterization (software compositing otherwise).
  bool browserGpu = false;

  /// Apps dragged out of the Dock into the Trash, and apps added to it.
  /// Stored as changes to the default Dock so new defaults still appear.
  Set<String> dockRemoved = <String>{};
  List<String> dockAdded = <String>[];

  /// Apps dragged off the phone home screen (still in Launchpad / search).
  Set<String> homeHidden = <String>{};

  /// Menu bar and Dock, or a taskbar with a Start menu.
  DesktopLayout desktopLayout = DesktopLayout.mac;

  /// Where desktop icons were dragged to: icon id -> grid column (counted
  /// from the right edge) and row. Icons not listed line up by themselves.
  Map<String, ({int column, int row})> desktopIcons = <String, ({int column, int row})>{};

  /// App shortcuts on the desktop (an [AppId] name, or "linux:" + app id),
  /// and the standard folders taken off it.
  List<String> desktopApps = <String>[];
  Set<String> desktopHidden = <String>{};

  bool get hasPassword =>
      loginPasswordStorageUnavailable ||
      (loginPassword != null && loginPassword!.isNotEmpty);

  /// Asset path for the selected desktop wallpaper.
  String get wallpaperAsset => wallpaperAssetFor(wallpaper);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    singleProcessBrowser = prefs.getBool(_kSingleProcess) ?? false;
    installedAt = prefs.getString(_kInstalledAt);
    openCodeTheme =
        prefs.getString(_kOpenCodeTheme) ?? kDefaultOpenCodeTheme;
    openCodeSmartMode = prefs.getBool(_kOpenCodeSmartMode) ?? true;
    terminalFontSize =
        (prefs.getDouble(_kTerminalFontSize) ?? 13).clamp(10, 18).toDouble();
    terminalProfile =
        prefs.getString(_kTerminalProfile) ?? kDefaultTerminalProfile;
    // The white profile used to be the default. Everyone on it moves to the
    // dark Mac look once; choosing white again afterwards sticks.
    if ((prefs.getInt(_kTerminalLook) ?? 1) < 2) {
      if (terminalProfile == 'basic' || terminalProfile == 'basic-light') {
        terminalProfile = kDefaultTerminalProfile;
        await prefs.setString(_kTerminalProfile, terminalProfile);
      }
      if (openCodeTheme == 'light') {
        openCodeTheme = kDefaultOpenCodeTheme;
        await prefs.setString(_kOpenCodeTheme, openCodeTheme);
      }
      await prefs.setInt(_kTerminalLook, 2);
    }
    userName = prefs.getString(_kUserName) ?? 'Misty OS User';
    final storedDockVisibility = prefs.getString(_kDockVisibility);
    dockVisibilityMode = storedDockVisibility == null
        // Migrate the old boolean: auto-hide was on by default, so it maps to
        // Automatic (which keeps the Dock visible on desktop-size screens).
        ? (prefs.getBool(_kDockAutoHide) ?? true
              ? DockVisibilityMode.automatic
              : DockVisibilityMode.alwaysVisible)
        : DockVisibilityModeInfo.fromStorage(storedDockVisibility);
    systemBarsVisible = prefs.getBool(_kSystemBarsVisible) ?? false;
    shellMode = shellModeFromStorage(prefs.getString(_kShellMode));
    wallpaper = prefs.getString(_kWallpaper) ?? kDefaultWallpaperId;
    desktopPointerMode = DesktopPointerModeInfo.fromStorage(
      prefs.getString(_kDesktopPointerMode),
    );
    desktopCursorSpeed =
        (prefs.getDouble(_kDesktopCursorSpeed) ?? 1.35).clamp(0.8, 2.0).toDouble();
    cursorMode = prefs.getBool(_kCursorMode) ?? false;
    desktopDensity = desktopDensityFromStorage(prefs.getString(_kDesktopDensity));
    desktopLandscape = prefs.getBool(_kDesktopLandscape) ?? true;
    experienceChosen = prefs.getBool(_kExperienceChosen) ?? false;
    linuxDisplayScale =
        (prefs.getDouble(_kLinuxDisplayScale) ?? 0).clamp(0.0, 2.0).toDouble();
    browserGpu = prefs.getBool(_kBrowserGpu) ?? false;
    dockRemoved = (prefs.getStringList(_kDockRemoved) ?? const <String>[]).toSet();
    dockAdded = prefs.getStringList(_kDockAdded) ?? <String>[];
    homeHidden = (prefs.getStringList(_kHomeHidden) ?? const <String>[]).toSet();
    desktopLayout = DesktopLayout.fromStorage(prefs.getString(_kDesktopLayout));
    desktopApps = prefs.getStringList(_kDesktopApps) ?? <String>[];
    desktopHidden = (prefs.getStringList(_kDesktopHidden) ?? const <String>[]).toSet();
    desktopIcons = _decodeIcons(prefs.getStringList(_kDesktopIcons) ?? const <String>[]);

    // Migrate older installations that kept the password in plain preferences.
    final legacyPassword = prefs.getString(_kLoginPassword);
    try {
      final securePassword = await _secureStorage.read(key: _kLoginPassword);
      loginPasswordStorageUnavailable = false;
      if (securePassword != null) {
        loginPassword = securePassword;
        if (legacyPassword != null) {
          try {
            await prefs.remove(_kLoginPassword);
          } catch (_) {
            loginPasswordMigrationPending = true;
          }
        }
      } else if (legacyPassword != null) {
        loginPassword = legacyPassword;
        try {
          await _secureStorage.write(
            key: _kLoginPassword,
            value: legacyPassword,
          );
          await prefs.remove(_kLoginPassword);
          loginPasswordMigrationPending = false;
        } catch (_) {
          loginPasswordMigrationPending = true;
        }
      } else {
        loginPassword = null;
      }
    } catch (_) {
      // Fail closed if the secure password may exist but the keystore cannot
      // be read. A legacy password remains usable while migration is pending.
      loginPassword = legacyPassword;
      loginPasswordStorageUnavailable = legacyPassword == null;
      loginPasswordMigrationPending = legacyPassword != null;
    }
    notifyListeners();
  }

  Future<void> setSingleProcessBrowser(bool value) async {
    singleProcessBrowser = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSingleProcess, value);
  }

  Future<void> setTerminalFontSize(double value) async {
    terminalFontSize = value.clamp(10, 18).toDouble();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kTerminalFontSize, terminalFontSize);
  }

  Future<void> setTerminalProfile(String value) async {
    terminalProfile = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTerminalProfile, value);
  }

  Future<void> setUserName(String value) async {
    final trimmed = value.trim();
    userName = trimmed.isEmpty ? 'Misty OS User' : trimmed;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUserName, userName);
  }

  Future<void> setLoginPassword(String? value) async {
    final next = (value == null || value.isEmpty) ? null : value;
    final prefs = await SharedPreferences.getInstance();
    if (next == null) {
      await _secureStorage.delete(key: _kLoginPassword);
      await prefs.remove(_kLoginPassword);
    } else {
      // Write the encrypted value first, then remove any legacy plaintext copy.
      await _secureStorage.write(key: _kLoginPassword, value: next);
      await prefs.remove(_kLoginPassword);
    }
    loginPassword = next;
    loginPasswordStorageUnavailable = false;
    loginPasswordMigrationPending = false;
    notifyListeners();
  }

  Future<void> setSystemBarsVisible(bool value) async {
    systemBarsVisible = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSystemBarsVisible, value);
  }

  /// The Dock's apps: [defaults] minus the ones removed, plus the ones added.
  List<T> dockApps<T extends Enum>(List<T> defaults, List<T> all) {
    return <T>[
      for (final app in defaults)
        if (!dockRemoved.contains(app.name)) app,
      for (final name in dockAdded)
        for (final app in all)
          if (app.name == name && !defaults.contains(app)) app,
    ];
  }

  Future<void> removeFromDock(String app) async {
    dockAdded.remove(app);
    dockRemoved.add(app);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kDockRemoved, dockRemoved.toList());
    await prefs.setStringList(_kDockAdded, dockAdded);
  }

  Future<void> addToDock(String app) async {
    dockRemoved.remove(app);
    if (!dockAdded.contains(app)) dockAdded.add(app);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kDockRemoved, dockRemoved.toList());
    await prefs.setStringList(_kDockAdded, dockAdded);
  }

  Future<void> hideFromHome(String app) async {
    if (!homeHidden.add(app)) return;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kHomeHidden, homeHidden.toList());
  }

  Future<void> setDesktopLayout(DesktopLayout value) async {
    if (desktopLayout == value) return;
    desktopLayout = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDesktopLayout, value.name);
  }

  /// Stored as "column,row,id"; an id may contain anything but starts last.
  static Map<String, ({int column, int row})> _decodeIcons(List<String> lines) {
    final icons = <String, ({int column, int row})>{};
    for (final line in lines) {
      final parts = line.split(',');
      if (parts.length < 3) continue;
      final column = int.tryParse(parts[0]);
      final row = int.tryParse(parts[1]);
      if (column == null || row == null) continue;
      icons[parts.sublist(2).join(',')] = (column: column, row: row);
    }
    return icons;
  }

  /// Remembers where icons were dropped.
  Future<void> placeDesktopIcons(Map<String, ({int column, int row})> moved) async {
    if (moved.isEmpty) return;
    desktopIcons = <String, ({int column, int row})>{...desktopIcons, ...moved};
    notifyListeners();
    await _saveDesktop();
  }

  /// Lines every icon up again.
  Future<void> cleanUpDesktop() async {
    if (desktopIcons.isEmpty) return;
    desktopIcons = <String, ({int column, int row})>{};
    notifyListeners();
    await _saveDesktop();
  }

  Future<void> addToDesktop(String id) async {
    if (desktopApps.contains(id)) return;
    desktopApps = <String>[...desktopApps, id];
    notifyListeners();
    await _saveDesktop();
  }

  /// Takes a shortcut or a standard folder off the desktop.
  Future<void> removeFromDesktop(String id) async {
    if (id.startsWith('app:')) {
      desktopApps = <String>[
        for (final app in desktopApps)
          if (app != id.substring(4)) app,
      ];
    } else {
      desktopHidden = <String>{...desktopHidden, id};
    }
    desktopIcons = <String, ({int column, int row})>{...desktopIcons}..remove(id);
    notifyListeners();
    await _saveDesktop();
  }

  Future<void> _saveDesktop() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kDesktopApps, desktopApps);
    await prefs.setStringList(_kDesktopHidden, desktopHidden.toList());
    await prefs.setStringList(_kDesktopIcons, <String>[
      for (final MapEntry(:key, :value) in desktopIcons.entries) '${value.column},${value.row},$key',
    ]);
  }

  Future<void> showOnHome(String app) async {
    if (!homeHidden.remove(app)) return;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kHomeHidden, homeHidden.toList());
  }

  /// Puts every app back on the Dock, the home screen and the desktop.
  Future<void> resetDockAndHome() async {
    dockRemoved.clear();
    dockAdded.clear();
    homeHidden.clear();
    desktopHidden = <String>{};
    desktopIcons = <String, ({int column, int row})>{};
    notifyListeners();
    await _saveDesktop();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kDockRemoved);
    await prefs.remove(_kDockAdded);
    await prefs.remove(_kHomeHidden);
  }

  Future<void> setDockVisibilityMode(DockVisibilityMode value) async {
    if (dockVisibilityMode == value) return;
    dockVisibilityMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDockVisibility, value.storageValue);
  }

  Future<void> setShellMode(ShellMode value) async {
    if (shellMode == value) return;
    shellMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kShellMode, value.storageValue);
  }

  Future<void> setOpenCodeTheme(String value) async {
    final known = kOpenCodeThemes.any((choice) => choice.id == value);
    openCodeTheme = known ? value : kDefaultOpenCodeTheme;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOpenCodeTheme, openCodeTheme);
  }

  Future<void> setOpenCodeSmartMode(bool value) async {
    if (openCodeSmartMode == value) return;
    openCodeSmartMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOpenCodeSmartMode, value);
  }

  Future<void> setWallpaper(String value) async {
    wallpaper = wallpaperById(value).id;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWallpaper, wallpaper);
  }

  Future<void> setDesktopPointerMode(DesktopPointerMode value) async {
    if (desktopPointerMode == value) return;
    desktopPointerMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDesktopPointerMode, value.storageValue);
  }

  Future<void> setDesktopCursorSpeed(double value) async {
    final next = value.clamp(0.8, 2.0).toDouble();
    if ((desktopCursorSpeed - next).abs() < 0.001) return;
    desktopCursorSpeed = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kDesktopCursorSpeed, desktopCursorSpeed);
  }

  Future<void> setCursorMode(bool value) async {
    if (cursorMode == value) return;
    cursorMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kCursorMode, value);
  }

  Future<void> setDesktopDensity(DesktopDensity value) async {
    if (desktopDensity == value) return;
    desktopDensity = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDesktopDensity, value.name);
  }

  Future<void> setDesktopLandscape(bool value) async {
    if (desktopLandscape == value) return;
    desktopLandscape = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDesktopLandscape, value);
  }

  Future<void> setLinuxDisplayScale(double value) async {
    final next = value <= 0 ? 0.0 : value.clamp(0.8, 2.0).toDouble();
    if ((linuxDisplayScale - next).abs() < 0.001) return;
    linuxDisplayScale = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kLinuxDisplayScale, next);
  }

  /// Effective Linux desktop scale for a screen whose shortest side is
  /// [shortestSide] logical pixels.
  double resolvedLinuxDisplayScale(double shortestSide) {
    if (linuxDisplayScale > 0) return linuxDisplayScale;
    return shortestSide >= 600 ? 1.25 : 1.0;
  }

  Future<void> setBrowserGpu(bool value) async {
    if (browserGpu == value) return;
    browserGpu = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBrowserGpu, value);
  }

  /// Applies one of the two first-run experiences in a single update.
  Future<void> applyExperience(Experience experience) async {
    switch (experience) {
      case Experience.desktop:
        shellMode = ShellMode.desktop;
        cursorMode = true;
        desktopPointerMode = DesktopPointerMode.trackpad;
      case Experience.mobile:
        shellMode = ShellMode.mobile;
        cursorMode = false;
        // Linux apps full screen on a phone: tap, swipe to scroll.
        desktopPointerMode = DesktopPointerMode.direct;
    }
    dockVisibilityMode = DockVisibilityMode.automatic;
    experienceChosen = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kShellMode, shellMode.storageValue);
    await prefs.setBool(_kCursorMode, cursorMode);
    await prefs.setString(_kDesktopPointerMode, desktopPointerMode.storageValue);
    await prefs.setString(_kDockVisibility, dockVisibilityMode.storageValue);
    await prefs.setBool(_kExperienceChosen, true);
  }

  /// The experience the current settings correspond to, if any.
  Experience? get experience {
    if (shellMode == ShellMode.desktop && cursorMode) return Experience.desktop;
    if (shellMode == ShellMode.mobile && !cursorMode) return Experience.mobile;
    return null;
  }

  Future<void> markInstalled() async {
    installedAt = DateTime.now().toIso8601String();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kInstalledAt, installedAt!);
  }
}
