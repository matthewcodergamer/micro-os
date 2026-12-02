import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_scope.dart';
import 'core/desktop_cursor.dart';
import 'core/misty_binding.dart';
import 'core/theme.dart';
import 'services/github_auth.dart';
import 'services/linux_runtime.dart';
import 'services/permissions_service.dart';
import 'services/settings_store.dart';
import 'services/system_stats.dart';
import 'state/desktop_state.dart';
import 'ui/desktop_cursor_overlay.dart';
import 'ui/desktop_screen.dart';
import 'ui/permissions_onboarding.dart';

bool _appStarted = false;

Future<void> main() async {
  // Misty's binding lets the Desktop-mode trackpad turn touches into a mouse.
  MistyBinding.ensureInitialized();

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
              const Icon(Icons.error_outline_rounded, color: Color(0xFFFF6961), size: 30),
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
                  const Icon(Icons.restart_alt_rounded,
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

Future<void> _startMistyOS() async {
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

class _MistyOSAppState extends State<MistyOSApp> {
  late final DesktopState _desktop;
  final DesktopCursor _cursor = DesktopCursor();
  TouchpadEngine? _touchpad;

  @override
  void initState() {
    super.initState();
    _desktop = DesktopState(widget.runtime);
    widget.settings.addListener(_syncPointer);
    _syncPointer();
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
          final media = MediaQuery.of(context);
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
        home: _PermissionGate(
          settings: widget.settings,
          child: const DesktopScreen(),
        ),
      ),
    );
  }
}

/// First-run Android permission setup, then a once-a-week reminder if the
/// important file access was left off. The desktop is built only after setup is
/// dismissed, so no Linux install runs behind the permission dialogs.
class _PermissionGate extends StatefulWidget {
  const _PermissionGate({required this.settings, required this.child});

  final SettingsStore settings;
  final Widget child;

  @override
  State<_PermissionGate> createState() => _PermissionGateState();
}

class _PermissionGateState extends State<_PermissionGate> {
  final PermissionsService _permissions = PermissionsService.instance;
  late bool _setup;
  bool _checkedReminder = false;

  @override
  void initState() {
    super.initState();
    _setup = Platform.isAndroid && !widget.settings.permissionsOnboarded;
    if (Platform.isAndroid) unawaited(_prepare());
  }

  Future<void> _prepare() async {
    await _permissions.load();
    if (!mounted) return;
    if (_setup) {
      setState(() {});
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRemind());
  }

  Future<void> _finishSetup() async {
    await widget.settings.completePermissionsOnboarding();
    if (!mounted) return;
    setState(() => _setup = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRemind());
  }

  Future<void> _maybeRemind() async {
    if (_checkedReminder || !mounted || _setup) return;
    _checkedReminder = true;
    if (!Platform.isAndroid) return;
    // The experience chooser is the first screen after setup. A permission
    // dialog on top of it would be two decisions at once.
    if (!widget.settings.experienceChosen) return;
    if (!widget.settings.permissionsReminderDue()) return;

    await _permissions.refresh();
    if (!mounted || _permissions.isGranted(SetupAccess.files)) return;

    final openSettings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF23262C),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Let Finder see your files?',
          style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: const Text(
          'Misty OS still does not have file access, so Phone, Downloads and '
          'shared folders can look empty. Android will ask for file access, '
          'or open the app settings page if it was turned off before.',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not Now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
    await widget.settings.notePermissionsPrompt();
    if (openSettings == true) {
      await _permissions.request(SetupAccess.files);
      await _permissions.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_setup) {
      return PermissionsOnboarding(
        service: _permissions,
        onDone: _finishSetup,
      );
    }
    return widget.child;
  }
}
