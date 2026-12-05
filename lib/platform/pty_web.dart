import 'dart:io' show ProcessSignal;
import 'dart:typed_data';

/// Browser stand-in for flutter_pty's `Pty`, which needs dart:ffi. Real
/// processes do not exist in a browser tab; the web runtime supplies its own
/// implementations of this interface (the built-in shell).
abstract class Pty {
  factory Pty.start(
    String executable, {
    List<String> arguments = const <String>[],
    String? workingDirectory,
    Map<String, String>? environment,
    int rows = 25,
    int columns = 80,
    bool ackRead = false,
  }) =>
      throw UnsupportedError('Programs cannot be started in the browser edition of Misty OS');

  String get executable;
  List<String> get arguments;
  Stream<Uint8List> get output;
  Future<int> get exitCode;
  int get pid;
  void write(Uint8List data);
  void resize(int rows, int cols);
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
  void ackRead();
}
