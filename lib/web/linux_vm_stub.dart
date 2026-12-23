import 'linux_share.dart';

/// No browser, so no in-tab Linux machine (see linux_vm_web.dart).
abstract final class LinuxVm {
  static bool get available => false;
  static bool get crashedBefore => false;
  static bool get smallMemory => false;
  static String get status => 'off';
  static String get kind => '';
  static bool get resumed => false;
  static void wants(int rows, int cols) {}
  static void stir() {}
  static Future<void> start({String kind = 'base'}) async => throw UnsupportedError('No browser');
  static bool covers(String kind) => false;
  static int attach({String? program}) => 0;
  static String program(int terminal) => '';
  static void detach(int terminal) {}
  static String screen(int terminal) => '';
  static void Function() onData(int terminal, void Function(String text) fn) => () {};
  static void Function() onStatus(void Function(String status, String? detail) fn) => () {};
  static void send(int terminal, String text) {}
  static void resize(int terminal, int rows, int cols) {}
  static void run(int terminal, String command) {}
  static void share(LinuxShare Function(ShareGuest guest) create) {}
}
