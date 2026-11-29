import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// Device id used for every synthetic mouse event produced by the virtual
/// trackpad. Widgets (for example the native X11 view) use it to tell the
/// desktop cursor apart from a real Bluetooth/USB mouse when they need to.
const int kDesktopCursorDevice = 0x4D53; // "MS"

/// The desktop pointer shown in Desktop mode.
///
/// Only the cursor overlay listens to this notifier, so moving the pointer
/// repaints one small layer instead of rebuilding the desktop.
class DesktopCursor extends ChangeNotifier {
  Offset _position = Offset.zero;
  Size _bounds = Size.zero;
  bool _placed = false;
  bool _enabled = false;
  bool _pressed = false;
  bool _held = false;

  /// Pointer speed multiplier (shared with the Linux desktop setting).
  double speed = 1.35;

  Offset get position => _position;
  Size get bounds => _bounds;
  bool get enabled => _enabled;

  /// True while a mouse button is held down (drag or click in progress).
  bool get pressed => _pressed;

  /// True while a finger rests long enough to become a right-click / drag.
  bool get held => _held;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }

  set pressed(bool value) {
    if (_pressed == value) return;
    _pressed = value;
    notifyListeners();
  }

  set held(bool value) {
    if (_held == value) return;
    _held = value;
    notifyListeners();
  }

  /// Updates the screen size. The pointer starts in the middle of the screen
  /// and stays inside it across rotations.
  void setBounds(Size size) {
    if (size.isEmpty || size == _bounds) return;
    _bounds = size;
    if (!_placed) {
      _position = size.center(Offset.zero);
      _placed = true;
    } else {
      _position = _clamp(_position);
    }
    notifyListeners();
  }

  void moveTo(Offset position) {
    final next = _clamp(position);
    if (next == _position) return;
    _position = next;
    _placed = true;
    notifyListeners();
  }

  void moveBy(Offset delta) => moveTo(_position + delta);

  Offset _clamp(Offset value) {
    if (_bounds.isEmpty) return value;
    return Offset(
      value.dx.clamp(0.0, math.max(0.0, _bounds.width - 1)).toDouble(),
      value.dy.clamp(0.0, math.max(0.0, _bounds.height - 1)).toDouble(),
    );
  }
}

enum _Gesture { idle, oneFinger, multi }

/// Turns touch gestures into a mouse, like the trackpad on a laptop or the
/// mouse mode of Steam Link / GeForce NOW:
///
/// * one finger moves the pointer (with gentle acceleration);
/// * tap clicks, double tap double-clicks;
/// * tap, then touch again and move: drag with the left button held;
/// * touch and hold, then move: drag; touch and hold, then lift: right-click;
/// * two-finger tap: right-click; two-finger drag: scroll;
/// * three-finger tap: [onThreeFingerTap] (Misty toggles the keyboard).
///
/// The engine emits ordinary Flutter [PointerEvent]s of kind
/// [PointerDeviceKind.mouse], so hover effects, window dragging, text
/// selection, context menus and scrolling all behave like a real desktop.
class TouchpadEngine {
  TouchpadEngine({
    required this.cursor,
    required this.dispatch,
    this.onThreeFingerTap,
    this.onHold,
  });

  final DesktopCursor cursor;
  final ValueChanged<PointerEvent> dispatch;
  final VoidCallback? onThreeFingerTap;
  final VoidCallback? onHold;

  static const double touchSlop = 9;
  static const Duration holdDelay = Duration(milliseconds: 480);
  static const Duration tapDragWindow = Duration(milliseconds: 320);
  static const Duration multiTapTimeout = Duration(milliseconds: 360);

  final Map<int, Offset> _touches = <int, Offset>{};
  _Gesture _gesture = _Gesture.idle;

  Offset _downPosition = Offset.zero;
  Duration _lastMoveTime = Duration.zero;
  bool _moved = false;
  bool _tapDrag = false;
  Timer? _holdTimer;
  Duration? _lastTapUp;

  int _maxTouches = 0;
  Duration _multiStart = Duration.zero;
  Offset _multiStartCentroid = Offset.zero;
  Offset _lastCentroid = Offset.zero;
  bool _multiMoved = false;

