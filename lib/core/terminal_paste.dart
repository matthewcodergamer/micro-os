/// Splits clipboard text into bounded UTF-16 chunks without separating a
/// surrogate pair. The resulting strings concatenate to the exact input.
Iterable<String> splitTerminalPaste(
  String text, {
  int maxCodeUnits = 500,
}) sync* {
  if (maxCodeUnits < 2) {
    throw ArgumentError.value(maxCodeUnits, 'maxCodeUnits', 'must be at least 2');
  }

  var start = 0;
  while (start < text.length) {
    var end = (start + maxCodeUnits).clamp(0, text.length).toInt();
    if (end < text.length) {
      final previous = text.codeUnitAt(end - 1);
      final next = text.codeUnitAt(end);
      final splitsSurrogatePair =
          previous >= 0xD800 && previous <= 0xDBFF &&
          next >= 0xDC00 && next <= 0xDFFF;
      if (splitsSurrogatePair) end--;
    }
    yield text.substring(start, end);
    start = end;
  }
}

/// [text] as the terminal app expects a paste: wrapped in bracketed-paste
/// markers when the app turned that mode on (OpenCode, Claude Code, bash and
/// vim do), so it arrives as one paste instead of typed keys: multi-line text
/// is not run line by line, and OpenCode turns a pasted image path into an
/// attached image. An end marker inside the text is removed, so pasted text
/// can never end the paste early and inject keystrokes.
String terminalPastePayload(String text, {required bool bracketed}) {
  if (!bracketed) return text;
  final safe = text.replaceAll('\x1b[201~', '').replaceAll('\x1b[200~', '');
  return '\x1b[200~$safe\x1b[201~';
}
