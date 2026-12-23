import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Real phone controls for Control Center: Wi-Fi, Bluetooth, media volume,
/// brightness and the VPN status. Android decides what an app may switch:
/// when it refuses, [setWifi]/[setBluetooth] open the system panel instead
/// and return false, so the UI never shows a toggle that did not happen.
class SystemControls extends ChangeNotifier {
  SystemControls({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('microos/system');

  final MethodChannel _channel;
  Timer? _poll;
  int _listeners = 0;

  bool available = false;
  bool wifiEnabled = false;
  bool onWifi = false;
  bool onCellular = false;
  bool vpnActive = false;
  bool bluetoothAvailable = false;
  bool? bluetoothEnabled;
  String? bluetoothName;
  List<String> bluetoothPaired = const <String>[];
  double volume = 0.5;
  double brightness = 0.5;
  bool brightnessIsSystem = true;

  /// What the last switch attempt said, for a one-line note under the tiles.
  String? note;

  /// Refreshes every couple of seconds while someone is looking.
  void watch() {
    _listeners++;
    if (_listeners == 1) {
      unawaited(refresh());
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(refresh()));
    }
  }

  void unwatch() {
    _listeners = (_listeners - 1).clamp(0, 1 << 20);
    if (_listeners == 0) {
      _poll?.cancel();
      _poll = null;
    }
  }

  Future<void> refresh() async {
    if (kIsWeb) return;
    try {
      final state = await _channel.invokeMapMethod<String, Object?>('state');
      if (state == null) return;
      apply(state);
    } on MissingPluginException {
      available = false;
    } catch (_) {
      // Keep the last values.
    }
    notifyListeners();
  }

  @visibleForTesting
  void apply(Map<String, Object?> state) {
    available = true;
    wifiEnabled = state['wifiEnabled'] == true;
    onWifi = state['onWifi'] == true;
    onCellular = state['onCellular'] == true;
    vpnActive = state['vpnActive'] == true;
    bluetoothAvailable = state['bluetoothAvailable'] == true;
    bluetoothEnabled = state['bluetoothEnabled'] as bool?;
    bluetoothName = state['bluetoothName'] as String?;
    bluetoothPaired = ((state['bluetoothPaired'] as List<Object?>?) ?? const <Object?>[]).whereType<String>().toList();
    volume = ((state['volume'] as num?) ?? volume).toDouble().clamp(0.0, 1.0);
    brightness = ((state['brightness'] as num?) ?? brightness).toDouble().clamp(0.0, 1.0);
    brightnessIsSystem = state['brightnessIsSystem'] != false;
  }

  Future<bool> setWifi(bool on) => _switch('setWifi', on, 'wifi', on ? 'Wi-Fi' : 'Wi-Fi off');

  Future<bool> setBluetooth(bool on) => _switch('setBluetooth', on, 'bluetooth', 'Bluetooth');

  Future<bool> _switch(String method, bool on, String panel, String label) async {
    bool ok = false;
    try {
      ok = await _channel.invokeMethod<bool>(method, <String, Object>{'on': on}) ?? false;
    } catch (_) {}
    if (ok) {
      note = null;
      // The radio takes a moment; poll a few times so the tile settles.
      for (final ms in <int>[300, 900, 1800]) {
        Timer(Duration(milliseconds: ms), () => unawaited(refresh()));
      }
    } else {
      note = 'Android asked to change $label in its own panel.';
      await openPanel(panel);
    }
    notifyListeners();
    return ok;
  }

  /// Switches the phone's flashlight; false when it has none.
  Future<bool> setTorch(bool on) => _try('torch', <String, Object>{'on': on});

  /// Opens the phone's own camera app.
  Future<bool> openCamera() => _try('openCamera');

  Future<bool> _try(String method, [Map<String, Object>? arguments]) async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setVolume(double value) async {
    volume = value.clamp(0.0, 1.0);
    notifyListeners();
    try {
      await _channel.invokeMethod<bool>('setVolume', <String, Object>{'value': volume});
    } catch (_) {}
  }

  Future<void> setBrightness(double value) async {
    brightness = value.clamp(0.02, 1.0);
    brightnessIsSystem = false;
    notifyListeners();
    try {
      await _channel.invokeMethod<bool>('setBrightness', <String, Object>{'value': brightness});
    } catch (_) {}
  }

  /// Hands brightness back to Android's own setting.
  Future<void> useSystemBrightness() async {
    brightnessIsSystem = true;
    try {
      await _channel.invokeMethod<bool>('setBrightness', <String, Object>{'value': -1.0});
    } catch (_) {}
    await refresh();
  }

  Future<void> openPanel(String panel) async {
    try {
      await _channel.invokeMethod<bool>('openPanel', <String, Object>{'panel': panel});
    } catch (_) {}
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

/// The app-wide instance (Control Center opens and closes often).
final SystemControls systemControls = SystemControls();
