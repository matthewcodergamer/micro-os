/// No browser, so no in-tab Linux machine (see linux_vm_web.dart).
abstract final class LinuxVm {
  static bool get available => false;
  static String get status => 'off';
  static String get backlog => '';
  static Future<void> start({int memoryMb = 768}) async => throw UnsupportedError('No browser');
  static void Function() onData(void Function(String text) fn) => () {};
  static void Function() onStatus(void Function(String status, String? detail) fn) => () {};
  static void send(String text) {}
  static void resize(int rows, int cols) {}
  static void run(String command) {}
}
