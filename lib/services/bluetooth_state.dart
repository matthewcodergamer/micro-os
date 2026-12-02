import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone's Bluetooth radio, as Android reports it.
///
/// The Control Center must show the real state: Android 13+ does not let a
/// normal app flip the radio silently, so [requestEnable] opens the system
/// "Turn on Bluetooth?" dialog and [openSettings] takes the user to the
/// Bluetooth page where it can be switched off or paired. The native side
/// pushes every `ACTION_STATE_CHANGED` back here, so the icon follows changes
/// made from Quick Settings or another app while Control Center is open.
class BluetoothState extends ChangeNotifier {
  BluetoothState._();

  static final BluetoothState instance = BluetoothState._();

  static const MethodChannel _channel = MethodChannel('microos/bluetooth');

  String _state = 'unknown';
  bool _listening = false;

  /// `on`, `off`, `turningOn`, `turningOff`, `unauthorized` or `unsupported`.
  String get state => _state;

  bool get isOn => _state == 'on' || _state == 'turningOn';
  bool get isBusy => _state == 'turningOn' || _state == 'turningOff';
  bool get isAvailable => _state != 'unsupported';

  String get label => switch (_state) {
        'on' => 'On',
        'turningOn' => 'Turning on…',
        'turningOff' => 'Turning off…',
        'unauthorized' => 'Permission needed',
        'unsupported' => 'Unavailable',
        _ => 'Off',
      };

  /// Starts listening for native state changes and reads the current state.
  /// Safe to call from every Control Center build: the handler is installed
  /// once and the native query is cheap.
  Future<void> init() async {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'stateChanged') {
          final next = call.arguments;
          if (next is String) _set(next);
        }
      });
    }
    await refresh();
  }

  Future<void> refresh() async {
    try {
      final next = await _channel.invokeMethod<String>('state');
      _set(next ?? 'off');
    } on MissingPluginException {
      _set('unsupported');
    } on PlatformException {
      _set('off');
    }
  }

  /// Shows Android's enable dialog. Returns false when the platform has no
  /// Bluetooth radio or the request could not be started.
  Future<bool> requestEnable() async {
    try {
      final ok = await _channel.invokeMethod<bool>('requestEnable');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> openSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } on MissingPluginException {
      // Not Android.
    } on PlatformException {
      // The settings app is unavailable; leave the current state.
    }
  }

  void _set(String next) {
    if (next == _state) return;
    _state = next;
    notifyListeners();
  }
}
