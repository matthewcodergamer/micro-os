import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:zstd_dart/zstd_dart.dart' if (dart.library.js_interop) '../platform/zstd_web.dart';

/// A zstd-compressed tar stream stored as a byte range of a file: one part of
/// the Linux image read in place from inside the APK, or a copied asset.
class ArchiveSlice {
  const ArchiveSlice({
    required this.path,
    required this.offset,
    required this.length,
    required this.expandedBytes,
    this.name = '',
  });

  final String path;
  final int offset;
  final int length;

  /// Size of the uncompressed tar stream, for progress.
  final int expandedBytes;
  final String name;
}

/// Unpacks the parts of the Linux image at the same time.
///
/// Each part gets its own background isolate (zstd decoding) and its own tar
/// process (file creation), so the decoder never blocks the UI and several
/// CPU cores and storage queues work at once. Unpacking hundreds of thousands
/// of small files is limited by per-file work, so this is several times faster
/// than one long stream on a phone.
class RootfsExtractor {
  RootfsExtractor._();

  static const int _inputChunk = 1024 * 1024;
  static const int _progressStep = 8 * 1024 * 1024;

  /// Extracts every slice into [destination]. [onProgress] gets the total
  /// number of uncompressed bytes handed to tar so far.
  static Future<void> extractAll(
    List<ArchiveSlice> slices,
    String destination, {
    String tarPath = '/system/bin/tar',
    required void Function(int done, int total) onProgress,
    void Function(int index)? onPartDone,
  }) async {
    final total = slices.fold<int>(0, (sum, slice) => sum + slice.expandedBytes);
    final done = List<int>.filled(slices.length, 0);
    final port = ReceivePort();
    final subscription = port.listen((message) {
      if (message is List && message.length == 2) {
        done[message[0] as int] = message[1] as int;
        onProgress(done.fold<int>(0, (a, b) => a + b), total);
      }
    });
    final sendPort = port.sendPort;
    try {
      await Future.wait<void>(<Future<void>>[
        for (var i = 0; i < slices.length; i++)
          _run(slices[i], destination, tarPath, i, sendPort).then((_) => onPartDone?.call(i)),
      ]);
    } finally {
      await subscription.cancel();
      port.close();
    }
    onProgress(total, total);
  }

  static Future<void> _run(
    ArchiveSlice slice,
    String destination,
    String tarPath,
    int index,
    SendPort progress,
  ) {
    return Isolate.run(
      () => extractSlice(slice, destination, tarPath, index, progress),
      debugName: 'rootfs-part-$index',
    );
  }

  /// Streams one slice through zstd into a tar process. Public for tests.
  static Future<void> extractSlice(
    ArchiveSlice slice,
    String destination,
    String tarPath,
    int index,
    SendPort? progress,
  ) async {
    final tar = await Process.start(
      tarPath,
      <String>['-x', '-f', '-', '-C', destination],
    );
    final errors = StringBuffer();
    final errorSubscription = tar.stderr.listen((data) {
      if (errors.length < 16384) errors.write(String.fromCharCodes(data));
    });
    final outputSubscription = tar.stdout.listen((_) {});
    final decoder = ZstdStreamDecoder(maxDecompressedMessageSize: 256 * 1024 * 1024);
    RandomAccessFile? input;
    var expanded = 0;
    var reported = 0;
    Future<void>? flushing;
    try {
      input = await File(slice.path).open();
      await input.setPosition(slice.offset);
      var remaining = slice.length;
      final buffer = Uint8List(_inputChunk);
      while (remaining > 0) {
        final count = await input.readInto(
          buffer,
          0,
          math.min(buffer.length, remaining),
        );
        if (count <= 0) {
          throw StateError('${slice.name}: the archive ended early');
        }
        remaining -= count;
        // Decode this chunk while tar is still writing the previous one.
        final decoded = decoder.feed(Uint8List.sublistView(buffer, 0, count));
        if (decoded.isEmpty) continue;
        // IOSink keeps a reference to what it is given until it is written,
        // so hand it its own copy rather than a decoder-owned buffer.
        final chunk = Uint8List.fromList(decoded);
        if (flushing != null) await flushing;
        tar.stdin.add(chunk);
        flushing = tar.stdin.flush();
        expanded += chunk.length;
        if (expanded - reported >= _progressStep) {
          reported = expanded;
          progress?.send(<int>[index, expanded]);
        }
      }
      decoder.finish();
      if (!decoder.isFrameComplete) {
        throw StateError('${slice.name}: the zstd frame is incomplete');
      }
      if (flushing != null) await flushing;
      await tar.stdin.close();
      final exitCode = await tar.exitCode;
      if (exitCode != 0) {
        throw StateError('${slice.name}: tar exited with code $exitCode: $errors');
      }
      progress?.send(<int>[index, expanded]);
    } catch (error) {
      try {
        tar.kill();
      } catch (_) {
        // Already gone.
      }
      // A full disk or a bad entry makes tar exit; its message says why.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final detail = errors.isEmpty ? '' : ' (tar: ${errors.toString().trim()})';
      throw StateError('$error$detail');
    } finally {
      await input?.close();
      decoder.dispose();
      await errorSubscription.cancel();
      await outputSubscription.cancel();
    }
  }
}
