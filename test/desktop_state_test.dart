import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/wallpapers.dart';
import 'package:micro_os/models/window_state.dart';
import 'package:micro_os/services/linux_runtime.dart';
import 'package:micro_os/state/desktop_state.dart';

void main() {
  group('DesktopState geometry', () {
    test('a window opened before the screen is measured is never zero-sized',
        () {
      final desktop = DesktopState(LinuxRuntime());

      final window = desktop.open(AppId.files);

      expect(window.rect.width, greaterThan(0));
      expect(window.rect.height, greaterThan(0));
      expect(window.rect.left.isFinite, isTrue);
      expect(window.rect.top.isFinite, isTrue);

      desktop.dispose();
    });

    test('a compact screen pins the window to the usable area', () {
      final desktop = DesktopState(LinuxRuntime());

      final window = desktop.open(AppId.settings, screen: const Size(420, 880));

      expect(window.maximized, isTrue);
      expect(window.rect.width, 420);
      expect(window.rect.top, desktop.topReserve);
      // Down to the strip the shell keeps for the home indicator.
      expect(window.rect.bottom, 880 - desktop.bottomReserve);

      desktop.dispose();
    });

    test('rotation clamps a floating window back inside the usable area', () {
      final desktop = DesktopState(LinuxRuntime());
      desktop.syncToScreen(const Size(1200, 800));

      final window = desktop.open(AppId.terminal, screen: const Size(1200, 800));
      expect(window.maximized, isFalse);

      desktop.syncToScreen(const Size(1000, 700));
      expect(window.rect.right, lessThanOrEqualTo(1000));
      expect(window.rect.bottom, lessThanOrEqualTo(700));

      desktop.dispose();
    });
  });

  group('Window manager', () {
    test('focusing the front window does not rebuild the desktop', () {
      final desktop = DesktopState(LinuxRuntime());
      desktop.syncToScreen(const Size(1200, 800));
      final window = desktop.open(AppId.terminal, screen: const Size(1200, 800));
      var notifications = 0;
      desktop.addListener(() => notifications++);

      desktop.focus(window.id);
      desktop.focus(window.id);

      expect(notifications, 0);
      desktop.dispose();
    });

    test('going home steps every window aside but keeps it running', () {
      final desktop = DesktopState(LinuxRuntime());
      const screen = Size(412, 915);
      desktop.syncToScreen(screen);
      desktop.open(AppId.terminal, screen: screen);
      desktop.open(AppId.notes, screen: screen);
      expect(desktop.focused, isNotNull);

      desktop.goHome();

      expect(desktop.focused, isNull);
      expect(desktop.windows, hasLength(2));
      expect(desktop.windows.every((w) => w.minimized), isTrue);
      desktop.dispose();
    });

    test('new windows cascade instead of stacking exactly on top', () {
      final desktop = DesktopState(LinuxRuntime());
      const screen = Size(1280, 800);
      desktop.syncToScreen(screen);
      final first = desktop.open(AppId.terminal, screen: screen);
      final second = desktop.open(AppId.files, screen: screen);

      expect(second.rect.topLeft, isNot(first.rect.topLeft));
      expect(second.rect.left, greaterThan(first.rect.left));
      desktop.dispose();
    });

    test('snapping tiles a window to half the screen and dragging restores it', () {
      final desktop = DesktopState(LinuxRuntime());
      const screen = Size(1280, 800);
      desktop.syncToScreen(screen);
      final window = desktop.open(AppId.notes, screen: screen);
      final floating = window.rect.size;

      desktop.snap(window.id, SnapZone.left, screen);
      expect(window.rect.left, 0);
      expect(window.rect.width, closeTo(640, 0.01));

      desktop.unsnap(window.id, Offset(window.rect.center.dx, window.rect.top + 10));
      expect(window.rect.size, floating);
      desktop.dispose();
    });

    test('a minimized window keeps its place in the window list', () {
      final desktop = DesktopState(LinuxRuntime());
      const screen = Size(1280, 800);
      desktop.syncToScreen(screen);
      final terminal = desktop.open(AppId.terminal, screen: screen);
      desktop.minimize(terminal.id);

      expect(desktop.ordered, contains(terminal));
      expect(desktop.focused, isNot(terminal));
      desktop.dispose();
    });
  });

  group('Wallpapers', () {
    test('the Valley photo is the default wallpaper', () {
      expect(kWallpapers.first.asset, 'assets/wallpapers/valley.jpg');
      expect(kDefaultWallpaperId, kWallpapers.first.id);
    });

    test('every wallpaper has a blurred glass copy and a unique id', () {
      final ids = <String>{};
      for (final wallpaper in kWallpapers) {
        expect(ids.add(wallpaper.id), isTrue, reason: wallpaper.id);
        expect(File(wallpaper.asset).existsSync(), isTrue, reason: wallpaper.asset);
        expect(File(wallpaper.blurAsset).existsSync(), isTrue, reason: wallpaper.blurAsset);
      }
    });

    test('an unknown wallpaper id falls back to the default', () {
      expect(wallpaperAssetFor('does-not-exist'), kWallpapers.first.asset);
    });
  });
}
