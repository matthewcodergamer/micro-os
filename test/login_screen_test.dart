import 'package:flutter/material.dart';
import 'package:micro_os/services/settings_store.dart';
import 'package:micro_os/ui/login_screen.dart';

import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'animated login screen continues when no password is configured',
    (tester) async {
      final settings = SettingsStore();
      var unlocked = false;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            settings: settings,
            onUnlock: () => unlocked = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Swipe up to unlock'), findsOneWidget);
      expect(find.text('Unlock'), findsOneWidget);
      await tester.tap(find.text('Unlock'));
      await tester.pump();

      expect(unlocked, isTrue);
      settings.dispose();
    },
  );

  testWidgets('a swipe that arrives as one big move unlocks', (tester) async {
    final settings = SettingsStore();
    var unlocked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(settings: settings, onUnlock: () => unlocked = true),
      ),
    );
    await tester.pumpAndSettle();

    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final finger = await tester.startGesture(Offset(size.width / 2, size.height * 0.95));
    await finger.moveBy(Offset(0, -size.height * 0.6));
    await finger.up();
    await tester.pumpAndSettle();
    expect(unlocked, isTrue);

    // A small slip does not.
    unlocked = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(settings: settings, onUnlock: () => unlocked = true),
      ),
    );
    await tester.pumpAndSettle();
    final slip = await tester.startGesture(Offset(size.width / 2, size.height * 0.95));
    await slip.moveBy(Offset(0, -size.height * 0.08));
    await tester.pump(const Duration(milliseconds: 300));
    await slip.up();
    await tester.pumpAndSettle();
    expect(unlocked, isFalse);
    settings.dispose();
  });

  testWidgets('password field is shown right away, like macOS', (
    tester,
  ) async {
    final settings = SettingsStore()..loginPassword = 'test-password';

    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(settings: settings, onUnlock: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Enter Password'), findsOneWidget);
    expect(find.text('Your password is required to unlock'), findsOneWidget);

    // The round "?" swaps in a hint.
    await tester.tap(find.byTooltip('Password help'));
    await tester.pump();
    expect(find.text('Use the password you set in System Settings → Users.'), findsOneWidget);
    settings.dispose();
  });

  testWidgets(
    'password login rejects wrong input and accepts the saved password',
    (tester) async {
      final settings = SettingsStore()..loginPassword = 'microos-test-password';
      var unlocked = false;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            settings: settings,
            onUnlock: () => unlocked = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'wrong-password');
      await tester.tap(find.byTooltip('Unlock Misty OS'));
      // Let the error message and the shake settle before tapping again: the
      // button moves while the panel animates.
      await tester.pumpAndSettle();

      expect(find.text('Incorrect password. Try again.'), findsOneWidget);
      expect(unlocked, isFalse);

      await tester.enterText(find.byType(TextField), 'microos-test-password');
      await tester.tap(find.byTooltip('Unlock Misty OS'));
      await tester.pumpAndSettle();

      expect(unlocked, isTrue);
      settings.dispose();
    },
  );

  testWidgets('password visibility control appears once typing starts', (
    tester,
  ) async {
    final settings = SettingsStore()..loginPassword = 'test-password';

    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(settings: settings, onUnlock: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Show password'), findsNothing);
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.pump();

    expect(find.byTooltip('Show password'), findsOneWidget);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();

    expect(find.byTooltip('Hide password'), findsOneWidget);
    settings.dispose();
  });
}
