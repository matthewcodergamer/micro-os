import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_scope.dart';
import '../core/ai_agents.dart';
import '../core/desktop_input.dart';
import '../core/linux_apps.dart';
import '../core/misty_binding.dart';
import '../core/opencode_themes.dart';
import '../core/shell_mode.dart';
import '../core/terminal_profiles.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../models/window_state.dart';
import '../services/file_ops.dart';
import '../services/image_clipboard.dart';
import '../services/opencode_pack.dart';
import '../services/settings_store.dart';
import '../state/desktop_state.dart';
import '../web/web_apps.dart';
import 'app_switcher.dart';
import 'apps/calculator_app.dart';
import 'apps/desktop_session_app.dart';
import 'apps/files_app.dart';
import 'apps/notes_app.dart';
import 'apps/settings_app.dart';
import 'apps/terminal_app.dart';
import 'apps/weather_app.dart';
import 'control_center.dart';
import 'dock.dart';
import 'experience_chooser.dart';
import 'glass.dart';
import 'home_screen.dart';
import 'install_screen.dart';
import 'login_screen.dart';
import 'mac_menu.dart';
import 'mobile_status_bar.dart';
import 'spotlight.dart';
import 'status_bar.dart';
import 'taskbar.dart';
import 'wallpaper.dart';
import 'window_frame.dart';

/// Height of the strip that holds the home-indicator pill when the Dock
/// is tucked away.
const double _kIndicatorBand = 16;

/// The desktop: wallpaper, home layer (widgets, folders or the mobile home
/// screen), window layer, menu bar, Dock, Spotlight, Launchpad, Control
/// Center, the first-run experience chooser and the login window.
class DesktopScreen extends StatefulWidget {
  const DesktopScreen({super.key});

  @override
  State<DesktopScreen> createState() => _DesktopScreenState();
}

