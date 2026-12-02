import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/shell_mode.dart';
import 'package:micro_os/ui/mobile_status_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

/// Renders only the Control Center at the reference's exact 948×1348 box.
///
/// The full `test_screens/screens_test.dart` suite takes too long for the
/// visual iteration loop; this file exists so the `UI reference` workflow can
/// publish one PNG in a few minutes.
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

  testWidgets('control center at the reference size', (tester) async {
    await recordingErrors('28-reference-control-center', () async {
      DeviceProfile.reference.apply(tester);
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      final app = PreviewApp.create(rootfs);
      app.settings
        ..shellMode = ShellMode.mobile
        ..cursorMode = false;
      await tester.pumpWidget(app.build());
      await settle(tester);
      desktopOf(tester).unlock();
      await settle(tester);
      await tester.tap(find.byType(MobileStatusBar));
      await settle(tester, frames: 8);
      await capture(tester, '28-reference-control-center');
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('control center on a 360x800 Galaxy A05', (tester) async {
    await recordingErrors('28-reference-control-center-a05', () async {
      const device = DeviceProfile(
        name: 'galaxy-a05',
        size: Size(360, 800),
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
        ..shellMode = ShellMode.mobile
        ..cursorMode = false;
      await tester.pumpWidget(app.build());
      await settle(tester);
      desktopOf(tester).unlock();
      await settle(tester);
      await tester.tap(find.byType(MobileStatusBar));
      await settle(tester, frames: 8);
      await capture(tester, '28-reference-control-center-a05');
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