  int _pointer = 1 << 20;
  bool _buttonDown = false;
  int _buttons = 0;
  int _viewId = 0;
  bool _hovering = false;

  /// True when [event] should be consumed by the trackpad instead of being
  /// delivered as a touch.
  bool handles(PointerEvent event) =>
      cursor.enabled && event.kind == PointerDeviceKind.touch;

  void handle(PointerEvent event) {
    _viewId = event.viewId;
    if (event is PointerDownEvent) {
      _onDown(event);
    } else if (event is PointerMoveEvent) {
      _onMove(event);
    } else if (event is PointerUpEvent) {
      _onUp(event, cancelled: false);
    } else if (event is PointerCancelEvent) {
      _onUp(event, cancelled: true);
    }
    // Added/removed/hover events of the touch device carry no gesture.
  }

  /// Releases any held button and clears hover state, e.g. when the user
  /// switches back to direct touch.
  void reset() {
    _holdTimer?.cancel();
    if (_buttonDown) _release(Duration.zero);
    _touches.clear();
    _gesture = _Gesture.idle;
    cursor.held = false;
    if (_hovering) {
      dispatch(
        PointerRemovedEvent(
          viewId: _viewId,
          kind: PointerDeviceKind.mouse,
          device: kDesktopCursorDevice,
          pointer: _pointer,
          position: cursor.position,
        ),
      );
      _hovering = false;
    }
  }

  void dispose() {
    _holdTimer?.cancel();
  }

  // ------------------------------------------------------------------ touches

  void _onDown(PointerDownEvent event) {
    _touches[event.pointer] = event.position;
    if (_touches.length == 1) {
      _gesture = _Gesture.oneFinger;
      _downPosition = event.position;
      _lastMoveTime = event.timeStamp;
      _moved = false;
      cursor.held = false;
      final lastTap = _lastTapUp;
      _tapDrag = lastTap != null && event.timeStamp - lastTap < tapDragWindow;
      _holdTimer?.cancel();
      _holdTimer = Timer(holdDelay, _onHoldTimer);
      return;
    }

    // A second (or third) finger turns the gesture into scroll / right-click.
    _holdTimer?.cancel();
    cursor.held = false;
    if (_buttonDown) _release(event.timeStamp);
    if (_gesture != _Gesture.multi) {
      _gesture = _Gesture.multi;
      _multiStart = event.timeStamp;
      _multiMoved = false;
      _maxTouches = 0;
      _multiStartCentroid = _centroid();
    }
    _maxTouches = math.max(_maxTouches, _touches.length);
    _lastCentroid = _centroid();
  }

  void _onMove(PointerMoveEvent event) {
    final previous = _touches[event.pointer];
    if (previous == null) return;
    _touches[event.pointer] = event.position;

    switch (_gesture) {
      case _Gesture.oneFinger:
        if (!_moved) {
          if ((event.position - _downPosition).distance <= touchSlop) return;
          _moved = true;
          _holdTimer?.cancel();
          if (_tapDrag || cursor.held) {
            cursor.held = false;
            _press(kPrimaryMouseButton, event.timeStamp);
          }
          _moveCursor(event.position - _downPosition, event.timeStamp);
          return;
        }
        _moveCursor(event.position - previous, event.timeStamp);
        break;
      case _Gesture.multi:
        if (_touches.length < 2) return;
        final centroid = _centroid();
        final delta = centroid - _lastCentroid;
        _lastCentroid = centroid;
        if (!_multiMoved &&
            (centroid - _multiStartCentroid).distance > touchSlop) {
          _multiMoved = true;
        }
        if (_multiMoved && delta != Offset.zero) {
          _scroll(delta, event.timeStamp);
        }
        break;
      case _Gesture.idle:
        break;
    }
  }

