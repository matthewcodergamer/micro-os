import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/rootfs_extractor.dart';

/// Runs the real parallel unpacker (background isolates, zstd, tar) against
/// two small parts embedded at offsets inside one file, the way the parts sit
/// inside the APK on a phone.
void main() {
  test('unpacks every part in parallel from byte ranges of one file', () async {
    final zstd = await Process.run('sh', <String>['-c', 'command -v zstd']);
    if (zstd.exitCode != 0) {
      print('skipped: zstd is not installed on this machine');
      return;
    }
    final tmp = await Directory.systemTemp.createTemp('rootfs-extractor');
    addTearDown(() => tmp.delete(recursive: true));

    // Two disjoint trees, like two parts of the image.
    final random = Random(7);
    final sources = <Directory>[];
    for (var part = 0; part < 2; part++) {
      final source = Directory('${tmp.path}/src$part');
      for (var i = 0; i < 40; i++) {
        final file = File('${source.path}/usr/part$part/dir${i % 5}/file$i.bin');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(List<int>.generate(1000 + random.nextInt(60000), (_) => random.nextInt(256)));
      }
      await Link('${source.path}/usr/part$part/link').create('dir0/file0.bin');
      sources.add(source);
    }

    // Pack each tree, then embed both archives inside one "APK" file with
    // junk around them.
    final apk = File('${tmp.path}/fake.apk');
    final sink = apk.openWrite();
    final slices = <ArchiveSlice>[];
    var offset = 0;
    for (var part = 0; part < sources.length; part++) {
      final tar = '${tmp.path}/part$part.tar';
      final packed = await Process.run('tar', <String>['-cf', tar, '-C', sources[part].path, '.']);
      expect(packed.exitCode, 0, reason: '${packed.stderr}');
      final compressed = await Process.run('zstd', <String>['-q', '-f', tar, '-o', '$tar.zst']);
      expect(compressed.exitCode, 0, reason: '${compressed.stderr}');
      final junk = List<int>.generate(777 + part, (_) => random.nextInt(256));
      sink.add(junk);
      offset += junk.length;
      final bytes = await File('$tar.zst').readAsBytes();
      sink.add(bytes);
      slices.add(ArchiveSlice(
        path: apk.path,
        offset: offset,
        length: bytes.length,
        expandedBytes: await File(tar).length(),
        name: 'part$part',
      ));
      offset += bytes.length;
    }
    sink.add(List<int>.filled(4096, 0));
    await sink.close();

    final destination = Directory('${tmp.path}/out');
    await destination.create();
    var lastDone = 0;
    var lastTotal = 0;
    final finished = <int>[];
    try {
      await RootfsExtractor.extractAll(
        slices,
        destination.path,
        tarPath: 'tar',
        onProgress: (done, total) {
          lastDone = done;
          lastTotal = total;
        },
        onPartDone: finished.add,
      );
    } on Object catch (error) {
      final text = '$error';
      // flutter test on a machine without the native zstd build cannot run
      // the decoder; that is an environment gap, not an unpacker bug.
      if (text.contains('resolve native') || text.contains('dlopen') || text.contains('Failed to load dynamic library')) {
        print('skipped: native zstd is not available in this test environment: $text');
        return;
      }
      rethrow;
    }

    expect(lastTotal, slices.fold<int>(0, (sum, s) => sum + s.expandedBytes));
    expect(lastDone, lastTotal);
    expect(finished..sort(), <int>[0, 1]);
    for (var part = 0; part < sources.length; part++) {
      final diff = await Process.run('diff', <String>['-r', '--no-dereference', '${sources[part].path}/usr/part$part', '${destination.path}/usr/part$part']);
      expect(diff.exitCode, 0, reason: 'part $part differs: ${diff.stdout}${diff.stderr}');
    }
  });
}
