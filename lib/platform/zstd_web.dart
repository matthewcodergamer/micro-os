import 'dart:typed_data';

/// Browser stand-in for zstd_dart (dart:ffi). The browser edition never
/// unpacks the Linux image, so this is only here to let the code compile.
class ZstdStreamDecoder {
  ZstdStreamDecoder({int maxDecompressedMessageSize = 0});

  Uint8List feed(Uint8List input) => throw UnsupportedError('zstd is not available in the browser');
  void finish() {}
  bool get isFrameComplete => false;
  void dispose() {}
}
