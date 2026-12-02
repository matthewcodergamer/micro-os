import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One progress update while Android copies picked files into Misty OS.
class ImportProgress {
  const ImportProgress({
    required this.name,
    required this.files,
    required this.folders,
    required this.bytes,
  });

  final String name;
  final int files;
  final int folders;
  final int bytes;
}

/// What a finished Android import put in the folder.
class ImportSummary {
  const ImportSummary({
    required this.names,
    required this.files,
    required this.folders,
    required this.bytes,
  });

  final List<String> names;
  final int files;
  final int folders;
  final int bytes;

  int get total => files + folders;
}

/// Copies files and whole folders from Android's Storage Access Framework
/// into a guest folder.
///
/// The picker itself is a normal Android document picker, so any app that
/// exposes files can be a source (Downloads, Photos, Drive, a USB stick).
/// Folders are copied recursively by the native side, preserving structure.
class AndroidImportService {
  AndroidImportService._();

  static const MethodChannel _channel = MethodChannel('microos/import');
  static bool _handlerInstalled = false;
  static ValueChanged<ImportProgress>? _onProgress;

  static bool get isSupported => Platform.isAndroid;

  static void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final raw = call.arguments;
      if (raw is! Map) return;
      final callback = _onProgress;
      if (callback == null) return;
      callback(ImportProgress(
        name: '${raw['name'] ?? ''}',
        files: (raw['files'] as num?)?.toInt() ?? 0,
        folders: (raw['folders'] as num?)?.toInt() ?? 0,
        bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
      ));
    });
  }

  /// Opens the Android file picker. Multiple files of any type are allowed.
  static Future<List<String>?> pickFiles() async {
    if (!isSupported) return null;
    _ensureHandler();
    return _channel.invokeListMethod<String>('pickFiles');
  }

  /// Opens the Android folder picker. The tree is copied with its structure.
  static Future<String?> pickFolder() async {
    if (!isSupported) return null;
    _ensureHandler();
    return _channel.invokeMethod<String>('pickFolder');
  }

  /// Stops the copy at the next chunk. The native side deletes the item it was
  /// writing, so a cancelled import leaves nothing half-written.
  static Future<void> cancel() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {
      // The copy may already have finished.
    }
  }

  /// Copies [uris] into [destination], an Android filesystem path that backs
  /// the guest folder. [onProgress] is called from the native worker thread's
  /// messages; it runs on the UI isolate.
  static Future<ImportSummary> copy({
    required List<String> uris,
    required String destination,
    ValueChanged<ImportProgress>? onProgress,
  }) async {
    if (uris.isEmpty) {
      return const ImportSummary(names: <String>[], files: 0, folders: 0, bytes: 0);
    }
    _ensureHandler();
    _onProgress = onProgress;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('copy', <String, Object>{
        'uris': uris,
        'destination': destination,
      });
      if (raw == null) {
        throw StateError('Android did not return an import result.');
      }
      final names = (raw['names'] as List<Object?>? ?? const <Object?>[])
          .map((name) => '$name')
          .toList(growable: false);
      return ImportSummary(
        names: names,
        files: (raw['files'] as num?)?.toInt() ?? 0,
        folders: (raw['folders'] as num?)?.toInt() ?? 0,
        bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'The import failed.');
    } finally {
      _onProgress = null;
    }
  }
}

String formatImportBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
