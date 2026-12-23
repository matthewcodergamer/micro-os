import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

@JS('mistyKeyboard')
external _Keyboard? get _keyboard;

extension type _Keyboard._(JSObject _) implements JSObject {
  external void asked();
  external void prepare();
}

/// Safari opens the iPhone's keyboard only while a finger lifts, and Flutter
/// asks its browser engine for it at other moments too, which then does
/// nothing. web/keyboard.js makes up for that; it has to know when Flutter
/// asks.
abstract final class PhoneKeyboard {
  static BinaryMessenger watch(BinaryMessenger messenger) => _Watching(messenger);

  /// Call in a tap that opens something to type in a moment later.
  static void prepare() => _keyboard?.prepare();
}

class _Watching implements BinaryMessenger {
  _Watching(this._real);

  final BinaryMessenger _real;

  static final Uint8List _show = utf8.encode('{"method":"TextInput.show"');

  static bool _isShow(ByteData? message) {
    if (message == null || message.lengthInBytes < _show.length || message.lengthInBytes > 64) return false;
    for (var i = 0; i < _show.length; i++) {
      if (message.getUint8(i) != _show[i]) return false;
    }
    return true;
  }

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final reply = _real.send(channel, message);
    if (channel == 'flutter/textinput' && _isShow(message)) _keyboard?.asked();
    return reply;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _real.setMessageHandler(channel, handler);

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String channel, ByteData? data, ui.PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _real.handlePlatformMessage(channel, data, callback);
}
