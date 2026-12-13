import 'dart:js_interop';

/// The browser edition's real Linux machine: `window.mistyLinux` from
/// `web/linux/misty-linux.js` (v86_64 running Alpine Linux x86_64 in this
/// tab). Text crosses the serial line as one char per byte.
@JS('mistyLinux')
external _MistyLinux? get _mistyLinux;

extension type _MistyLinux._(JSObject _) implements JSObject {
  external String get status;
  external String get backlog;
  external JSPromise<JSAny?> start(JSAny? options);
  external JSFunction onData(JSFunction fn);
  external JSFunction onStatus(JSFunction fn);
  external void send(String text);
  external void resize(int rows, int cols);
  external void run(String command);
}

abstract final class LinuxVm {
  static bool get available => _mistyLinux != null;

  /// "off", "loading", "booting", "ready" or "failed".
  static String get status => _mistyLinux?.status ?? 'off';

  /// The console output so far, for a Terminal that attaches late.
  static String get backlog => _mistyLinux?.backlog ?? '';

  static Future<void> start({int memoryMb = 768}) async {
    await _mistyLinux!.start(<String, Object>{'memoryMb': memoryMb}.jsify()).toDart;
  }

  /// Serial output, one char per byte. Returns a function that unsubscribes.
  static void Function() onData(void Function(String text) fn) {
    final off = _mistyLinux!.onData(((JSString t) => fn(t.toDart)).toJS);
    return () => off.callAsFunction();
  }

  /// Status changes (see [status]) with an optional detail ("online").
  static void Function() onStatus(void Function(String status, String? detail) fn) {
    final off = _mistyLinux!.onStatus(((JSString s, JSAny? d) => fn(s.toDart, d?.dartify()?.toString())).toJS);
    return () => off.callAsFunction();
  }

  static void send(String text) => _mistyLinux?.send(text);
  static void resize(int rows, int cols) => _mistyLinux?.resize(rows, cols);

  /// Types [command] at the guest's prompt, after telling it the window size.
  static void run(String command) => _mistyLinux?.run(command);
}
