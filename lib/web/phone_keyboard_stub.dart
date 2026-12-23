import 'package:flutter/services.dart';

abstract final class PhoneKeyboard {
  static BinaryMessenger watch(BinaryMessenger messenger) => messenger;

  /// Call in a tap that opens something to type in a moment later.
  static void prepare() {}
}
