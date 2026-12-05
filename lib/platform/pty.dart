/// The PTY type the app uses: flutter_pty's native pseudo-terminal on
/// Android, and an interface-only stand-in in the browser build (where the
/// Terminal talks to Misty's built-in web shell instead of a real process).
library;

export 'package:flutter_pty/flutter_pty.dart' if (dart.library.js_interop) 'pty_web.dart';
