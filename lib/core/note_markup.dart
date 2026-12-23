import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Notes are Markdown files, but nobody should have to read `#` and `**` to
/// write a shopping list. This controller draws the marks as what they mean:
/// headings are large, `- ` is a bullet and `- [ ] ` is a checkbox. The text
/// itself, and so the file, is unchanged.
class NoteEditingController extends TextEditingController {
  NoteEditingController({super.text, required this.accent});

  final Color accent;

  /// Takes no room, so a mark disappears while every offset stays right.
  static const TextStyle _gone = TextStyle(fontSize: 0.01, color: Color(0x00000000), letterSpacing: 0);

  static const IconData _checked = CupertinoIcons.checkmark_circle_fill;
  static const IconData _unchecked = CupertinoIcons.circle;

  static final RegExp _heading = RegExp(r'^(#{1,6}) ');
  static final RegExp task = RegExp(r'^(\s*)[-*] \[([ xX])\] ');
  static final RegExp _bullet = RegExp(r'^(\s*)([-*]) ');
  static final RegExp _inline = RegExp(r'\*\*(?=\S)(.+?)(?<=\S)\*\*|`([^`\n]+)`');

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    final size = base.fontSize ?? 16;
    final spans = <InlineSpan>[];
    final lines = text.split('\n');
    var titled = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final end = i < lines.length - 1 ? '\n' : '';
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        final level = heading[1]!.length;
        final scale = !titled
            ? 1.75
            : level == 1
            ? 1.5
            : (level == 2 ? 1.3 : 1.12);
        titled = true;
        spans
          ..add(TextSpan(text: heading[0], style: _gone))
          ..add(
            TextSpan(
              text: '${line.substring(heading.end)}$end',
              style: TextStyle(fontSize: size * scale, fontWeight: FontWeight.w700, height: 1.25, letterSpacing: -0.3),
            ),
          );
        continue;
      }
      if (line.trim().isNotEmpty) titled = true;
      final box = task.firstMatch(line);
      if (box != null) {
        final done = box[2] != ' ';
        // "- [ ] " is six characters: a circle, then five that take no room.
        spans
          ..add(TextSpan(text: box[1]))
          ..add(
            TextSpan(
              text: String.fromCharCode((done ? _checked : _unchecked).codePoint),
              style: TextStyle(
                fontFamily: CupertinoIcons.iconFont,
                package: CupertinoIcons.iconFontPackage,
                color: done ? accent : const Color(0x80EBEBF5),
                fontSize: size * 1.3,
                height: 1.1,
              ),
            ),
          )
          ..add(const TextSpan(text: '\u2002', style: TextStyle(letterSpacing: 2)))
          ..add(TextSpan(text: line.substring(box[1]!.length + 2, box.end), style: _gone));
        _addInline(
          spans,
          '${line.substring(box.end)}$end',
          done ? const TextStyle(color: Color(0x80EBEBF5)) : null,
        );
        continue;
      }
      final bullet = _bullet.firstMatch(line);
      if (bullet != null) {
        spans
          ..add(TextSpan(text: bullet[1]))
          ..add(TextSpan(text: '\u2022', style: TextStyle(color: accent, fontWeight: FontWeight.w700)))
          ..add(const TextSpan(text: ' ', style: TextStyle(letterSpacing: 5)));
        _addInline(spans, '${line.substring(bullet.end)}$end', null);
        continue;
      }
      _addInline(spans, '$line$end', null);
    }
    return TextSpan(style: base, children: spans);
  }

  void _addInline(List<InlineSpan> spans, String text, TextStyle? style) {
    var at = 0;
    for (final match in _inline.allMatches(text)) {
      if (match.start > at) spans.add(TextSpan(text: text.substring(at, match.start), style: style));
      final bold = match[1];
      final mark = bold != null ? '**' : '`';
      spans
        ..add(TextSpan(text: mark, style: _gone))
        ..add(
          TextSpan(
            text: bold ?? match[2],
            style: (style ?? const TextStyle()).merge(
              bold != null
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : const TextStyle(fontFamily: 'JetBrains Mono', color: Color(0xFFFFD479)),
            ),
          ),
        )
        ..add(TextSpan(text: mark, style: _gone));
      at = match.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at), style: style));
  }

  ({int start, String line}) lineAt(int offset) {
    final at = offset.clamp(0, text.length).toInt();
    final start = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
    final next = text.indexOf('\n', start);
    return (start: start, line: text.substring(start, next < 0 ? text.length : next));
  }

  /// Checks or unchecks the box at [offset]; false when that is not a box.
  bool toggleBoxAt(int offset) {
    final (:start, :line) = lineAt(offset);
    final box = task.firstMatch(line);
    if (box == null || offset > start + box.end) return false;
    final mark = start + box[1]!.length + 3;
    value = value.copyWith(
      text: text.replaceRange(mark, mark + 1, box[2] == ' ' ? 'x' : ' '),
      composing: TextRange.empty,
    );
    return true;
  }

  /// Turns the line with the cursor into a checklist item, or back.
  void toggleChecklist() {
    final at = selection.isValid ? selection.start : text.length;
    final (:start, :line) = lineAt(at);
    final box = task.firstMatch(line);
    final bullet = _bullet.firstMatch(line);
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      // A title stays a title; the list starts under it.
      final end = start + line.length;
      value = TextEditingValue(
        text: text.replaceRange(end, end, '\n- [ ] '),
        selection: TextSelection.collapsed(offset: end + 7),
      );
      return;
    }
    final old = box?.end ?? bullet?.end ?? 0;
    final prefix = box != null ? '' : '- [ ] ';
    value = TextEditingValue(
      text: text.replaceRange(start, start + old, prefix),
      selection: TextSelection.collapsed(offset: (at - old + prefix.length).clamp(start + prefix.length, text.length + 6).toInt()),
    );
  }
}

/// Return continues a list; Return on an empty item ends it.
class NoteListFormatter extends TextInputFormatter {
  static final RegExp _item = RegExp(r'^(\s*[-*] (?:\[[ xX]\] )?)(.*)$');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final at = newValue.selection.baseOffset;
    if (!newValue.selection.isCollapsed ||
        newValue.text.length != oldValue.text.length + 1 ||
        at < 1 ||
        newValue.text[at - 1] != '\n') {
      return newValue;
    }
    final start = at < 2 ? 0 : newValue.text.lastIndexOf('\n', at - 2) + 1;
    final item = _item.firstMatch(newValue.text.substring(start, at - 1));
    if (item == null) return newValue;
    if (item[2]!.trim().isEmpty) {
      return TextEditingValue(
        text: newValue.text.replaceRange(start, at, ''),
        selection: TextSelection.collapsed(offset: start),
      );
    }
    final prefix = item[1]!.replaceFirst(RegExp(r'\[[xX]\]'), '[ ]');
    return TextEditingValue(
      text: newValue.text.replaceRange(at, at, prefix),
      selection: TextSelection.collapsed(offset: at + prefix.length),
    );
  }
}
