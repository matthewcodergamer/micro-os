import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/shell_mode.dart';
import 'package:micro_os/models/window_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import 'harness.dart';

/// Finger scrolling in the real Terminal window, inside the real phone shell,
/// so a gesture that some other part of the shell swallows shows up here.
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

  Future<PreviewApp> openTerminal(WidgetTester tester, {required bool desktop}) async {
    const device = DeviceProfile.phonePortrait;
    device.apply(tester);
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    final app = PreviewApp.create(rootfs);
    app.settings
      ..shellMode = desktop ? ShellMode.desktop : ShellMode.mobile
      ..cursorMode = false;
    await tester.pumpWidget(app.build());
    await settle(tester);
    desktopOf(tester).unlock();
    await settle(tester);
    desktopOf(tester).open(AppId.terminal, screen: device.size);
    await settle(tester, frames: 10);
    return app;
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  /// The Terminal tab's program (not Finder's short-lived listings).
  FakePty terminalPty(PreviewApp app) =>
      app.runtime.ptys.lastWhere((pty) => !pty.arguments.join(' ').contains('microos-finder'));

  Offset terminalCenter(WidgetTester tester) => tester.getCenter(find.byType(TerminalView).last);

  /// Becomes a full-screen app that reads the mouse, like OpenCode.
  void startFullScreenApp(FakePty pty) {
    pty.echo = false;
    final lines = StringBuffer('\x1b[?1049h\x1b[?1000h\x1b[?1002h\x1b[?1006h\x1b[H');
    for (var i = 1; i <= 30; i++) {
      lines.write('conversation line $i\r\n');
    }
    pty.emit(lines.toString());
  }

  for (final desktop in <bool>[false, true]) {
    final mode = desktop ? 'desktop shell' : 'phone shell';

    testWidgets('a finger swipe scrolls OpenCode ($mode)', (tester) async {
      final app = await openTerminal(tester, desktop: desktop);
      final pty = terminalPty(app);
      startFullScreenApp(pty);
      await settle(tester, frames: 4);
      pty.written.clear();

      // Finger moves down: earlier lines come into view = wheel up (SGR 64).
      await tester.dragFrom(terminalCenter(tester), const Offset(0, 220), touchSlopY: 20);
      await settle(tester, frames: 4);
      expect(pty.writtenText, contains('\x1b[<64;'), reason: 'swipe down sent: ${pty.writtenText.codeUnits}');

      pty.written.clear();
      // A quick upward fling keeps scrolling toward newer lines (SGR 65).
      await tester.flingFrom(terminalCenter(tester), const Offset(0, -260), 2400);
      await settle(tester, frames: 6);
      expect(pty.writtenText, contains('\x1b[<65;'));
      await finish(tester);
    });

    testWidgets('a finger swipe scrolls the shell scrollback ($mode)', (tester) async {
      final app = await openTerminal(tester, desktop: desktop);
      final pty = terminalPty(app);
      final out = StringBuffer();
      for (var i = 1; i <= 200; i++) {
        out.write('output line $i\r\n');
      }
      pty.emit(out.toString());
      await settle(tester, frames: 4);

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(TerminalView).last, matching: find.byType(Scrollable)).first,
      );
      final bottom = scrollable.position.pixels;
      expect(bottom, greaterThan(0), reason: 'scrollback should start at the bottom');
      await tester.dragFrom(terminalCenter(tester), const Offset(0, 300), touchSlopY: 20);
      await settle(tester, frames: 4);
      expect(scrollable.position.pixels, lessThan(bottom - 100));
      await finish(tester);
    });
  }

  testWidgets('a mouse wheel scrolls OpenCode', (tester) async {
    final app = await openTerminal(tester, desktop: false);
    final pty = terminalPty(app);
    startFullScreenApp(pty);
    await settle(tester, frames: 4);
    pty.written.clear();
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(terminalCenter(tester)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -120)));
    await settle(tester, frames: 2);
    expect(pty.writtenText, contains('\x1b[<64;'));
    await finish(tester);
  });
}
