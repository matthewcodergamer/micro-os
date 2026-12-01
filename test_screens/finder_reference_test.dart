import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/desktop_input.dart';
import 'package:micro_os/core/shell_mode.dart';
import 'package:micro_os/models/window_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

/// Renders Finder at the primary reference's exact 1650×1112 box
/// (`pasted-2026-12-01-150656.png`) with the window in the same place, so the
/// two images can be compared pixel for pixel.
void main() {
  late Directory rootfs;

  setUpAll(() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await loadAppFonts();
    rootfs = createPreviewRootfs();
  });

  tearDownAll(() {
    try {
      rootfs.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('finder at the reference size', (tester) async {
    await recordingErrors('28-reference-finder', () async {
      const device = DeviceProfile(
        name: 'finder-reference',
        size: Size(825, 556),
        pixelRatio: 2,
      );
      device.apply(tester);
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      final app = PreviewApp.create(rootfs);
      app.settings
        ..shellMode = ShellMode.desktop
        ..cursorMode = false
        ..dockVisibilityMode = DockVisibilityMode.autoHide;
      await tester.pumpWidget(app.build());
      await settle(tester);
      final desktop = desktopOf(tester);
      desktop.unlock();
      await settle(tester);
      desktop.open(AppId.files, screen: device.size);
      await settle(tester, frames: 6);
      final window =
          desktop.windows.firstWhere((w) => w.app == AppId.files);
      // Same box as the reference window: x 97..1551, y 66..984 at 2×.
      window.rect = const Rect.fromLTWH(48, 33, 727, 459);
      desktop.focus(window.id);
      await settle(tester, frames: 12);
      await capture(tester, '28-reference-finder');
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
