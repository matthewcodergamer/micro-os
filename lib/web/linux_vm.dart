// The browser edition's real Linux machine; a stub where there is no browser
// (unit tests on the Dart VM).
export 'linux_vm_stub.dart' if (dart.library.js_interop) 'linux_vm_web.dart';
