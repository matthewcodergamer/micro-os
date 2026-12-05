import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'linux_runtime.dart';

/// Pictures the user picks on the phone to send along with a prompt, such as
/// reference designs or screenshots of a bug.
class ReferenceImages {
  ReferenceImages._();

  static const MethodChannel _channel = MethodChannel('microos/session');

  /// Where picked pictures are copied inside Linux.
  static const String guestDir = '/root/Pictures/References';

  /// Opens the phone's photo picker and copies the chosen pictures into
  /// [guestDir]. Returns their guest paths, or an empty list if the user
  /// cancelled.
  static Future<List<String>> pick(LinuxRuntime runtime, {int max = 10}) async {
    final hostDir = runtime.hostPathForGuest(guestDir);
    if (hostDir == null) throw StateError('Linux is not ready yet.');
    await Directory(hostDir).create(recursive: true);
    final copied = await _channel.invokeListMethod<String>(
      'pickImages',
      <String, Object>{'destDir': hostDir, 'max': max},
    );
    return <String>[
      for (final host in copied ?? const <String>[]) p.posix.join(guestDir, p.basename(host)),
    ];
  }
}
