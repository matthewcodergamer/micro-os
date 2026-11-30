import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/app_scope.dart';
import 'package:micro_os/core/shell_mode.dart';
import 'package:micro_os/models/window_state.dart';
import 'package:micro_os/services/misty_show.dart';
import 'package:micro_os/state/desktop_state.dart';
import 'package:micro_os/ui/apps/terminal_images.dart';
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


  /// Paints a fake browser screenshot (title bar, page blocks) as a PNG in
  /// the preview Linux home, the kind of picture OpenCode's tools take.
  Future<String> fakeScreenshot(WidgetTester tester, String name, Color accent) async {
    final guest = '/root/Pictures/Screenshots/$name';
    final file = File('${rootfs.path}/rootfs$guest');
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(640, 400);
      canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF6F8FA));
      canvas.drawRect(const Rect.fromLTWH(0, 0, 640, 44), Paint()..color = const Color(0xFF24292F));
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(24, 70, 360, 26), const Radius.circular(6)),
        Paint()..color = accent,
      );
      for (var i = 0; i < 6; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(24, 120.0 + i * 40, 590 - i * 37.0, 14), const Radius.circular(4)),
          Paint()..color = const Color(0xFFD0D7DE),
        );
      }
      canvas.drawCircle(const Offset(560, 84), 18, Paint()..color = const Color(0xFF2DA44E));
      final image = await recorder.endRecording().toImage(640, 400);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(data!.buffer.asUint8List());
    });
    return guest;
  }

  Future<void> showFakeScreenshots(WidgetTester tester, PreviewApp app) async {
    final shots = <String>[
      await fakeScreenshot(tester, 'ci-run.png', const Color(0xFF0969DA)),
      await fakeScreenshot(tester, 'pull-request.png', const Color(0xFF8250DF)),
      await fakeScreenshot(tester, 'checks.png', const Color(0xFF1A7F37)),
    ];
    final service = MistyShowService.forRuntime(app.runtime);
    service.debugShow(ShownImages(
      id: 'preview-1',
      terminalId: '',
      title: '',
      source: 'playwright',
      images: <ShownImage>[
        for (final guest in shots.take(2))
          ShownImage(hostPath: '${rootfs.path}/rootfs$guest', guestPath: guest),
      ],
      time: DateTime(2026, 11, 30, 13, 20),
    ));
    service.debugShow(ShownImages(
      id: 'preview-2',
      terminalId: '',
      title: 'CI checks',
      source: 'misty-shot',
      images: <ShownImage>[
        ShownImage(hostPath: '${rootfs.path}/rootfs${shots[2]}', guestPath: shots[2]),
      ],
      time: DateTime(2026, 11, 30, 13, 21),
    ));
    await settle(tester, frames: 10);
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

  scene('23-phone-terminal-screenshots', (tester) async {
    final app = await boot(tester, phone);
    await open(tester, AppId.opencode, phone);
    await showFakeScreenshots(tester, app);
  });

  scene('24-phone-screenshot-viewer', (tester) async {
    final app = await boot(tester, phone);
    await open(tester, AppId.opencode, phone);
    await showFakeScreenshots(tester, app);
    expect(find.byType(ScreenshotTray), findsOneWidget);
    await tester.tap(find.text('Browser'));
    await settle(tester, frames: 10);
  });

  scene('25-phone-calendar', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.text('November').first);
    await settle(tester, frames: 10);
  });

  scene('26-phone-trash', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.text('Trash').first);
    await settle(tester, frames: 12);
  });

  scene('27-tablet-finder-list', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.files, tablet);
    await tester.tap(find.byTooltip('as List').first);
    await settle(tester, frames: 6);
    await pointAt(tester, const Offset(900, 560));
  });
}
