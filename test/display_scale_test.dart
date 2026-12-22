import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/display_scale.dart';
import 'package:micro_os/core/shell_mode.dart';

void main() {
  double scale(ShellMode mode, double side, [DesktopDensity density = DesktopDensity.standard]) =>
      desktopUiScale(mode: mode, shortestSide: side, density: density);

  test('a phone in Desktop is laid out like a small laptop', () {
    expect(360 * scale(ShellMode.desktop, 360), closeTo(500, 0.5));
    expect(scale(ShellMode.desktop, 360, DesktopDensity.moreSpace),
        greaterThan(scale(ShellMode.desktop, 360)));
    expect(scale(ShellMode.desktop, 360, DesktopDensity.larger), 1);
  });

  test('Mobile, Automatic and tablets keep the device size', () {
    expect(scale(ShellMode.mobile, 360), 1);
    expect(scale(ShellMode.automatic, 360), 1);
    expect(scale(ShellMode.desktop, 800), 1);
    expect(scale(ShellMode.desktop, 0), 1);
  });

  test('a tiny screen is never shrunk beyond reading size', () {
    expect(scale(ShellMode.desktop, 200, DesktopDensity.moreSpace), 1.7);
  });

  test('an unknown stored density falls back to the default', () {
    expect(desktopDensityFromStorage('huge'), DesktopDensity.standard);
    expect(desktopDensityFromStorage('moreSpace'), DesktopDensity.moreSpace);
  });
}