class _DesktopScreenState extends State<DesktopScreen>
    with WidgetsBindingObserver {
  Size _lastArea = Size.zero;
  double _lastTop = -1;
  double _lastBottom = -1;
  double _lastInset = -1;

  bool _spotlight = false;
  bool _launchpad = false;
  bool _control = false;
  bool _switcher = false;

  // Dock auto-hide
  bool _dockRevealed = false;
  Timer? _dockTimer;

  // The Android keyboard reports a new inset on every animation frame. Sync
  // the desktop once the keyboard has settled; resizing windows on every frame
  // makes the terminal reflow and repaint in a visible flicker loop.
  double _keyboardInset = 0;
  double _rawKeyboardInset = 0;
  Timer? _keyboardTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onShortcut);
  }

  /// Window shortcuts for a real (Bluetooth or USB) keyboard in Desktop mode:
  /// the Command key as on a Mac, or Ctrl+Alt where Android keeps the
  /// Command key (Alt+Tab, Command+Space) for itself.
  bool _onShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final scope = AppScope.of(context);
    final desktop = scope.desktop;
    if (desktop.locked || !scope.runtime.isReady || desktop.mobileMode) return false;
    final keys = HardwareKeyboard.instance;
    final command = keys.isMetaPressed || (keys.isControlPressed && keys.isAltPressed);
    final screen = MediaQuery.sizeOf(context);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.tab && (keys.isAltPressed || keys.isMetaPressed)) {
      desktop.cycleWindows(backwards: keys.isShiftPressed);
      return true;
    }
    if (key == LogicalKeyboardKey.escape && (_switcher || _spotlight || _launchpad || _control)) {
      setState(() => _switcher = false);
      _closeOverlays();
      return true;
    }
    if (!command) return false;
    if (key == LogicalKeyboardKey.arrowLeft) {
      desktop.tileFocused(SnapZone.left, screen);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      desktop.tileFocused(SnapZone.right, screen);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      desktop.tileFocused(SnapZone.maximize, screen);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      desktop.tileFocused(null, screen);
    } else if (key == LogicalKeyboardKey.keyD) {
      desktop.toggleShowDesktop();
    } else if (key == LogicalKeyboardKey.keyM) {
      final window = desktop.focused;
      if (window != null) desktop.minimize(window.id);
    } else if (key == LogicalKeyboardKey.keyW || key == LogicalKeyboardKey.keyQ) {
      final window = desktop.focused;
      if (window != null) desktop.close(window.id);
    } else if (key == LogicalKeyboardKey.keyE) {
      setState(() => _switcher = !_switcher);
    } else if (key == LogicalKeyboardKey.space) {
      setState(() {
        _spotlight = !_spotlight;
        _launchpad = false;
        _control = false;
      });
    } else if (key == LogicalKeyboardKey.keyT) {
      _openApp(AppId.terminal, newWindow: true);
    } else {
      return false;
    }
    return true;
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    final raw = view.viewInsets.bottom / view.devicePixelRatio * MistyBinding.uiScale;
    if ((raw - _rawKeyboardInset).abs() <= 0.5) return;
    _rawKeyboardInset = raw;
    _keyboardTimer?.cancel();
    _keyboardTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      if ((_rawKeyboardInset - _keyboardInset).abs() <= 0.5) return;
      setState(() => _keyboardInset = _rawKeyboardInset);
      // The IME interrupts immersive mode on some Android versions and the
      // navigation bar stays visible afterwards, leaving a second bar above
      // Misty's home indicator. Put the shell back to full screen when the
      // keyboard closes.
      if (_rawKeyboardInset == 0) _applySystemBars();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android drops immersive mode when the app goes to the background or the
    // keyboard opens. Re-apply it on return so the system navigation bar does
    // not sit in the middle of the Misty shell.
    if (state == AppLifecycleState.resumed) _applySystemBars();
  }

  void _applySystemBars() {
    if (!mounted) return;
    final settings = AppScope.of(context).settings;
    unawaited(SystemChrome.setEnabledSystemUIMode(
      settings.systemBarsVisible
          ? SystemUiMode.edgeToEdge
          : SystemUiMode.immersiveSticky,
    ));
  }

  void _revealDock() {
    _dockTimer?.cancel();
    if (!_dockRevealed) setState(() => _dockRevealed = true);
    // Keep the Dock up long enough to read it and pick an app. Interacting
    // with the Dock calls this again, so the timer restarts on every touch.
    _dockTimer = Timer(const Duration(seconds: 6), _hideDock);
  }

  void _hideDock() {
    _dockTimer?.cancel();
    if (mounted && _dockRevealed) setState(() => _dockRevealed = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onShortcut);
    _dockTimer?.cancel();
    _keyboardTimer?.cancel();
    super.dispose();
  }

  EdgeInsets _insets(BuildContext context) {
    final vp = MediaQuery.viewPaddingOf(context);
    final p = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(
      math.max(vp.left, p.left),
      math.max(vp.top, p.top),
      math.max(vp.right, p.right),
      math.max(vp.bottom, p.bottom),
    );
  }

  void _closeOverlays() {
    if (_spotlight || _launchpad || _control) {
      setState(() {
        _spotlight = false;
        _launchpad = false;
        _control = false;
      });
    }
  }

  void _openApp(AppId app, {List<String>? args, bool newWindow = false}) {
    final scope = AppScope.of(context);
    _closeOverlays();
    _hideDock();
    scope.desktop.open(
      app,
      screen: MediaQuery.sizeOf(context),
      // A coding agent is a Terminal window running that agent (installed
      // on first open), exactly as it runs in Terminal on a Mac.
      args: args ?? (app.isAgent ? _agentArgv(app, scope) : null),
      newWindow: newWindow,
    );
  }

  /// The command a coding-agent window starts: the agent itself when it is
  /// installed, otherwise its installer followed by the agent.
  List<String>? _agentArgv(AppId app, AppScope scope) {
    final agent = aiAgentById(app.name);
    if (agent == null) return null;
    String? rootfs;
    if (scope.runtime.isReady) {
      try {
        rootfs = scope.runtime.rootfsPath;
      } catch (_) {}
    }
    final installed = rootfs != null && agent.isInstalledIn(rootfs);
    return installed ? agent.sessionArgv('/root') : agent.installArgv('/root');
  }

  /// The Terminal and the agents use light window chrome around the white
  /// macOS Basic profile.
  bool _lightWindow(ManagedWindow? window, SettingsStore settings) {
    if (window == null || !window.app.isTerminal) return false;
    // OpenCode's window takes the OpenCode theme's colours (White, Graphite...).
    if (window.app == AppId.opencode) {
      final choice = openCodeThemeChoice(settings.openCodeTheme);
      if (!choice.followsTerminal) return choice.background.computeLuminance() > 0.5;
    }
    return profileById(settings.terminalProfile).isLight;
  }

  void _openFolder(String path) {
    _openApp(AppId.files, args: <String>[path], newWindow: true);
  }

  /// Opens the native X11 desktop and starts a real Linux program inside it.
  ///
  /// Launchpad shows the program's own artwork, so tapping Blender or Chrome
  /// must not fall back to a Flutter placeholder. The desktop window is brought
  /// up first; the process then maps its own X11 window on the shared display.
  void _launchLinux(LinuxApp app) {
    final scope = AppScope.of(context);
    // Truthful launching: a program the image does not have would only give
    // an empty window. Say so and offer to install it instead.
    if (!kIsWeb && scope.runtime.isReady && !isLinuxAppInstalled(app, scope.runtime.hostPathForGuest)) {
      unawaited(_offerInstall(app, scope));
      return;
    }
    // The window is the app: titled with its name and showing its icon while
    // it starts (DesktopSessionApp reads the app from these args).
    _openApp(AppId.desktop, args: <String>['linux-app', app.id]);
    final window = scope.desktop.windowFor(AppId.desktop);
    if (window != null) scope.desktop.setTitle(window.id, app.title);
    unawaited(
      scope.runtime.launchLinuxApp(app).catchError((Object error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${app.title} could not start: $error')),
        );
      }),
    );
  }

  Future<void> _offerInstall(LinuxApp app, AppScope scope) async {
    final package = aptPackageFor(app);
    final install = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${app.title} is not installed'),
        content: Text(
          'Misty\'s Linux image does not have ${app.title} yet. Install it now? '
          'It downloads the "$package" package with apt in a Terminal window.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Install')),
        ],
      ),
    );
    if (install != true || !mounted) return;
    scope.desktop.open(
      AppId.terminal,
      screen: MediaQuery.sizeOf(context),
      newWindow: true,
      args: <String>[
        '/bin/bash',
        '-lc',
        'echo "Installing ${app.title} ($package)..."; apt-get update && apt-get install -y $package '
            '&& echo && echo "${app.title} is installed: open it again from Launchpad."; exec bash -l',
      ],
    );
  }

  /// Right-click (or long-press) on the empty desktop.
  Future<void> _desktopMenu(Offset position, SettingsStore settings) async {
    final mobile = AppScope.of(context).desktop.mobileMode;
    final choice = await showMacMenu<String>(context, position, <MacMenuItem<String>>[
      if (!mobile) const MacMenuItem('New Folder', 'folder'),
      const MacMenuItem('New Note', 'note'),
      const MacMenuItem('Paste Image', 'paste-image'),
      const MacMenuItem.divider(),
      const MacMenuItem('Open Terminal', 'terminal'),
      const MacMenuItem('Open Finder', 'files'),
      if (!mobile) ...[
        const MacMenuItem.divider(),
        const MacMenuItem('Clean Up Icons', 'clean-up'),
        const MacMenuItem('Show All Windows', 'overview'),
      ],
      const MacMenuItem.divider(),
      const MacMenuItem('Change Wallpaper…', 'wallpaper'),
      const MacMenuItem('System Settings…', 'settings'),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'terminal':
        _openApp(AppId.terminal, newWindow: true);
      case 'paste-image':
        await _pasteImageOnDesktop();
      case 'files':
        _openApp(AppId.files, newWindow: true);
      case 'note':
        _openApp(AppId.notes);
      case 'wallpaper':
        await _pickWallpaper(context, settings);
      case 'folder':
        final runtime = AppScope.of(context).runtime;
        try {
          await FileOps.newFolder(runtime, '/root/Desktop');
        } catch (error) {
          _snack('$error'.replaceFirst('Bad state: ', ''));
        }
      case 'clean-up':
        await settings.cleanUpDesktop();
      case 'overview':
        setState(() => _switcher = true);
      case 'settings':
        _openApp(AppId.settings);
    }
  }

  /// Drops a picture copied from any Android app into ~/Desktop, where Files
  /// and the Linux desktop both show it.
  Future<void> _pasteImageOnDesktop() async {
    if (!await ImageClipboard.hasImage()) {
      _snack('No image on the clipboard. Copy a picture first.');
      return;
    }
    final scope = AppScope.of(context);
    final name = ImageClipboard.fileName();
    final guest = await ImageClipboard.uniqueGuestPath(
      scope.runtime.hostPathForGuest,
      '/root/Desktop',
      name,
    );
    final host = scope.runtime.hostPathForGuest(guest);
    if (host == null || !await ImageClipboard.saveTo(host)) {
      _snack('Couldn’t paste the picture. Allow Misty OS to manage all files.');
      return;
    }
    if (!mounted) return;
    FileOps.revision.value++;
    if (scope.desktop.mobileMode) _openFolder('/root/Desktop');
    _snack('Pasted ${guest.split('/').last} on the Desktop');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final desktop = scope.desktop;
    final runtime = scope.runtime;
    final settings = scope.settings;
    final stats = scope.stats;

    return ListenableBuilder(
      listenable: Listenable.merge([desktop, runtime, settings]),
      builder: (context, _) {
        // Smart Mode is on by default: install or refresh it once per launch
        // as soon as Linux is ready (it runs once; later builds skip it).
        if (!kIsWeb && runtime.isReady && settings.openCodeSmartMode) {
          unawaited(OpenCodePack.refresh(runtime));
        }
        final insets = _insets(context);
        final media = MediaQuery.of(context);
        final size = media.size;
        final keyboard = _keyboardInset;

        final mobile = resolveMobileShell(settings.shellMode, size);
        // Mobile gets an iPhone-style status bar, Desktop the macOS menu bar.
        // The taskbar layout has no menu bar: its bar is at the bottom.
        final taskbar = !mobile && settings.desktopLayout == DesktopLayout.taskbar;
        final top = insets.top + (mobile ? kMobileStatusBarHeight : (taskbar ? 0 : kMenuBarHeight));
        // Keep the Dock above Android's mandatory system-gesture strip. This
        // avoids placing interactive controls directly under Home/Back swipes.
        final gestureBottom = media.systemGestureInsets.bottom;
        final dockBottom = math.max(insets.bottom, gestureBottom);
        final dockMetrics = DockMetrics.of(size);
        // A landscape phone is ~400dp tall: in Automatic mode the Desktop
        // experience cannot spare ~80dp for a reserved Dock there, so it
        // tucks away over windows and slides up on demand instead.
        final dockAutoHides = settings.dockVisibilityMode.shouldAutoHide(
              desktopMode: !mobile,
            ) ||
            (settings.dockVisibilityMode == DockVisibilityMode.automatic &&
                size.height < 480);
        final focusedWindow = desktop.focused;
        final onHome = focusedWindow == null;
        final fullScreenApp =
            focusedWindow?.maximized == true || focusedWindow?.pinned == true;
        final alwaysVisibleDock =
            settings.dockVisibilityMode == DockVisibilityMode.alwaysVisible;
        // On the home screen the Dock is always there, like a phone's. Over a
        // full-screen app it tucks away (swipe up to reveal) unless the user
        // asked for an always-visible Dock; Auto-hide hides it everywhere.
        final hideDock = !_dockRevealed &&
            ((fullScreenApp && !alwaysVisibleDock) ||
                (!onHome && dockAutoHides) ||
                settings.dockVisibilityMode == DockVisibilityMode.autoHide);
        // A visible desktop Dock reserves space so windows never sit
        // underneath it. Full-screen and mobile apps own the whole screen.
        final reserveForDock = !mobile && !taskbar && !fullScreenApp && !dockAutoHides;
        // Without a reserved Dock, the slim home-indicator pill gets a band
        // of its own above the gesture strip, so it never sits on an app's
        // bottom controls (the terminal key row, Calculator's 0 key).
        final bottomReserve = taskbar
            ? kTaskbarHeight
            : reserveForDock
                ? dockMetrics.reserved
                : _kIndicatorBand;
        final bottom = math.max(0.0, dockBottom + bottomReserve);

        // Sync geometry
        final area = Size(size.width, size.height);
        if (area != _lastArea ||
            top != _lastTop ||
            bottom != _lastBottom ||
            keyboard != _lastInset ||
            settings.shellMode != desktop.shellMode) {
          _lastArea = area;
          _lastTop = top;
          _lastBottom = bottom;
          _lastInset = keyboard;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              desktop.syncToScreen(
                area,
                topReserve: top,
                bottomReserve: bottom,
                bottomInset: keyboard,
                shellMode: settings.shellMode,
              );
            }
          });
        }

        final snapZone = desktop.snapZone;
        final unlocked = runtime.isReady && !desktop.locked;
        final wallpaper = wallpaperById(settings.wallpaper);
        // The home indicator: on Mobile it sits under the app in front and a
        // tap or swipe up goes home, like an iPhone; on Desktop it stands in
        // for a tucked-away Dock and slides it back up.
        final showIndicator = mobile ? !onHome : hideDock && !taskbar;
        final VoidCallback indicatorAction = mobile ? desktop.goHome : _revealDock;

        return WallpaperGlassScope(
          wallpaper: wallpaper,
          child: Stack(
          fit: StackFit.expand,
          children: [
            // Every layer of this Stack carries a key. Without them, opening
            // an app inserted a window and the home-indicator pill, Flutter
            // matched the unkeyed layers by position, and the menu bar and
            // Dock were torn down and rebuilt (losing the Dock's animation
            // state) on every focus change.
            //
            // Wallpaper always edge-to-edge
            RepaintBoundary(
              key: const ValueKey<String>('wallpaper'),
              child: Wallpaper(wallpaper: wallpaper),
            ),

            // Home layer: desktop widgets and folders, or the mobile home
            // screen. Right-click / long-press opens the desktop menu.
            if (unlocked)
              Positioned.fill(
                key: const ValueKey<String>('home'),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onSecondaryTapUp: (d) => _desktopMenu(d.globalPosition, settings),
                  onLongPressStart: (d) => _desktopMenu(d.globalPosition, settings),
                  child: Offstage(
                    // A phone app covers the home screen: do not draw it.
                    offstage: mobile && !onHome,
                    child: RepaintBoundary(
                    child: HomeLayer(
                      mobile: mobile,
                      topInset: top,
                      // The mobile home screen carries its own glass Dock.
                      bottomInset: mobile ? dockBottom : dockBottom + (taskbar ? kTaskbarHeight : dockMetrics.reserved),
                      stats: stats,
                      runtime: runtime,
                      onOpenApp: _openApp,
                      onOpenLinux: _launchLinux,
                      onOpenFolder: _openFolder,
                      onLaunchpad: () => setState(() => _launchpad = true),
                      onSpotlight: () => setState(() {
                        _spotlight = true;
                        _launchpad = false;
                        _control = false;
                      }),
                      onControlCenter: () => setState(() {
                        _control = true;
                        _spotlight = false;
                        _launchpad = false;
                      }),
                    ),
                  ),
                  ),
                ),
              ),

            // Mobile: the wallpaper goes out of focus behind the window in
            // front, so its margins read as depth.
            if (unlocked && mobile && !onHome)
              const Positioned.fill(
                key: ValueKey<String>('window-backdrop'),
                child: IgnorePointer(
                  child: RepaintBoundary(child: FrostedWallpaper(tint: Color(0x40000000), child: SizedBox.expand())),
                ),
              ),

            // Edge-snap preview while a window is dragged to a screen edge.
            if (snapZone != null)
              Positioned.fromRect(
                key: const ValueKey<String>('snap-preview'),
                rect: desktop.snapRect(snapZone, area).deflate(6),
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                    ),
                  ),
                ),
              ),

            // Windows stay mounted while the screen is locked so terminal and
            // Linux sessions survive locking/unlocking, exactly like macOS.
            // WindowFrame returns an AnimatedPositioned, which must stay a
            // direct child of this Stack: wrapping it in any other widget
            // (e.g. RepaintBoundary) breaks StackParentData.
            //
            // Every window is keyed by its id. Without a key, raising a
            // window reordered the Stack and Flutter handed one window's
            // element to another: the terminal behind a newly focused Finder
            // was destroyed and restarted, killing its shell and OpenCode
            // session. Minimized windows also stay mounted (offstage) so a
            // minimized terminal keeps running.
            if (runtime.isReady)
              for (final window in desktop.ordered)
                WindowFrame(
                  key: ValueKey<int>(window.id),
                  window: window,
                  desktop: desktop,
                  screen: size,
                  mobile: mobile,
                  light: _lightWindow(window, settings),
                  child: _contentFor(window, scope, mobile: mobile),
                ),

            if (unlocked) ...[
              // Menu bar (Desktop) or status bar (Mobile)
              if (!taskbar)
              Positioned(
                key: const ValueKey<String>('menu-bar'),
                top: 0,
                left: 0,
                right: 0,
                child: mobile
                    ? MobileStatusBar(
                        height: top,
                        topInset: insets.top,
                        onControlCenter: () => setState(() {
                          _control = true;
                          _spotlight = false;
                          _launchpad = false;
                        }),
                      )
                    : StatusBar(
                  height: top,
                  onOpenApp: _openApp,
                  onSpotlight: () => setState(() {
                    _spotlight = true;
                    _launchpad = false;
                    _control = false;
                  }),
                  onLaunchpad: () => setState(() {
                    _launchpad = true;
                    _spotlight = false;
                    _control = false;
                  }),
                  onControlCenter: () => setState(() {
                    _control = true;
                    _spotlight = false;
                    _launchpad = false;
                  }),
                  onLock: desktop.lock,
                ),
              ),
              // The macOS Dock belongs to the Desktop experience; the mobile
              // home screen has its own.
              if (taskbar)
                Positioned(
                  key: const ValueKey<String>('taskbar'),
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Taskbar(
                    bottomInset: dockBottom,
                    startOpen: _launchpad,
                    onStart: () => setState(() {
                      _launchpad = !_launchpad;
                      _spotlight = false;
                      _control = false;
                    }),
                    onSearch: () => setState(() {
                      _spotlight = !_spotlight;
                      _launchpad = false;
                      _control = false;
                    }),
                    onControlCenter: () => setState(() {
                      _control = !_control;
                      _spotlight = false;
                      _launchpad = false;
                    }),
                    onOpen: _openApp,
                  ),
                )
              else if (!mobile)
                Positioned(
                  key: const ValueKey<String>('dock'),
                  left: 0,
                  right: 0,
                  bottom: dockBottom,
                  child: Dock(
                    visible: !hideDock,
                    onInteraction: _revealDock,
                    onLaunchpad: () => setState(() => _launchpad = true),
                    onOpen: (app) => _openApp(app),
                    onOpenFolder: _openFolder,
                  ),
                ),
              if (showIndicator)
                Positioned(
                  key: const ValueKey<String>('home-indicator'),
                  left: size.width * 0.25,
                  right: size.width * 0.25,
                  // The target spans the pill's band and the gesture strip
                  // below it (taps there still reach the app).
                  bottom: 0,
                  height: dockBottom + _kIndicatorBand,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: indicatorAction,
                    // Touch and hold on Mobile: the iPhone app switcher.
                    onLongPress: mobile
                        ? () {
                            HapticFeedback.mediumImpact();
                            setState(() => _switcher = true);
                          }
                        : null,
                    onVerticalDragUpdate: (d) {
                      if (d.delta.dy < -3) indicatorAction();
                    },
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        width: mobile ? 120 : 54,
                        height: 5,
                        margin: const EdgeInsets.only(top: (_kIndicatorBand - 5) / 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: mobile ? 0.7 : 0.42),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_spotlight)
                _animateOverlay(
                  'spotlight',
                  SpotlightOverlay(
                    topPadding: top,
                    onClose: () => setState(() => _spotlight = false),
                    onOpen: (app) => _openApp(app),
                    onOpenLinux: (app) {
                      setState(() => _spotlight = false);
                      _launchLinux(app);
                    },
                  ),
                ),
              if (_launchpad && taskbar)
                Positioned(
                  key: const ValueKey<String>('start-menu'),
                  left: 0,
                  right: 0,
                  top: 0,
                  // The taskbar stays usable under the open menu.
                  bottom: dockBottom + kTaskbarHeight,
                  child: StartMenu(
                    top: insets.top,
                    bottom: 0,
                    onClose: () => setState(() => _launchpad = false),
                    onOpen: _openApp,
                    onOpenLinux: (app) {
                      setState(() => _launchpad = false);
                      _launchLinux(app);
                    },
                    onOpenFolder: _openFolder,
                    onLock: () {
                      setState(() => _launchpad = false);
                      desktop.lock();
                    },
                  ),
                )
              else if (_launchpad)
                _animateOverlay(
                  'launchpad',
                  LaunchpadOverlay(
                    topPadding: top,
                    onClose: () => setState(() => _launchpad = false),
                    onOpen: (app) => _openApp(app),
                    onOpenLinux: (app) {
                      setState(() => _launchpad = false);
                      _launchLinux(app);
                    },
                  ),
                ),
              if (_switcher)
                _animateOverlay(
                  'app-switcher',
                  AppSwitcherOverlay(
                    desktop: desktop,
                    onDismiss: () => setState(() => _switcher = false),
                  ),
                ),
              if (_control)
                _animateOverlay(
                  'control-center',
                  ControlCenterOverlay(
                    topPadding: top,
                    fromBottom: taskbar ? dockBottom + kTaskbarHeight : null,
                    mobile: mobile,
                    onClose: () => setState(() => _control = false),
                    onShowWindows: () => setState(() {
                      _control = false;
                      _switcher = true;
                    }),
                    runtime: runtime,
                    stats: stats,
                    settings: settings,
                    onOpenDesktop: () => _openApp(AppId.desktop),
                    onOpenSettings: () => _openApp(AppId.settings),
                    onLock: () {
                      setState(() => _control = false);
                      desktop.lock();
                    },
                  ),
                ),
              // First run: Desktop or Mobile?
              if (!settings.experienceChosen)
                Positioned.fill(
                  key: const ValueKey<String>('experience-chooser'),
                  child: ExperienceChooser(
                    onChoose: (experience) => settings.applyExperience(experience),
                  ),
                ),
            ],
            // The installer fades away as soon as the rootfs is ready. The
            // login screen or desktop is already mounted underneath it.
            Positioned.fill(
              key: const ValueKey<String>('installer-layer'),
              child: IgnorePointer(
                ignoring: unlocked,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  reverseDuration: const Duration(milliseconds: 420),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: !runtime.isReady
                      ? const InstallScreen(key: ValueKey('installer'))
                      : desktop.locked
                          ? LoginScreen(
                              key: const ValueKey('login'),
                              settings: settings,
                              onUnlock: desktop.unlock,
                              mobile: desktop.mobileMode,
                              // A browser cannot reach the flash, and the
                              // camera is one swipe away on the phone itself.
                              shortcuts: kIsWeb
                                  ? [
                                      LockShortcut(
                                        icon: Icons.terminal_rounded,
                                        label: 'Terminal',
                                        unlocks: true,
                                        onTap: () => _openApp(AppId.terminal),
                                      ),
                                      LockShortcut(
                                        icon: CupertinoIcons.square_pencil,
                                        label: 'Notes',
                                        unlocks: true,
                                        onTap: () => _openApp(AppId.notes),
                                      ),
                                    ]
                                  : null,
                            )
                          : const SizedBox.expand(key: ValueKey('desktop-ready')),
                ),
              ),
            ),
          ],
          ),
        );
      },
    );
  }

  /// Wallpaper picker. The choice is persisted by [SettingsStore] and
  /// re-applied on next launch.
  Future<void> _pickWallpaper(
    BuildContext context,
    SettingsStore settings,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xF21C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Wallpaper',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap a wallpaper to apply it to the desktop.',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 190,
                child: Row(
                  children: [
                    for (var i = 0; i < kWallpapers.length; i++) ...[
                      Expanded(
                        child: WallpaperThumbnail(
                          wallpaper: kWallpapers[i],
                          selected: settings.wallpaper == kWallpapers[i].id,
                          onTap: () {
                            settings.setWallpaper(kWallpapers[i].id);
                            Navigator.of(sheetContext).pop();
                          },
                        ),
                      ),
                      if (i != kWallpapers.length - 1)
                        const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _animateOverlay(String id, Widget child) {
    return TweenAnimationBuilder<double>(
      key: ValueKey<String>(id),
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, -10 * (1 - value)),
          child: child,
        ),
      ),
      child: child,
    );
  }

  Widget _contentFor(ManagedWindow window, AppScope scope, {required bool mobile}) {
    if (kIsWeb) {
      // The browser edition has no Ubuntu. OpenCode and Claude Code run in
      // the tab's real x86-64 Linux (the Terminal below boots it); the other
      // agents and the Linux desktop say plainly that they need the app.
      switch (window.app) {
        case AppId.codex:
        case AppId.gemini:
          return LinuxOnlyApp(app: window.app);
        case AppId.desktop:
          final args = window.args;
          LinuxApp? linuxApp;
          if (args != null && args.length >= 2 && args.first == 'linux-app') {
            for (final candidate in kLinuxApps) {
              if (candidate.id == args[1]) linuxApp = candidate;
            }
          }
          return LinuxOnlyApp(app: AppId.desktop, linuxApp: linuxApp);
        case AppId.browser:
          return const WebBrowserApp();
        default:
          break;
      }
    }
    switch (window.app) {
      case AppId.terminal:
      case AppId.opencode:
      case AppId.claude:
      case AppId.codex:
      case AppId.gemini:
        final agent = window.app.isAgent ? aiAgentById(window.app.name) : null;
        return TerminalTabsApp(
          runtime: scope.runtime,
          argv: window.args ??
              (window.app.isAgent ? _agentArgv(window.app, scope) : null),
          settings: scope.settings,
          // Like Terminal.app: no tab bar until a second tab is opened, and a
          // login shell titled "-bash".
          hideSingleTab: true,
          // A coding agent's window is just the app; its accessory keys
          // (Esc, Tab, arrows) come up with the keyboard.
          keysOnlyWithKeyboard: !mobile || window.app.isAgent,
          openCodeCanvas: window.app == AppId.opencode,
          // In a phone's browser the agent runs in an emulated computer: far
          // too slow to type in letter by letter.
          composer: kIsWeb && mobile ? agent?.name : null,
          tabTitle: agent?.command ?? '-bash',
          // A coding agent's window is that app ("Claude Code"), not a
          // Terminal session title ("root — claude — 46×20").
          onTitle: (t) => scope.desktop.setTitle(window.id, agent?.name ?? t),
        );
      case AppId.desktop:
        final args = window.args;
        LinuxApp? linuxApp;
        if (args != null && args.length >= 2 && args.first == 'linux-app') {
          for (final candidate in kLinuxApps) {
            if (candidate.id == args[1]) linuxApp = candidate;
          }
        }
        return DesktopSessionApp(runtime: scope.runtime, app: linuxApp);
      case AppId.browser:
        return DesktopSessionApp(
          runtime: scope.runtime,
          launchBrowser: true,
          singleProcess: scope.settings.singleProcessBrowser,
        );
      case AppId.files:
        return FilesApp(
          runtime: scope.runtime,
          initialPath: window.args?.isNotEmpty == true ? window.args!.first : null,
          onOpenTerminal: (args) => scope.desktop.open(
            AppId.terminal,
            screen: MediaQuery.sizeOf(context),
            args: args,
            newWindow: true,
          ),
        );
      case AppId.settings:
        return SettingsApp(runtime: scope.runtime);
      case AppId.calculator:
        return const CalculatorApp();
      case AppId.notes:
        return NotesApp(runtime: scope.runtime);
      case AppId.weather:
        return const WeatherApp();
    }
  }
}
