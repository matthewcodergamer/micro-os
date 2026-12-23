import 'linux_share.dart';

/// No browser, so no in-tab Linux machine (see linux_vm_web.dart).
abstract final class LinuxVm {
  static bool get available => false;
  static bool get crashedBefore => false;
  static bool get smallMemory => false;
  static String get status => 'off';
  static String get kind => '';
  static bool get resumed => false;
  static Future<void> start({bool agents = false}) async => throw UnsupportedError('No browser');
  static int attach() => 0;
  static void detach(int terminal) {}
  static String screen(int terminal) => '';
  static void Function() onData(int terminal, void Function(String text) fn) => () {};
  static void Function() onStatus(void Function(String status, String? detail) fn) => () {};
  static void send(int terminal, String text) {}
  static void resize(int terminal, int rows, int cols) {}
  static void run(int terminal, String command) {}
  static void share(LinuxShare Function(ShareGuest guest) create) {}
}
