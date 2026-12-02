import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'settings_store.dart';

/// An installed app that can provide a VPN.
class VpnApp {
  const VpnApp({required this.package, required this.label, required this.vpnService});

  final String package;
  final String label;

  /// True when the app advertises an Android VpnService.
  final bool vpnService;
}

/// Real Android VPN state for Control Center.
///
/// Android exposes whether a VPN is up and which apps can provide one, but it
/// deliberately forbids one app from switching another app's tunnel. The one
/// supported exception is WireGuard's documented remote-control intent, so a
/// named WireGuard tunnel can be turned on and off here. Other VPN apps open
/// with one tap.
class VpnState extends ChangeNotifier {
  VpnState._();

  static final VpnState instance = VpnState._();
  static const MethodChannel _channel = MethodChannel('microos/vpn');

  SettingsStore? _settings;
  bool _loaded = false;
  bool _busy = false;
  bool _active = false;
  bool _wireGuardInstalled = false;
  bool _wireGuardPermission = false;
  List<VpnApp> _apps = const <VpnApp>[];

  bool get isSupported => Platform.isAndroid;
  bool get isLoaded => _loaded;
  bool get isBusy => _busy;
  bool get isActive => _active;
  bool get wireGuardInstalled => _wireGuardInstalled;
  bool get wireGuardPermission => _wireGuardPermission;
  List<VpnApp> get apps => _apps;

  String get wireGuardTunnel => _settings?.vpnWireGuardTunnel ?? '';

  Future<void> init(SettingsStore? settings) async {
    _settings = settings;
    if (!isSupported) {
      _loaded = true;
      return;
    }
    await refresh();
  }

  Future<void> refresh() async {
    if (!isSupported) return;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      if (raw == null) return;
      _active = raw['active'] == true;
      _wireGuardInstalled = raw['wireGuardInstalled'] == true;
      _wireGuardPermission = raw['wireGuardPermission'] == true;
      final apps = <VpnApp>[];
      final list = raw['apps'];
      if (list is List) {
        for (final item in list) {
          if (item is! Map) continue;
          final package = '${item['package'] ?? ''}';
          if (package.isEmpty) continue;
          apps.add(VpnApp(
            package: package,
            label: '${item['label'] ?? package}',
            vpnService: item['vpnService'] == true,
          ));
        }
      }
      _apps = List<VpnApp>.unmodifiable(apps);
      _loaded = true;
      notifyListeners();
    } catch (_) {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<void> setTunnel(String value) async {
    final settings = _settings;
    if (settings == null) return;
    await settings.setVpnWireGuardTunnel(value);
    notifyListeners();
  }

  /// Sends WireGuard's documented remote-control broadcast. The first use
  /// asks Android for the CONTROL_TUNNELS permission and WireGuard's own
  /// "Allow remote control apps" switch must be on.
  Future<bool> setWireGuard({required bool up}) async {
    if (!isSupported) return false;
    final tunnel = wireGuardTunnel.trim();
    if (tunnel.isEmpty) {
      throw StateError('Add the WireGuard tunnel name first.');
    }
    _busy = true;
    notifyListeners();
    try {
      final sent = await _channel.invokeMethod<bool>('setWireGuard', <String, Object>{
        'tunnel': tunnel,
        'up': up,
      });
      // WireGuard changes the tunnel asynchronously; give it a moment so the
      // Control Center circle reflects the new state when it closes.
      await Future<void>.delayed(const Duration(milliseconds: 900));
      await refresh();
      return sent == true;
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'WireGuard did not accept the command.');
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> requestWireGuardPermission() async {
    if (!isSupported) return false;
    try {
      final sent =
          await _channel.invokeMethod<bool>('requestWireGuardPermission');
      return sent == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openApp(String package) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('openApp', <String, Object>{'package': package});
    } catch (_) {
      // The sheet shows the Play Store fallback itself.
    }
  }

  Future<void> openSettings() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('openSettings');
    } catch (_) {
      // Nothing else to do.
    }
  }
}
