import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show Factory, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/desktop_input.dart';

/// Status reported by the Android native X11 surface.
class NativeX11Status {
  const NativeX11Status({
    required this.connected,
    this.message,
    this.frameSize,
    this.frameReady = false,
  });

  final bool connected;
  final String? message;
  final Size? frameSize;

  /// True only after the Android view has received a real X11 bitmap frame.
  final bool frameReady;
}

/// Hosts Misty OS's own Android view for the native X11 desktop.
///
/// The Android side owns the Unix-socket connection to the guest bridge and
/// renders damaged X11 rectangles into a native Android view. Flutter sends keyboard,
/// pointer-profile and text commands over a method channel, so the desktop
/// chrome can stay entirely in Dart without embedding a WebView.
class NativeX11View extends StatefulWidget {
  const NativeX11View({
    super.key,
    required this.socketPath,
    required this.pointerMode,
    required this.cursorSpeed,
    this.externalPointer = false,
    this.desktopScale = 1.0,
    this.logPath,
    this.onStatus,
    this.onFrame,
    this.onThreeFingerTap,
  });

  final String socketPath;
  final DesktopPointerMode pointerMode;
  final double cursorSpeed;

  /// True while Misty's Desktop-mode cursor drives the pointer. The Android
  /// view then ignores raw touches and Flutter forwards absolute pointer,
  /// button and wheel events instead, so the Linux desktop shares the one
  /// on-screen cursor (hover effects included).
  final bool externalPointer;

  /// Linux desktop pixels per logical pixel. The guest screen is resized to
  /// the window's shape at this density.
  final double desktopScale;

  /// Guest-visible file where the Android view writes its own diagnostics.
  final String? logPath;

  final ValueChanged<NativeX11Status>? onStatus;

  /// Fired about once a second while frames or cursor updates arrive.
  final VoidCallback? onFrame;

  final VoidCallback? onThreeFingerTap;

  @override
  NativeX11ViewState createState() => NativeX11ViewState();
}

class NativeX11ViewState extends State<NativeX11View> {
  MethodChannel? _channel;
  bool _initialized = false;

