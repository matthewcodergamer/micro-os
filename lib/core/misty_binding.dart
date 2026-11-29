import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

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

  /// Delivers a synthetic event straight to the gesture system, bypassing
  /// the trackpad interception below.
  void dispatchSynthetic(PointerEvent event) => super.handlePointerEvent(event);

  @override
  void handlePointerEvent(PointerEvent event) {
    final engine = touchpad;
    if (engine != null && engine.handles(event)) {
      engine.handle(event);
      return;
    }
    super.handlePointerEvent(event);
  }
}
