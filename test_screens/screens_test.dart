import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/app_scope.dart';
import 'package:micro_os/core/shell_mode.dart';
import 'package:micro_os/models/window_state.dart';
import 'package:micro_os/state/desktop_state.dart';
import 'package:micro_os/ui/desktop_screen.dart';
import 'package:micro_os/ui/mobile_status_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

void main() {
  late Directory rootfs;

  setUpAll(() async {
    // test_screens/ is a test directory the analyzer does not recognise.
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

  /// Boots the shell. [experience] null = the first-run chooser is shown.
  Future<PreviewApp> boot(
    WidgetTester tester,
    DeviceProfile device, {
    bool unlock = true,
    Experience? experience = Experience.mobile,
    ShellMode? shellMode,
    String? password,
  }) async {
    device.apply(tester);
    addTearDown(tester.view.reset);
    // Haptics, system chrome and clipboard calls succeed like on a device.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    final app = PreviewApp.create(rootfs, experienceChosen: experience != null);
    if (experience == Experience.desktop) {
      app.settings
        ..shellMode = ShellMode.desktop
        ..cursorMode = true;
    } else if (experience == Experience.mobile) {
      app.settings
        ..shellMode = ShellMode.mobile
        ..cursorMode = false;
    }
    if (shellMode != null) app.settings.shellMode = shellMode;
    if (password != null) app.settings.loginPassword = password;
    await tester.pumpWidget(app.build());
    await settle(tester);
    if (unlock) {
      desktopOf(tester).unlock();
      await settle(tester);
    }
    return app;
  }

  Future<void> open(WidgetTester tester, AppId app, DeviceProfile device) async {
    desktopOf(tester).open(app, screen: device.size);
    await settle(tester, frames: 10);
  }

  /// Places the Desktop-mode pointer (painted by the cursor overlay).
  Future<void> pointAt(WidgetTester tester, Offset position) async {
    final scope = AppScope.of(tester.element(find.byType(DesktopScreen)));
    scope.cursor.moveTo(position);
    await tester.pump();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  void scene(String name, Future<void> Function(WidgetTester tester) body) {
    testWidgets(name, (tester) async {
      await recordingErrors(name, () async {
        await body(tester);
        await capture(tester, name);
      });
      await finish(tester);
    });
  }

  const phone = DeviceProfile.phonePortrait;
  const landscape = DeviceProfile.phoneLandscape;
  const tablet = DeviceProfile.tablet;

  scene('00-phone-choose-experience', (tester) async {
    await boot(tester, phone, experience: null);
  });

  scene('01-phone-login', (tester) async {
    await boot(tester, phone, unlock: false);
  });

  scene('02-phone-home', (tester) async {
    await boot(tester, phone);
  });

  scene('03-phone-linux-apps', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.text('Linux'));
    await settle(tester, frames: 30);
  });

  scene('04-phone-terminal', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.terminal, phone);
  });

  scene('05-phone-claude-code', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.claude, phone);
  });

  scene('06-phone-finder', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.files, phone);
  });

  scene('07-phone-settings', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.settings, phone);
  });

  scene('08-phone-launchpad', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.text('Linux'));
    await settle(tester, frames: 30);
    await tester.tap(find.text('All Apps'));
    await settle(tester);
  });

  scene('09-phone-control-center', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.byType(MobileStatusBar));
    await settle(tester);
  });

  scene('10-landscape-desktop-mode', (tester) async {
    await boot(tester, landscape, experience: Experience.desktop);
    await open(tester, AppId.files, landscape);
    await open(tester, AppId.terminal, landscape);
    await pointAt(tester, const Offset(620, 250));
  });

  scene('11-tablet-desktop', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await pointAt(tester, const Offset(760, 420));
  });

  scene('12-tablet-tiled-windows', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.terminal, tablet);
    await open(tester, AppId.notes, tablet);
    final desktop = desktopOf(tester);
    final windows = desktop.windows.toList();
    desktop.snap(windows[0].id, SnapZone.left, tablet.size);
    desktop.snap(windows[1].id, SnapZone.right, tablet.size);
    await settle(tester, frames: 6);
    await pointAt(tester, const Offset(930, 300));
  });

  scene('13-tablet-opencode', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.opencode, tablet);
    await pointAt(tester, const Offset(640, 330));
  });

  scene('14-phone-notes', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.notes, phone);
  });

  scene('15-phone-calculator', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.calculator, phone);
    for (final key in ['1', '2', '8', '×', '3', '=']) {
      await tester.tap(find.text(key).last);
      await tester.pump();
    }
    await settle(tester, frames: 3);
  });

  scene('16-landscape-mobile-home', (tester) async {
    await boot(tester, landscape);
  });

  scene('17-tablet-finder', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.files, tablet);
    await pointAt(tester, const Offset(820, 520));
  });

  scene('18-tablet-launchpad', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await tester.tap(find.byTooltip('Launchpad').first);
    await settle(tester);
  });

  scene('19-phone-desktop-experience', (tester) async {
    await boot(tester, phone, experience: Experience.desktop);
    await open(tester, AppId.files, phone);
    await open(tester, AppId.terminal, phone);
    await pointAt(tester, const Offset(250, 560));
  });

  scene('20-tablet-lock', (tester) async {
    await boot(tester, tablet, unlock: false, experience: Experience.desktop, password: 'misty');
  });

  scene('22-phone-lock-password', (tester) async {
    await boot(tester, phone, unlock: false, password: 'misty');
  });

  scene('21-phone-app-switcher', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.notes, phone);
    await open(tester, AppId.claude, phone);
    await open(tester, AppId.terminal, phone);
    await tester.longPress(find.byKey(const ValueKey<String>('home-indicator')));
    await settle(tester);
  });
}
