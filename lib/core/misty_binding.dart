import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../web/phone_keyboard.dart';
import 'desktop_cursor.dart';

/// App binding that lets the virtual trackpad sit in front of Flutter's
/// gesture system.
///
/// In Desktop mode every finger touch is handed to [touchpad], which replies
/// with synthetic mouse events at the on-screen cursor. Nothing is added to
/// the widget tree for this, so hit testing, hover tracking and platform
/// views keep working exactly as they do with a real mouse. Physical mice,
/// styluses and the Mobile experience are untouched.
class MistyBinding extends WidgetsFlutterBinding {
  MistyBinding._();

  static MistyBinding? _misty;

  /// The active trackpad, or null for direct touch.
  static TouchpadEngine? touchpad;

  /// True when the app runs with this binding (not inside widget tests).
  static bool get isActive => _misty != null;

  static WidgetsBinding ensureInitialized() {
    _misty ??= MistyBinding._();
    return WidgetsBinding.instance;
  }

  @override
  BinaryMessenger createBinaryMessenger() => PhoneKeyboard.watch(super.createBinaryMessenger());

  static double _uiScale = 1;

  /// Lays the whole app out on a canvas this many times larger than the
  /// device's own logical size (see desktopUiScale). Done here, at the root of
  /// the render tree, so global positions, menus, window dragging and hit
  /// testing all agree; a Transform inside the app would split them.
  static double get uiScale => _uiScale;

  static set uiScale(double value) {
    final binding = _misty;
    if (binding == null || (value - _uiScale).abs() < 0.001) return;
    _uiScale = value;
    // Re-reads createViewConfigurationFor for every view.
    binding.handleMetricsChanged();
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final base = super.createViewConfigurationFor(renderView);
    if (_uiScale == 1) return base;
    final ratio = base.devicePixelRatio / _uiScale;
    return ViewConfiguration(
      physicalConstraints: base.physicalConstraints,
      logicalConstraints: base.physicalConstraints / ratio,
      devicePixelRatio: ratio,
    );
  }

  /// Delivers a synthetic event straight to the gesture system, bypassing
  /// the trackpad interception below.
  void dispatchSynthetic(PointerEvent event) => super.handlePointerEvent(event);

  @override
  void handlePointerEvent(PointerEvent event) {
    if (_uiScale != 1) {
      // Flutter converted this event with the device's own pixel ratio.
      event = event.copyWith(
        position: event.position * _uiScale,
        delta: event.delta * _uiScale,
      );
    }
    final engine = touchpad;
    if (engine != null && engine.handles(event)) {
      engine.handle(event);
      return;
    }
    super.handlePointerEvent(event);
  }
}
