/// Browser start-up: installs Misty's browser file system and returns the
/// browser runtime. Only the web build has a real implementation.
library;

export 'web_boot_stub.dart' if (dart.library.js_interop) 'web_boot_web.dart';