  void _onUp(PointerEvent event, {required bool cancelled}) {
    _touches.remove(event.pointer);
    switch (_gesture) {
      case _Gesture.oneFinger:
        if (_touches.isNotEmpty) return;
        _holdTimer?.cancel();
        if (_buttonDown) {
          _release(event.timeStamp);
        } else if (!cancelled && !_moved) {
          if (cursor.held) {
            _click(kSecondaryMouseButton, event.timeStamp);
          } else {
            _click(kPrimaryMouseButton, event.timeStamp);
            _lastTapUp = event.timeStamp;
          }
        }
        if (_moved) _lastTapUp = null;
        cursor.held = false;
        _gesture = _Gesture.idle;
        break;
      case _Gesture.multi:
        if (_touches.isNotEmpty) return;
        final elapsed = event.timeStamp - _multiStart;
        if (!cancelled && !_multiMoved && elapsed < multiTapTimeout) {
          if (_maxTouches >= 3) {
            onThreeFingerTap?.call();
          } else {
            _click(kSecondaryMouseButton, event.timeStamp);
          }
        }
        _lastTapUp = null;
        _gesture = _Gesture.idle;
        break;
      case _Gesture.idle:
        break;
    }
  }

  void _onHoldTimer() {
    if (_gesture != _Gesture.oneFinger || _moved || _buttonDown) return;
    cursor.held = true;
    HapticFeedback.mediumImpact();
    onHold?.call();
  }

  Offset _centroid() {
    if (_touches.isEmpty) return Offset.zero;
    var sum = Offset.zero;
    for (final point in _touches.values) {
      sum += point;
    }
    return sum / _touches.length.toDouble();
  }

  // ------------------------------------------------------------ mouse output

  void _moveCursor(Offset fingerDelta, Duration timeStamp) {
    final elapsedMs = math.max(
      1,
      (timeStamp - _lastMoveTime).inMicroseconds / 1000.0,
    );
    _lastMoveTime = timeStamp;
    // Gentle pointer acceleration: precise when slow, quick across the screen.
    final velocity = fingerDelta.distance / elapsedMs; // logical px per ms
    final gain = cursor.speed * (0.85 + (velocity * 0.9).clamp(0.0, 1.6));
    final before = cursor.position;
    cursor.moveBy(fingerDelta * gain);
    final delta = cursor.position - before;
    if (delta == Offset.zero) return;
    if (_buttonDown) {
      dispatch(
        PointerMoveEvent(
          viewId: _viewId,
          timeStamp: timeStamp,
          kind: PointerDeviceKind.mouse,
          device: kDesktopCursorDevice,
          pointer: _pointer,
          position: cursor.position,
          delta: delta,
          buttons: _buttons,
        ),
      );
    } else {
      _hover(timeStamp, delta);
    }
  }

  void _hover(Duration timeStamp, [Offset delta = Offset.zero]) {
    _hovering = true;
    dispatch(
      PointerHoverEvent(
        viewId: _viewId,
        timeStamp: timeStamp,
        kind: PointerDeviceKind.mouse,
        device: kDesktopCursorDevice,
        pointer: _pointer,
        position: cursor.position,
        delta: delta,
      ),
    );
  }

  void _press(int buttons, Duration timeStamp) {
    if (_buttonDown) _release(timeStamp);
    if (!_hovering) _hover(timeStamp);
    _pointer += 1;
    _buttonDown = true;
    _buttons = buttons;
    cursor.pressed = true;
    dispatch(
      PointerDownEvent(
        viewId: _viewId,
        timeStamp: timeStamp,
        kind: PointerDeviceKind.mouse,
        device: kDesktopCursorDevice,
        pointer: _pointer,
        position: cursor.position,
        buttons: buttons,
      ),
    );
  }

  void _release(Duration timeStamp) {
    if (!_buttonDown) return;
    _buttonDown = false;
    dispatch(
      PointerUpEvent(
        viewId: _viewId,
        timeStamp: timeStamp,
        kind: PointerDeviceKind.mouse,
        device: kDesktopCursorDevice,
        pointer: _pointer,
        position: cursor.position,
      ),
    );
    _buttons = 0;
    cursor.pressed = false;
    _hover(timeStamp);
  }

  void _click(int buttons, Duration timeStamp) {
    _press(buttons, timeStamp);
    _release(timeStamp);
  }

  void _scroll(Offset fingerDelta, Duration timeStamp) {
    if (!_hovering) _hover(timeStamp);
    // Natural scrolling: content follows the fingers.
    dispatch(
      PointerScrollEvent(
        viewId: _viewId,
        timeStamp: timeStamp,
        kind: PointerDeviceKind.mouse,
        device: kDesktopCursorDevice,
        position: cursor.position,
        scrollDelta: -fingerDelta * 1.6,
      ),
    );
  }
}
