import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('the permission reminder waits a week after setup is dismissed',
      () async {
    final store = SettingsStore();
    await store.load();

    // Before the first setup, the reminder must not compete with onboarding.
    expect(store.permissionsOnboarded, isFalse);
    expect(store.permissionsReminderDue(), isFalse);

    await store.completePermissionsOnboarding();
    expect(store.permissionsOnboarded, isTrue);
    expect(store.permissionsReminderDue(), isFalse);

    final eightDaysLater = DateTime.now().add(const Duration(days: 8));
    expect(store.permissionsReminderDue(now: eightDaysLater), isTrue);
  });

  test('a reminder records when it was shown and how often', () async {
    final store = SettingsStore();
    await store.load();
    await store.completePermissionsOnboarding();

    await store.notePermissionsPrompt();
    expect(store.permissionsPromptCount, 1);
    expect(store.permissionsReminderDue(), isFalse);

    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.permissionsPromptCount, 1);
    expect(reloaded.permissionsPromptedAt, isNotNull);
  });

  test('the WireGuard tunnel name survives a restart', () async {
    final store = SettingsStore();
    await store.load();
    await store.setVpnWireGuardTunnel('  Proton  ');
    expect(store.vpnWireGuardTunnel, 'Proton');

    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.vpnWireGuardTunnel, 'Proton');
  });
}
