import 'dart:io';

import 'package:flutter/services.dart';

/// Pictures on the Android clipboard, for the guest apps.
///
/// Android keeps an image on the clipboard as a `content://` URI, not text, so
/// Dart's [Clipboard] API cannot see it. The native side reads the URI,
/// decodes it to PNG and writes it into the guest; copying works the other way
/// through a FileProvider URI, which every app can paste.
class ImageClipboard {
  ImageClipboard._();

  static const MethodChannel _channel = MethodChannel('microos/clipboard');

  /// `pasted-2026-12-01-073500.png`, the name used in Pictures/Pasted.
  static String fileName([DateTime? now]) {
    final t = now ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'pasted-${t.year}-${two(t.month)}-${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.png';
  }

  static Future<bool> hasImage() async {
    try {
      return await _channel.invokeMethod<bool>('hasImage') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Writes the clipboard picture to [hostPath] as a PNG. The caller owns the
  /// path: it is normally the host side of a guest path (see
  /// LinuxRuntime.hostPathForGuest), so the guest sees the same file.
  static Future<bool> saveTo(String hostPath) async {
    final file = File(hostPath);
    try {
      await file.parent.create(recursive: true);
      final saved = await _channel.invokeMethod<Object?>(
        'readImage',
        <String, String>{'path': hostPath},
      );
      return saved != null && await file.exists();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  /// Puts [hostPath] on the Android clipboard as a real image, ready to paste
  /// into Photos, a chat app or anywhere else.
  static Future<bool> copyFile(String hostPath) async {
    try {
      return await _channel.invokeMethod<bool>(
            'writeImage',
            <String, String>{'path': hostPath},
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// A guest path next to [directory] that does not exist yet.
  static Future<String> uniqueGuestPath(
    String? Function(String guestPath) hostPathForGuest,
    String directory,
    String name,
  ) async {
    final hostDir = hostPathForGuest(directory);
    if (hostDir == null) return '$directory/$name';
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final suffix = dot > 0 ? name.substring(dot) : '';
    var candidate = '$directory/$name';
    var host = File('$hostDir/$name');
    var index = 2;
    while (await host.exists()) {
      candidate = '$directory/$stem-$index$suffix';
      host = File('$hostDir/$stem-$index$suffix');
      index++;
    }
    return candidate;
  }
}