  @override
  void didUpdateWidget(NativeX11View oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pointerMode != widget.pointerMode) {
      unawaited(_applyPointerMode());
    }
    if ((oldWidget.cursorSpeed - widget.cursorSpeed).abs() > 0.001) {
      unawaited(_applyCursorSpeed());
    }
    if (oldWidget.externalPointer != widget.externalPointer) {
      unawaited(_applyPointerMode());
    }
    if ((oldWidget.desktopScale - widget.desktopScale).abs() > 0.001) {
      unawaited(_invoke('setDesktopScale', <String, Object>{
        'scale': widget.desktopScale,
      }));
    }
  }

  @override
  void dispose() {
    unawaited(releaseAll());
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _onPlatformViewCreated(int id) {
    final channel = MethodChannel('microos/x11/$id');
    _channel = channel;
    channel.setMethodCallHandler(_onNativeMessage);
    _initialized = true;
    unawaited(_applyPointerMode());
    unawaited(_applyCursorSpeed());
    // The native surface may have connected before this handler existed, so
    // ask for its current state instead of waiting for a status that is gone.
    unawaited(_invoke('getStatus'));
  }

  Future<dynamic> _onNativeMessage(MethodCall call) async {
    switch (call.method) {
      case 'status':
        final arguments = call.arguments;
        final map = arguments is Map ? arguments : const <Object?, Object?>{};
        final state = map['state'];
        final width = map['width'];
        final height = map['height'];
        final message = map['message'];
        final frameReady = map['frameReady'] == true;
        final frameSize = width is num && height is num
            ? Size(width.toDouble(), height.toDouble())
            : null;
        widget.onStatus?.call(
          NativeX11Status(
            connected: state == 'connected',
            message: message is String ? message : null,
            frameSize: frameSize,
            frameReady: frameReady,
          ),
        );
        break;
      case 'frame':
        widget.onFrame?.call();
        break;
      case 'threeFingerTap':
        widget.onThreeFingerTap?.call();
        break;
    }
    return null;
  }

  String get _nativePointerMode {
    if (widget.externalPointer) return 'external';
    return widget.pointerMode == DesktopPointerMode.direct ? 'direct' : 'trackpad';
  }

  Future<void> _applyPointerMode() {
    return _invoke('setPointerMode', <String, Object>{'mode': _nativePointerMode});
  }

  // ---------------------------------------------- Desktop-mode cursor input

  int _pressedButton = 0;
  double _wheelX = 0;
  double _wheelY = 0;

  bool _isCursorEvent(PointerEvent event) =>
      widget.externalPointer && event.kind == PointerDeviceKind.mouse;

  /// Flutter mouse buttons to X11 buttons (left 1, middle 2, right 3).
  static int _x11Button(int buttons) {
    if (buttons & kSecondaryMouseButton != 0) return 3;
    if (buttons & kMiddleMouseButton != 0) return 2;
    return 1;
  }

  void _pointer(PointerEvent event, int action, int button) {
    final position = event.localPosition;
    unawaited(_invoke('pointer', <String, Object>{
      'x': position.dx.toDouble(),
      'y': position.dy.toDouble(),
      'action': action,
      'button': button,
    }));
  }

  void _onCursorHover(PointerHoverEvent event) {
    if (_isCursorEvent(event)) _pointer(event, 0, 0);
  }

  void _onCursorDown(PointerDownEvent event) {
    if (!_isCursorEvent(event)) return;
    _pressedButton = _x11Button(event.buttons);
    _pointer(event, 0, 0);
    _pointer(event, 1, _pressedButton);
  }

  void _onCursorMove(PointerMoveEvent event) {
    if (_isCursorEvent(event)) _pointer(event, 0, 0);
  }

  void _onCursorUp(PointerUpEvent event) {
    if (!_isCursorEvent(event) || _pressedButton == 0) return;
    _pointer(event, 2, _pressedButton);
    _pressedButton = 0;
  }

  void _onCursorSignal(PointerSignalEvent event) {
    if (!_isCursorEvent(event) || event is! PointerScrollEvent) return;
    // Accumulate pixels into wheel notches (X11 scrolls in steps).
    const notch = 42.0;
    _wheelX += event.scrollDelta.dx / notch;
    _wheelY += event.scrollDelta.dy / notch;
    final dx = _wheelX.truncate();
    final dy = _wheelY.truncate();
    if (dx == 0 && dy == 0) return;
    _wheelX -= dx;
    _wheelY -= dy;
    final position = event.localPosition;
    unawaited(_invoke('wheel', <String, Object>{
      'x': position.dx.toDouble(),
      'y': position.dy.toDouble(),
      'dx': dx,
      'dy': dy,
    }));
  }

  Future<void> _applyCursorSpeed() {
    return _invoke('setCursorSpeed', <String, Object>{
      'speed': widget.cursorSpeed,
    });
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    final channel = _channel;
    if (channel == null) return;
    try {
      await channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // The surface can disappear while the desktop window is closing.
    } on MissingPluginException {
      // Desktop is only available on Android.
    }
  }

  Future<void> sendKey(int keysym, bool down) {
    return _invoke('sendKey', <String, Object>{
      'keysym': keysym,
      'down': down,
    });
  }

  Future<void> sendText(String text) {
    if (text.isEmpty) return Future<void>.value();
    return _invoke('sendText', <String, Object>{'text': text});
  }

  Future<void> rightClick() => _invoke('rightClick');

  Future<void> recenterCursor() => _invoke('recenterCursor');

  Future<void> showKeyboard() => _invoke('showKeyboard');

  Future<void> hideKeyboard() => _invoke('hideKeyboard');

  Future<void> releaseAll() => _invoke('releaseAll');

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !Platform.isAndroid) {
      return const ColoredBox(
        color: Color(0xFF0B0E14),
        child: Center(
          child: Text(
            'The native X11 desktop is available on Android.',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
      );
    }

    return Listener(
      onPointerHover: _onCursorHover,
      onPointerDown: _onCursorDown,
      onPointerMove: _onCursorMove,
      onPointerUp: _onCursorUp,
      onPointerSignal: _onCursorSignal,
      child: AndroidView(
        viewType: 'microos/x11',
        creationParams: <String, Object>{
          'socketPath': widget.socketPath,
          'desktopScale': widget.desktopScale,
          'pointerMode': _nativePointerMode,
          'logPath': widget.logPath ?? '',
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _onPlatformViewCreated,
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
        },
      ),
    );
  }

  /// True once the platform view has been attached. Kept for diagnostics.
  bool get isInitialized => _initialized;
}
