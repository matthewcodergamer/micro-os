import 'dart:math' as math;

import 'shell_mode.dart';

/// How much fits on the screen in the Desktop experience on a phone, like
/// Displays → "Larger Text / More Space" on a Mac.
enum DesktopDensity { larger, standard, moreSpace }

extension DesktopDensityInfo on DesktopDensity {
  String get title => switch (this) {
        DesktopDensity.larger => 'Larger Text',
        DesktopDensity.standard => 'Default',
        DesktopDensity.moreSpace => 'More Space',
      };

  String get description => switch (this) {
        DesktopDensity.larger => 'Phone-sized text and buttons. Few windows fit.',
        DesktopDensity.standard => 'Laid out like a small laptop screen.',
        DesktopDensity.moreSpace => 'The most room for windows, with small text.',
      };

  /// Logical height the short side of a phone is laid out with.
  double get _targetShortSide => switch (this) {
        DesktopDensity.larger => 0,
        DesktopDensity.standard => 500,
        DesktopDensity.moreSpace => 600,
      };
}

DesktopDensity desktopDensityFromStorage(String? value) {
  for (final density in DesktopDensity.values) {
    if (density.name == value) return density;
  }
  return DesktopDensity.standard;
}

/// Factor by which the whole shell is laid out larger than the phone's own
/// logical size (1 = unchanged). Only the Desktop experience on a phone is
/// scaled: a phone is about 360 logical pixels tall in landscape, which holds
/// one squeezed window; at 500 it behaves like a small laptop. Tablets and
/// the Mobile experience already have the right size.
double desktopUiScale({
  required ShellMode mode,
  required double shortestSide,
  required DesktopDensity density,
}) {
  if (mode != ShellMode.desktop || shortestSide <= 0 || shortestSide >= 600) return 1;
  return math.min(1.7, math.max(1.0, density._targetShortSide / shortestSide));
}
