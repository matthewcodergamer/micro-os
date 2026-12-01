import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/image_clipboard.dart';

void main() {
  test('pasted picture names are timestamped and shell friendly', () {
    expect(
      ImageClipboard.fileName(DateTime(2026, 12, 1, 7, 35, 4)),
      'pasted-2026-12-01-073504.png',
    );
  });

  test('uniqueGuestPath keeps the first free name', () async {
    final directory = await Directory.systemTemp.createTemp('misty-paste');
    addTearDown(() => directory.delete(recursive: true));
    String? host(String guest) => guest == '/pics' ? directory.path : null;

    expect(
      await ImageClipboard.uniqueGuestPath(host, '/pics', 'shot.png'),
      '/pics/shot.png',
    );

    await File('${directory.path}/shot.png').writeAsBytes(<int>[1]);
    expect(
      await ImageClipboard.uniqueGuestPath(host, '/pics', 'shot.png'),
      '/pics/shot-2.png',
    );

    await File('${directory.path}/shot-2.png').writeAsBytes(<int>[2]);
    expect(
      await ImageClipboard.uniqueGuestPath(host, '/pics', 'shot.png'),
      '/pics/shot-3.png',
    );
  });

  test('uniqueGuestPath falls back to the guest path without a host', () async {
    expect(
      await ImageClipboard.uniqueGuestPath((_) => null, '/pics', 'shot.png'),
      '/pics/shot.png',
    );
  });
}
