import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'app_scope.dart';
import 'core/desktop_cursor.dart';
import 'core/display_scale.dart';
import 'core/misty_binding.dart';
import 'core/shell_mode.dart';
import 'core/theme.dart';
import 'models/window_state.dart';
import 'platform/web_boot.dart';
import 'services/github_auth.dart';
import 'services/linux_runtime.dart';
import 'services/settings_store.dart';
import 'services/system_stats.dart';
import 'state/desktop_state.dart';
import 'ui/desktop_cursor_overlay.dart';
import 'ui/desktop_screen.dart';

bool _appStarted = false;

Future<void> main() async {
  // Misty's binding lets the Desktop-mode trackpad turn touches into a mouse.
  MistyBinding.ensureInitialized();
  // Misty has no URL routes. Without this, Flutter web reads the URL hash as
  // a page route, so an in-page link like #open=notes threw a null error.
  if (kIsWeb) setUrlStrategy(null);

  // Render actionable build errors instead of leaving app windows blank.
  FlutterError.onError = FlutterError.presentError;
  PlatformDispatcher.instance.onError = (error, stack) {
    FlutterError.reportError(FlutterErrorDetails(
      exception: error,
      stack: stack,
      library: 'Misty OS',
      context: ErrorDescription('while handling an uncaught asynchronous error'),
    ));
    return true;
  };
  ErrorWidget.builder = (details) => Material(
    color: const Color(0xFF24191D),
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(CupertinoIcons.exclamationmark_circle, color: Color(0xFFFF6961), size: 30),
              const SizedBox(height: 12),
              const Text('This window ran into a problem',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                kDebugMode ? details.exceptionAsString() : 'The app could not display this screen. Close and reopen it, or try again.',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              if (kDebugMode) ...[
                const SizedBox(height: 10),
                Text(details.stack?.toString() ?? 'No stack trace available.',
                  style: const TextStyle(color: Colors.white54, fontSize: 10, fontFamily: 'monospace')),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  final future = runZonedGuarded(_startMistyOS, _handleUncaughtError);
  if (future != null) await future;
}

void _handleUncaughtError(Object error, StackTrace stack) {
  FlutterError.reportError(FlutterErrorDetails(
    exception: error,
    stack: stack,
    library: 'Misty OS',
    context: ErrorDescription('while starting or running Misty OS'),
  ));
  if (_appStarted) return;
  _appStarted = true;
  runApp(_StartupErrorApp(
    error: error,
    onRetry: () {
      _appStarted = false;
      runZonedGuarded(_startMistyOS, _handleUncaughtError);
    },
  ));
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Misty OS',
      debugShowCheckedModeBanner: false,
      theme: buildMicroTheme(),
      home: Scaffold(
        backgroundColor: const Color(0xFF0F131B),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.arrow_counterclockwise,
                      color: Color(0xFFFFB86B), size: 36),
                  const SizedBox(height: 14),
                  const Text(
                    'Misty OS could not finish starting',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    error.toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.tonal(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Flutter keeps up to 100 MB of decoded images that are no longer on
/// screen. On phones with 4 GB of RAM or less (Android itself uses about
/// half), cap that cache so Chromium, Blender and the agents keep the room.
/// Images on screen are never evicted, so nothing looks different.
void _tuneImageCacheForRam() {
  try {
    final line = File('/proc/meminfo')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('MemTotal:'), orElse: () => '');
    final kb = int.tryParse(RegExp(r'(\d+)').firstMatch(line)?.group(1) ?? '') ?? 0;
    if (kb > 0 && kb <= 4400000) {
      PaintingBinding.instance.imageCache
        ..maximumSizeBytes = 48 << 20
        ..maximumSize = 300;
    }
  } catch (_) {}
}

/// The browser edition (Safari on iPhone, any desktop browser): Misty's
/// shell and native apps over a file system saved in the browser, without
/// Ubuntu. iOS Safari gives a tab roughly a gigabyte before it reloads it,
/// so decoded images are kept on a short leash.
Future<void> _startWeb() async {
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 24 << 20
    ..maximumSize = 160;
  final runtime = await createWebRuntime();
  final stats = SystemStats();
  final auth = GithubAuth();
  final settings = SettingsStore();
  await settings.load();
  unawaited(stats.start().catchError((Object _) {}));
  _appStarted = true;
  runApp(
    MistyOSApp(
      runtime: runtime,
      stats: stats,
      auth: auth,
      settings: settings,
    ),
  );
}

Future<void> _startMistyOS() async {
  if (kIsWeb) return _startWeb();
  _tuneImageCacheForRam();
  // A desktop should own the whole screen, including the gesture areas.
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.black,
    ),
  );

  final runtime = LinuxRuntime();
  final stats = SystemStats();
  final auth = GithubAuth();
  final settings = SettingsStore();

  await settings.load();
  await SystemChrome.setEnabledSystemUIMode(
    settings.systemBarsVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
  );
  await runtime.init();
  final githubToken = await auth.readToken();
  final githubLogin = await auth.readLogin();
  final huggingFaceToken = await auth.readHuggingFaceToken();
  runtime.setGithubToken(githubToken);
  runtime.setHuggingFaceToken(huggingFaceToken);
  if (githubToken != null && githubLogin != null && runtime.isReady) {
    await runtime.applyGitCredentials(githubToken, githubLogin);
  }
  unawaited(stats.start());

  _appStarted = true;
  runApp(
    MistyOSApp(
      runtime: runtime,
      stats: stats,
      auth: auth,
      settings: settings,
    ),
  );
}

class MistyOSApp extends StatefulWidget {
  const MistyOSApp({
    super.key,
    required this.runtime,
    required this.stats,
    required this.auth,
    required this.settings,
  });

  final LinuxRuntime runtime;
  final SystemStats stats;
  final GithubAuth auth;
  final SettingsStore settings;

  @override
  State<MistyOSApp> createState() => _MistyOSAppState();
}

class _MistyOSAppState extends State<MistyOSApp> with WidgetsBindingObserver {
  late final DesktopState _desktop;
  final DesktopCursor _cursor = DesktopCursor();
  TouchpadEngine? _touchpad;

  @override
  void initState() {
    super.initState();
    _desktop = DesktopState(widget.runtime);
    widget.settings.addListener(_syncPointer);
    widget.settings.addListener(_syncDisplay);
    WidgetsBinding.instance.addObserver(this);
    _syncPointer();
    _syncDisplay();
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openFromLink());
      onOpenLink(_openApp);
    }
  }

  /// Browser edition deep links: `?open=notes` (or files, terminal, weather,
  /// calculator, settings, browser...) unlocks and opens that app, so a link
  /// or a home-screen bookmark can go straight to it.
  void _openFromLink() {
    final name = Uri.base.queryParameters['open'];
    if (name == null || name.isEmpty) return;
    _openApp(name);
  }

  /// Unlocks and opens the app called [name] (an [AppId] name).
  void _openApp(String name) {
    if (!mounted) return;
    AppId? app;
    for (final candidate in AppId.values) {
      if (candidate.name == name) app = candidate;
    }
    if (app == null) return;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final screen = view.physicalSize / view.devicePixelRatio * MistyBinding.uiScale;
    _desktop.unlock();
    _desktop.open(app, screen: screen);
  }

  @override
  void didChangeMetrics() => _syncDisplay();

  bool? _landscapeOnly;

  /// The Desktop experience on a phone is a landscape desktop laid out at
  /// laptop size; everything else follows the device.
  void _syncDisplay() {
    if (!mounted) return;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final shortest = view.physicalSize.shortestSide / view.devicePixelRatio;
    if (shortest <= 0) return;
    final settings = widget.settings;
    final scale = desktopUiScale(
      mode: settings.shellMode,
      shortestSide: shortest,
      density: settings.desktopDensity,
    );
    if (MistyBinding.isActive && (scale - MistyBinding.uiScale).abs() > 0.001) {
      // Not while a frame is being laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        MistyBinding.uiScale = scale;
        setState(() {});
      });
      WidgetsBinding.instance.scheduleFrame();
    }

    if (kIsWeb) return; // Safari cannot lock the orientation.
    final landscape =
        settings.shellMode == ShellMode.desktop && settings.desktopLandscape && shortest < 600;
    if (landscape == _landscapeOnly) return;
    _landscapeOnly = landscape;
    unawaited(SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      if (!landscape) ...[DeviceOrientation.portraitUp, DeviceOrientation.portraitDown],
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
  }

  /// Turns the virtual trackpad on or off to match the settings.
  void _syncPointer() {
    final settings = widget.settings;
    widget.runtime.browserGpu = settings.browserGpu;
    _cursor.speed = settings.desktopCursorSpeed;
    final enable = settings.cursorMode;
    if (enable == _cursor.enabled) return;
    _cursor.enabled = enable;
    if (enable) {
      final binding = WidgetsBinding.instance;
      final engine = TouchpadEngine(
        cursor: _cursor,
        dispatch: binding is MistyBinding
            ? binding.dispatchSynthetic
            : binding.handlePointerEvent,
        onThreeFingerTap: _toggleKeyboard,
      );
      _touchpad = engine;
      MistyBinding.touchpad = engine;
    } else {
      _touchpad?.reset();
      _touchpad?.dispose();
      _touchpad = null;
      MistyBinding.touchpad = null;
    }
  }

  void _toggleKeyboard() {
    final view = View.maybeOf(context);
    final open = view != null && view.viewInsets.bottom > 0;
    SystemChannels.textInput.invokeMethod<void>(
      open ? 'TextInput.hide' : 'TextInput.show',
    );
  }

  @override
  void dispose() {
    widget.settings.removeListener(_syncPointer);
    widget.settings.removeListener(_syncDisplay);
    WidgetsBinding.instance.removeObserver(this);
    if (identical(MistyBinding.touchpad, _touchpad)) {
      MistyBinding.touchpad = null;
    }
    _touchpad?.dispose();
    _cursor.dispose();
    _desktop.dispose();
    widget.stats.dispose();
    widget.runtime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      runtime: widget.runtime,
      desktop: _desktop,
      stats: widget.stats,
      auth: widget.auth,
      settings: widget.settings,
      cursor: _cursor,
      child: MaterialApp(
        title: 'Misty OS',
        debugShowCheckedModeBanner: false,
        theme: buildMicroTheme(),
        builder: (context, child) {
          final device = MediaQuery.of(context);
          final ui = MistyBinding.uiScale;
          // Matches the canvas the binding lays the app out on.
          final media = ui == 1
              ? device
              : device.copyWith(
                  size: device.size * ui,
                  devicePixelRatio: device.devicePixelRatio / ui,
                  padding: device.padding * ui,
                  viewPadding: device.viewPadding * ui,
                  viewInsets: device.viewInsets * ui,
                  systemGestureInsets: device.systemGestureInsets * ui,
                );
          // Keep the desktop chrome from exploding on phones with huge
          // accessibility font settings.
          final scale = media.textScaler.scale(1.0).clamp(0.9, 1.15).toDouble();
          return MediaQuery(
            data: media.copyWith(textScaler: TextScaler.linear(scale)),
            // Overlays (Control Center, Spotlight, error cards) are not always
            // wrapped in a Material. Without a decoration-less default style
            // Flutter paints text with yellow double underlines in debug
            // builds, and falls back to Roboto instead of Misty's Inter.
            child: DefaultTextStyle.merge(
              style: const TextStyle(
                decoration: TextDecoration.none,
                fontFamily: 'Inter',
                fontWeight: FontWeight.w400,
              ),
              // The Desktop-mode pointer is painted above every route, menu
              // and dialog.
              child: DesktopCursorOverlay(
                cursor: _cursor,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          );
        },
        home: const DesktopScreen(),
      ),
    );
  }
}
