import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/system_controls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('microos/system-test');
  final calls = <MethodCall>[];
  var wifiAllowed = true;
  var wifi = false;

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'state':
          return <String, Object?>{
            'wifiEnabled': wifi,
            'onWifi': wifi,
            'onCellular': !wifi,
            'vpnActive': false,
            'bluetoothAvailable': true,
            'bluetoothEnabled': true,
            'bluetoothPaired': <String>['Buds', 'Car'],
            'volume': 0.4,
            'brightness': 0.7,
            'brightnessIsSystem': true,
          };
        case 'setWifi':
          if (!wifiAllowed) return false;
          wifi = (call.arguments as Map)['on'] as bool;
          return true;
        default:
          return true;
      }
    });
  });

  test('reads the real phone state', () async {
    final controls = SystemControls(channel: channel);
    await controls.refresh();
    expect(controls.available, isTrue);
    expect(controls.bluetoothEnabled, isTrue);
    expect(controls.bluetoothPaired, <String>['Buds', 'Car']);
    expect(controls.volume, 0.4);
    expect(controls.onCellular, isTrue);
  });

  test('a switch Android allows changes the radio; a refused one opens the panel', () async {
    final controls = SystemControls(channel: channel);
    wifiAllowed = true;
    expect(await controls.setWifi(true), isTrue);
    expect(wifi, isTrue);
    expect(calls.where((c) => c.method == 'openPanel'), isEmpty);

    wifiAllowed = false;
    expect(await controls.setWifi(false), isFalse);
    expect(wifi, isTrue, reason: 'nothing pretends the switch happened');
    final panel = calls.lastWhere((c) => c.method == 'openPanel');
    expect((panel.arguments as Map)['panel'], 'wifi');
    expect(controls.note, isNotNull);
  });
}
