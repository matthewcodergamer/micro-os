import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// The Android permissions Misty OS actually uses.
///
/// Storage is the important one: the Linux guest's shared folders
/// (`/mnt/android`) and Finder's Phone location read the real shared storage,
/// so without it the phone's files are missing. Notifications keep the Linux
/// session visible; ignoring battery optimisations keeps a long build alive;
/// Bluetooth lets the Control Center tile talk to the radio.
enum SetupAccess { files, notifications, battery, bluetooth }

/// Reads and requests the Android permissions the shell needs.
///
/// The requests go through Android's own dialogs. On Android 11+ "All files
/// access" is a system settings page rather than a one-tap dialog, so the
/// onboarding explains that instead of pretending it is an ordinary prompt.
class PermissionsService extends ChangeNotifier {
  PermissionsService._();

  static final PermissionsService instance = PermissionsService._();

  bool _loaded = false;
  bool _busy = false;
  bool _android = false;
  int _sdkInt = 0;

  /// `tool/bootstrap_android.sh` pins targetSdk 28 (like Termux) so PRoot may
  /// exec binaries in app storage. Android's scoped "All files access" only
  /// applies from targetSdk 30, so the normal READ/WRITE permission is the one
  /// this build actually uses. Keep in step with the build script.
  static const int _targetSdk = 28;
  final Map<SetupAccess, PermissionStatus> _statuses =
      <SetupAccess, PermissionStatus>{};

  bool get isAndroid => _android;
  bool get isBusy => _busy;
  bool get loaded => _loaded;
  int get sdkInt => _sdkInt;

  /// "All files access" only exists for apps that target Android 11+. Misty
  /// OS pins targetSdk 28 (like Termux, so PRoot may exec its binaries), which
  /// keeps legacy shared-storage access through the normal READ/WRITE dialog.
  bool get needsAllFilesSettings => _sdkInt >= 30 && _targetSdk >= 30;

  Future<void> load() async {
    if (_loaded) return;
    _android = Platform.isAndroid;
    if (_android) {
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        _sdkInt = info.version.sdkInt;
      } catch (_) {
        _sdkInt = 0;
      }
    }
    _loaded = true;
    await refresh();
  }

  Future<void> refresh() async {
    if (!_android) {
      _loaded = true;
      notifyListeners();
      return;
    }
    for (final access in SetupAccess.values) {
      _statuses[access] = await _statusFor(access);
    }
    notifyListeners();
  }

  PermissionStatus statusOf(SetupAccess access) =>
      _statuses[access] ?? PermissionStatus.denied;

  bool isGranted(SetupAccess access) => statusOf(access).isGranted;

  /// True when Android will no longer show its normal allow dialog.
  bool isBlocked(SetupAccess access) => statusOf(access).isPermanentlyDenied;

  /// The permission behind each card, or null for a special access.
  Permission? permissionFor(SetupAccess access) {
    switch (access) {
      case SetupAccess.files:
        return needsAllFilesSettings
            ? Permission.manageExternalStorage
            : Permission.storage;
      case SetupAccess.notifications:
        return Permission.notification;
      case SetupAccess.battery:
        return Permission.ignoreBatteryOptimizations;
      case SetupAccess.bluetooth:
        return Permission.bluetoothConnect;
    }
  }

  Future<PermissionStatus> _statusFor(SetupAccess access) async {
    try {
      if (access == SetupAccess.bluetooth &&
          (_sdkInt == 0 || _sdkInt == 30)) {
        // Below Android 12 Bluetooth connect is granted at install time.
        return PermissionStatus.granted;
      }
      if (access == SetupAccess.notifications &&
          (_sdkInt == 0 || _sdkInt == 32)) {
        // POST_NOTIFICATIONS only exists from Android 13.
        return PermissionStatus.granted;
      }
      if (access == SetupAccess.files) {
        // The scoped permission is denied for a legacy-target app; a granted
        // READ/WRITE permission is the real answer there.
        if (!needsAllFilesSettings) return Permission.storage.status;
        final scoped = await Permission.manageExternalStorage.status;
        if (scoped.isGranted) return scoped;
        return Permission.storage.status;
      }
      final permission = permissionFor(access);
      return permission == null
          ? PermissionStatus.denied
          : await permission.status;
    } catch (_) {
      return PermissionStatus.denied;
    }
  }

  /// Sends one Android permission request and updates the card.
  Future<PermissionStatus> request(SetupAccess access) async {
    if (!_android) return PermissionStatus.granted;
    final permission = permissionFor(access);
    if (permission == null) return PermissionStatus.denied;
    _setBusy(true);
    try {
      var status = await permission.request();
      _statuses[access] = await _statusFor(access);
      if (status.isGranted) _statuses[access] = status;
      return _statuses[access]!;
    } catch (_) {
      return _statuses[access] = await _statusFor(access);
    } finally {
      _setBusy(false);
    }
  }

  /// Requests everything that is still missing, one Android dialog at a time.
  Future<void> requestAll() async {
    for (final access in SetupAccess.values) {
      if (isGranted(access)) continue;
      await request(access);
    }
  }

  /// Opens the app's Android settings page for a blocked permission.
  Future<bool> openSettings(SetupAccess access) async {
    if (!_android) return false;
    if (access == SetupAccess.files && needsAllFilesSettings) {
      // The app-details page does not contain the All files access switch;
      // request() opens the correct system screen.
      await request(access);
      return true;
    }
    return openAppSettings();
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }
}
