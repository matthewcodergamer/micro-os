import 'package:flutter/foundation.dart';

/// Display level used by the Control Center's brightness slider.
///
/// Android does not let a Flutter view change the panel's backlight without a
/// platform plugin, so the shell dims its own surface instead: a single black
/// layer over the whole app, below the system bars. It is the same visual
/// result as turning the brightness down, and the slider still reaches the
/// real panel level through Android's own quick settings.
class DisplayBrightness {
  const DisplayBrightness._();

  /// 1 = normal, 0.2 = very dim. Never 0, so the screen cannot go black.
  static final ValueNotifier<double> level = ValueNotifier<double>(1);

  static double get value => level.value;

  static void set(double value) {
    level.value = value.clamp(0.2, 1.0).toDouble();
  }
}
