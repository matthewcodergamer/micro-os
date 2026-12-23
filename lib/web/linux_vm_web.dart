import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'linux_share.dart';

/// The browser edition's real Linux machine: `window.mistyLinux` from
/// `web/linux/misty-linux.js` (v86_64 running Alpine Linux x86_64 in this
/// tab). Text crosses the serial lines as one char per byte.
@JS('mistyLinux')
external _MistyLinux? get _mistyLinux;

extension type _MistyLinux._(JSObject _) implements JSObject {
  external String get status;
  external String get kind;
  external bool get resumed;
  external bool get crashedBefore;
  external bool get smallMemory;
  external set beforeRun(JSFunction fn);
  external JSPromise<JSAny?> start(JSAny? options);
  external bool covers(String kind);
  external int attach(String? program);
  external String program(int terminal);
  external void detach(int terminal);
  external String screen(int terminal);
  external JSFunction onData(int terminal, JSFunction fn);
  external JSFunction onStatus(JSFunction fn);
  external void send(int terminal, String text);
  external void resize(int terminal, int rows, int cols);
  external void wants(int rows, int cols);
  external void stir();
  external void run(int terminal, String command);
  external JSPromise<JSAny?> shareWrite(String path, JSUint8Array? data);
  external void shareRemove(String path);
  external JSPromise<JSArray<_Change>> sharePoll();
}

extension type _Change._(JSObject _) implements JSObject {
  external String get path;
  external String get kind;
  external JSUint8Array? get data;
}

class _Guest implements ShareGuest {
  @override
  Future<void> write(String path, Uint8List? data) async => _mistyLinux!.shareWrite(path, data?.toJS).toDart;

  @override
  void remove(String path) => _mistyLinux!.shareRemove(path);

  @override
  Future<List<ShareChange>> poll() async {
    final changes = await _mistyLinux!.sharePoll().toDart;
    return <ShareChange>[
      for (final c in changes.toDart)
        switch (c.kind) {
          'dir' => ShareChange.directory(c.path),
          'file' => ShareChange.file(c.path, c.data!.toDart),
          _ => ShareChange.gone(c.path),
        },
    ];
  }
}

abstract final class LinuxVm {
  static bool get available => _mistyLinux != null;

  /// The last start in this browser never finished: most likely the tab ran
  /// out of memory. Linux then waits to be asked for.
  static bool get crashedBefore => _mistyLinux?.crashedBefore ?? false;

  /// A phone or tablet, whose browser closes a tab before Claude Code's
  /// machine has the memory it needs.
  static bool get smallMemory => _mistyLinux?.smallMemory ?? false;

  /// "off", "loading", "booting", "ready" or "failed".
  static String get status => _mistyLinux?.status ?? 'off';

  /// "base", "opencode" (OpenCode is already open) or "claude" (more memory).
  static String get kind => _mistyLinux?.kind ?? '';

  /// Whether it resumed from the saved machine (rather than booting).
  static bool get resumed => _mistyLinux?.resumed ?? false;

  /// The size of the window that waits for Linux, so that a program which is
  /// already open can draw for it as soon as the machine wakes.
  static void wants(int rows, int cols) => _mistyLinux?.wants(rows, cols);

  /// Somebody starts to write to the agent: it can wake up meanwhile.
  static void stir() => _mistyLinux?.stir();

  static Future<void> start({String kind = 'base'}) async {
    await _mistyLinux!.start(<String, Object>{'kind': kind}.jsify()).toDart;
  }

  /// Whether the machine that runs (or is starting) is enough for [kind].
  static bool covers(String kind) => _mistyLinux?.covers(kind) ?? false;

  /// Takes one of the machine's Terminals: the one [program] is open in, or
  /// a free one. When all are in use, the first one is shared: both windows
  /// show the same session.
  static int attach({String? program}) => _mistyLinux!.attach(program);

  /// The full-screen program open in [terminal] since the machine was saved,
  /// or an empty string.
  static String program(int terminal) => _mistyLinux?.program(terminal) ?? '';
  static void detach(int terminal) => _mistyLinux?.detach(terminal);

  /// What [terminal] printed so far, for a window that attaches late.
  static String screen(int terminal) => _mistyLinux?.screen(terminal) ?? '';

  /// Output of [terminal], one char per byte. Returns a function that
  /// unsubscribes.
  static void Function() onData(int terminal, void Function(String text) fn) {
    final off = _mistyLinux!.onData(terminal, ((JSString t) => fn(t.toDart)).toJS);
    return () => off.callAsFunction();
  }

  /// Status changes (see [status]) with an optional detail ("online").
  static void Function() onStatus(void Function(String status, String? detail) fn) {
    final off = _mistyLinux!.onStatus(((JSString s, JSAny? d) => fn(s.toDart, d?.dartify()?.toString())).toJS);
    return () => off.callAsFunction();
  }

  static void send(int terminal, String text) => _mistyLinux?.send(terminal, text);
  static void resize(int terminal, int rows, int cols) => _mistyLinux?.resize(terminal, rows, cols);

  /// Types [command] at [terminal]'s prompt.
  static void run(int terminal, String command) => _mistyLinux?.run(terminal, command);

  /// Shares Misty's home folder with the guest, from its next start on.
  static void share(LinuxShare Function(ShareGuest guest) create) {
    final linux = _mistyLinux;
    if (linux == null) return;
    final share = create(_Guest());
    linux.beforeRun = (() => share.fill().toJS).toJS;
    Future<void> sync() async {
      if (status != 'ready') return;
      try {
        await share.sync();
      } catch (error) {
        web.console.warn('Misty Linux: could not sync files ($error)'.toJS);
      }
    }

    Timer.periodic(const Duration(seconds: 2), (_) => unawaited(sync()));
    // iOS may discard a hidden tab: bring Linux's files over first.
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.visibilityState == 'hidden') unawaited(sync());
      }).toJS,
    );
  }
}
