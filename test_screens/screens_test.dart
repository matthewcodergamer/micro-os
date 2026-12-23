import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show debugDisableShadows;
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

  /// Phone controls as Android reports them, for Control Center scenes.
  void fakeSystemControls(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('microos/system'),
      (call) async => call.method == 'state'
          ? <String, Object?>{
              'wifiEnabled': true,
              'onWifi': true,
              'bluetoothAvailable': true,
              'bluetoothEnabled': true,
              'volume': 0.6,
              'brightness': 0.72,
              'brightnessIsSystem': true,
            }
          : true,
    );
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  void scene(String name, Future<void> Function(WidgetTester tester) body) {
    testWidgets(name, (tester) async {
      // Tests draw shadows as solid black by default.
      debugDisableShadows = false;
      try {
        await recordingErrors(name, () async {
          await body(tester);
          await capture(tester, name);
        });
      } finally {
        debugDisableShadows = true;
      }
      await finish(tester);
    });
  }


  /// Puts browser screenshots (the kind OpenCode's tools take) into the
  /// preview Linux home and shows them in the focused terminal, as
  /// `misty-show` would. Plain file copies: no engine calls in fake time.
  Future<void> showFakeScreenshots(WidgetTester tester, PreviewApp app) async {
    String place(String name) {
      final guest = '/root/Pictures/Screenshots/$name';
      final target = File('${rootfs.path}/rootfs$guest');
      target.parent.createSync(recursive: true);
      File('test_screens/fixtures/$name').copySync(target.path);
      return guest;
    }

    final shots = <String>[
      place('actions-run.png'),
      place('pull-request.png'),
      place('checks.png'),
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
    fakeSystemControls(tester);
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
      final icon = {'×': CupertinoIcons.multiply, '=': CupertinoIcons.equal}[key];
      await tester.tap(icon != null ? find.byIcon(icon) : find.text(key).last);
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
    // The calendar widget shows the current month's name.
    const months = <String>['January', 'February', 'March', 'April', 'May', 'June', 'July',
      'August', 'September', 'October', 'November', 'December'];
    await tester.tap(find.text(months[DateTime.now().month - 1]).first);
    await settle(tester, frames: 10);
  });

  scene('26-phone-trash', (tester) async {
    await boot(tester, phone);
    await tester.tap(find.text('Trash').first);
    await settle(tester, frames: 12);
  });

  scene('28-phone-desktop-windows', (tester) async {
    const device = DeviceProfile.phoneDesktop;
    await boot(tester, device, experience: Experience.desktop);
    await open(tester, AppId.notes, device);
    await open(tester, AppId.files, device);
    await open(tester, AppId.terminal, device);
    final desktop = desktopOf(tester);
    desktop.snap(desktop.windows[2].id, SnapZone.left, device.size);
    desktop.snap(desktop.windows[1].id, SnapZone.topRight, device.size);
    desktop.snap(desktop.windows[0].id, SnapZone.bottomRight, device.size);
    await settle(tester, frames: 20);
    await pointAt(tester, const Offset(700, 300));
  });

  scene('29-phone-desktop-control-center', (tester) async {
    const device = DeviceProfile.phoneDesktop;
    fakeSystemControls(tester);
    await boot(tester, device, experience: Experience.desktop);
    await open(tester, AppId.files, device);
    await tester.tap(find.byTooltip('Control Center'));
    await settle(tester);
    await pointAt(tester, const Offset(620, 300));
  });

  scene('30-phone-landscape-control-center', (tester) async {
    fakeSystemControls(tester);
    await boot(tester, landscape);
    await tester.tap(find.byType(MobileStatusBar));
    await settle(tester);
  });

  scene('27-tablet-finder-list', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.files, tablet);
    await tester.tap(find.byTooltip('as List').first);
    await settle(tester, frames: 6);
    await pointAt(tester, const Offset(900, 560));
  });

  scene('31-phone-finder-browse', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.files, phone);
    await tester.tap(find.text('Browse'));
    await settle(tester, frames: 6);
  });

  scene('32-phone-finder-menu', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.files, phone);
    await tester.tap(find.byTooltip('More'));
    await settle(tester, frames: 4);
    await tester.tap(find.text('as List'));
    await settle(tester, frames: 4);
    await tester.longPress(find.text('notes.txt'));
    await settle(tester, frames: 6);
  });

  scene('38-phone-finder-recents', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.files, phone);
    await tester.tap(find.text('Recents'));
    await settle(tester, frames: 6);
  });

  scene('39-phone-note', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.notes, phone);
    await tester.tap(find.text('Weekend'));
    await settle(tester, frames: 12);
  });

  scene('40-phone-settings-page', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.settings, phone);
    await tester.tap(find.text('Desktop & Dock'));
    await settle(tester, frames: 12);
  });

  scene('41-tablet-notes-calculator', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.notes, tablet);
    await open(tester, AppId.calculator, tablet);
    await settle(tester, frames: 12);
    await pointAt(tester, const Offset(900, 560));
  });

  scene('42-phone-currency', (tester) async {
    await boot(tester, phone);
    await open(tester, AppId.calculator, phone);
    await tester.tap(find.text('Currency'));
    await settle(tester, frames: 12);
  });

  scene('33-tablet-taskbar', (tester) async {
    final app = await boot(tester, tablet, experience: Experience.desktop);
    app.settings.desktopLayout = DesktopLayout.taskbar;
    await app.settings.setCursorMode(true);
    app.settings.desktopHidden = <String>{};
    await app.settings.addToDesktop('notes');
    await settle(tester);
    await open(tester, AppId.files, tablet);
    await open(tester, AppId.terminal, tablet);
    await settle(tester);
    await pointAt(tester, const Offset(900, 600));
  });

  scene('34-tablet-start-menu', (tester) async {
    final app = await boot(tester, tablet, experience: Experience.desktop);
    app.settings.desktopLayout = DesktopLayout.taskbar;
    await app.settings.addToDesktop('notes');
    await settle(tester);
    await tester.tap(find.byTooltip('Start'));
    await settle(tester);
    await pointAt(tester, const Offset(700, 420));
  });

  scene('35-phone-taskbar-windows', (tester) async {
    const device = DeviceProfile.phoneDesktop;
    final app = await boot(tester, device, experience: Experience.desktop);
    app.settings.desktopLayout = DesktopLayout.taskbar;
    await app.settings.addToDesktop('notes');
    await settle(tester);
    await open(tester, AppId.files, device);
    await open(tester, AppId.terminal, device);
    final desktop = desktopOf(tester);
    desktop.snap(desktop.windows[0].id, SnapZone.left, device.size);
    desktop.snap(desktop.windows[1].id, SnapZone.right, device.size);
    await settle(tester, frames: 20);
    await pointAt(tester, const Offset(540, 300));
  });

  scene('36-tablet-desktop-menu', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await tester.tapAt(tester.getCenter(find.text('Plan.md')), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await settle(tester);
  });

  scene('37-settings-desktop-layout', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.settings, tablet);
    await tester.drag(find.text('Trackpad cursor'), const Offset(0, -260));
    await settle(tester);
  });

  // ---------------------------------------------------------- interactions

  testWidgets('desktop icons move with the mouse and stay where they are put', (tester) async {
    final app = await boot(tester, tablet, experience: Experience.desktop);
    final before = tester.getCenter(find.text('Plan.md'));
    final mouse = await tester.startGesture(before - const Offset(0, 30), kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await mouse.moveBy(const Offset(-40, 12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await settle(tester);
    final after = tester.getCenter(find.text('Plan.md'));
    expect(after.dx, lessThan(before.dx - 250));
    expect(app.settings.desktopIcons, contains('file:Plan.md'));
    await finish(tester);
  });

  testWidgets('a click selects, a double click opens, a box selects several', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    final desktop = desktopOf(tester);
    final icon = tester.getCenter(find.text('Projects')) - const Offset(0, 30);
    await tester.tapAt(icon, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(desktop.windows, isEmpty);
    await tester.tapAt(icon, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(desktop.windows.single.app, AppId.files);
    desktop.close(desktop.windows.single.id);
    await settle(tester);

    // A box drawn over the first column, then Move to Trash is offered for
    // all of it.
    final mouse = await tester.startGesture(const Offset(1060, 500), kind: PointerDeviceKind.mouse);
    await mouse.moveTo(const Offset(1150, 300));
    await tester.pump();
    await mouse.moveTo(const Offset(1275, 45));
    await tester.pump();
    await mouse.up();
    await settle(tester);
    await tester.tapAt(icon, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(find.textContaining(RegExp(r'^\d+ items$')), findsWidgets);
    await finish(tester);
  });

  testWidgets('Finder selects with a mouse and opens with a double click', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.files, tablet);
    final documents = find.descendant(of: find.byType(GridView), matching: find.text('Documents'));
    await tester.tap(documents, kind: PointerDeviceKind.mouse);
    await settle(tester, frames: 2);
    expect(find.textContaining('1 of'), findsWidgets);
    await tester.tap(documents, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await settle(tester);
    expect(find.text('This folder is empty'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('dragging a window follows the pointer without rebuilding the desktop', (tester) async {
    await boot(tester, tablet, experience: Experience.desktop);
    await open(tester, AppId.terminal, tablet);
    final desktop = desktopOf(tester);
    final window = desktop.windows.single;
    var rebuilds = 0;
    void count() => rebuilds++;
    final start = window.rect.topLeft + const Offset(300, 18);
    final mouse = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(12, 6));
    await tester.pump();
    desktop.addListener(count);
    final from = window.rect.topLeft;
    for (var i = 0; i < 20; i++) {
      await mouse.moveBy(const Offset(5, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(window.rect.topLeft - from, const Offset(100, 60));
    expect(rebuilds, 0);
    desktop.removeListener(count);
    await mouse.up();
    await settle(tester);
    await finish(tester);
  });
}
