import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../window_frame.dart' show WindowChrome;
import 'currency_converter.dart';

/// Arithmetic engine behind [CalculatorApp], kept separate so it is easy to
/// test. It behaves like the macOS calculator in basic mode: operators
/// evaluate left to right, `=` repeats the last operation, `%` divides by 100.
class CalculatorEngine {
  String display = '0';
  double? _accumulator;
  String? _operator;
  bool _replaceDisplay = true;
  double? _lastOperand;
  String? _lastOperator;

  /// The operator waiting for its right-hand side (highlighted in the UI).
  String? get pendingOperator => _replaceDisplay ? _operator : null;

  bool get isClear => display == '0' && _accumulator == null;

  /// What is waiting above the number: "12 ×", or the sum just worked out.
  String get expression {
    final operator = _operator;
    final left = _accumulator;
    if (operator != null && left != null) return '${grouped(_format(left))} $operator';
    return _solved;
  }

  String _solved = '';

  /// 1234567.5 as 1,234,567.5.
  static String grouped(String number) {
    if (number == 'Error' || number.contains('e')) return number;
    final dot = number.indexOf('.');
    final whole = dot < 0 ? number : number.substring(0, dot);
    final rest = dot < 0 ? '' : number.substring(dot);
    return whole.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},') + rest;
  }

  void input(String key) {
    if (key != '=') _solved = '';
    switch (key) {
      case 'AC':
        display = '0';
        _accumulator = null;
        _operator = null;
        _lastOperand = null;
        _lastOperator = null;
        _replaceDisplay = true;
      case 'C':
        display = '0';
        _replaceDisplay = true;
      case '±':
        if (display == '0' || display == 'Error') return;
        display = display.startsWith('-') ? display.substring(1) : '-$display';
      case '%':
        _setValue(_value / 100);
      case '+':
      case '−':
      case '×':
      case '÷':
        if (_accumulator != null && _operator != null && !_replaceDisplay) {
          _accumulator = _apply(_accumulator!, _value, _operator!);
          display = _format(_accumulator!);
        } else {
          _accumulator = _value;
        }
        _operator = key;
        _replaceDisplay = true;
        _lastOperator = null;
      case '=':
        if (_operator != null && _accumulator != null) {
          final right = _replaceDisplay ? _accumulator! : _value;
          final result = _apply(_accumulator!, right, _operator!);
          _solved = '${grouped(_format(_accumulator!))} $_operator ${grouped(_format(right))}';
          _lastOperand = right;
          _lastOperator = _operator;
          _operator = null;
          _accumulator = null;
          _setValue(result);
        } else if (_lastOperator != null && _lastOperand != null) {
          _solved = '${grouped(display)} $_lastOperator ${grouped(_format(_lastOperand!))}';
          _setValue(_apply(_value, _lastOperand!, _lastOperator!));
        }
        _replaceDisplay = true;
      case '.':
        if (_replaceDisplay || display == 'Error') {
          display = '0.';
          _replaceDisplay = false;
        } else if (!display.contains('.')) {
          display = '$display.';
        }
      case '⌫':
        if (_replaceDisplay || display == 'Error') return;
        display = display.length <= 1 || (display.length == 2 && display.startsWith('-'))
            ? '0'
            : display.substring(0, display.length - 1);
      default:
        if (key.length != 1 || !'0123456789'.contains(key)) return;
        if (_replaceDisplay || display == '0' || display == 'Error') {
          display = key;
          _replaceDisplay = false;
        } else if (display.replaceAll(RegExp(r'[-.]'), '').length < 15) {
          display = '$display$key';
        }
    }
  }

  double get _value => double.tryParse(display) ?? 0;

  void _setValue(double value) {
    display = _format(value);
  }

  double _apply(double left, double right, String op) => switch (op) {
        '+' => left + right,
        '−' => left - right,
        '×' => left * right,
        '÷' => right == 0 ? double.nan : left / right,
        _ => right,
      };

  static String _format(double value) {
    if (value.isNaN || value.isInfinite) return 'Error';
    if (value == value.roundToDouble() && value.abs() < 1e15) {
      return value.toInt().toString();
    }
    var text = value.toStringAsPrecision(12);
    if (text.contains('e')) return text;
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }
}

/// The iPhone's calculator, round keys and all, in a Mac window; the keyboard
/// works too.
class CalculatorApp extends StatefulWidget {
  const CalculatorApp({super.key});

  @override
  State<CalculatorApp> createState() => _CalculatorAppState();
}

class _CalculatorAppState extends State<CalculatorApp> {
  final CalculatorEngine _engine = CalculatorEngine();
  final FocusNode _focus = FocusNode(debugLabel: 'calculator');

  static const List<List<String>> _rows = [
    ['AC', '±', '%', '÷'],
    ['7', '8', '9', '×'],
    ['4', '5', '6', '−'],
    ['1', '2', '3', '+'],
    ['⌫', '0', '.', '='],
  ];

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _press(String key) {
    HapticFeedback.selectionClick();
    setState(() {
      final resolved = key == 'AC' && !_engine.isClear && _engine.display != '0'
          ? 'C'
          : key;
      _engine.input(resolved);
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final character = event.character;
    final mapped = switch (event.logicalKey) {
      LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter => '=',
      LogicalKeyboardKey.backspace => '⌫',
      LogicalKeyboardKey.escape => 'AC',
      _ => switch (character) {
          '*' || 'x' => '×',
          '/' => '÷',
          '-' => '−',
          '+' => '+',
          '=' => '=',
          '%' => '%',
          '.' || ',' => '.',
          _ when character != null &&
              character.length == 1 &&
              '0123456789'.contains(character) =>
            character,
          _ => null,
        },
    };
    if (mapped == null) return KeyEventResult.ignored;
    setState(() => _engine.input(mapped));
    return KeyEventResult.handled;
  }

  /// Calculator or the currency converter.
  bool _currency = false;

  @override
  Widget build(BuildContext context) {
    final phone = WindowChrome.maybeOf(context)?.mobile ?? false;
    return ColoredBox(
      color: phone ? Colors.black : const Color(0xFF1C1C1E),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: CupertinoSlidingSegmentedControl<bool>(
              groupValue: _currency,
              backgroundColor: const Color(0xFF242426),
              thumbColor: const Color(0xFF5B5B60),
              children: <bool, Widget>{
                for (final (value, label) in const [(false, 'Calculator'), (true, 'Currency')])
                  value: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
                    child: Text(
                      label,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
              },
              onValueChanged: (value) => setState(() => _currency = value ?? false),
            ),
          ),
          Expanded(child: _currency ? const CurrencyConverter() : _keypad()),
        ],
      ),
    );
  }

  Widget _keypad() {
    final clearLabel = _engine.isClear || _engine.display == '0' ? 'AC' : 'C';
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Round keys; a short window squashes them into capsules.
            final side = constraints.maxWidth < 340 ? 12.0 : 18.0;
            final width = math.min(constraints.maxWidth - side * 2, 460.0);
            final gap = (width * 0.036).clamp(7.0, 14.0).toDouble();
            final keyWidth = (width - gap * 3) / 4;
            final room = constraints.maxHeight - side - gap * 5 - math.min(96, constraints.maxHeight * 0.24);
            final keyHeight = math.min(keyWidth, room / 5).clamp(26.0, 104.0).toDouble();
            return Center(
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: EdgeInsets.only(bottom: side),
                  child: Column(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _focus.requestFocus,
                          // As on the iPhone: a swipe over the number takes
                          // its last digit back.
                          onHorizontalDragEnd: (_) => _press('⌫'),
                          child: Container(
                            width: double.infinity,
                            padding: EdgeInsets.fromLTRB(4, 0, keyWidth * 0.12, 0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (constraints.maxHeight > 330)
                                  Text(
                                    _engine.expression,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Color(0x99EBEBF5), fontSize: 22),
                                  ),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.bottomRight,
                                    child: Text(
                                      CalculatorEngine.grouped(_engine.display),
                                      maxLines: 1,
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: keyWidth >= 76 ? 76 : 56,
                                        fontWeight: FontWeight.w300,
                                        height: 1.15,
                                        letterSpacing: -1.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: gap),
                      for (final row in _rows) ...[
                        SizedBox(
                          height: keyHeight,
                          child: Row(
                            children: [
                              for (final key in row) ...[
                                if (key != row.first) SizedBox(width: gap),
                                Expanded(
                                  child: _CalcKey(
                                    label: key == 'AC' ? clearLabel : key,
                                    kind: _kindFor(key),
                                    height: keyHeight,
                                    selected: _engine.pendingOperator == key,
                                    onTap: () => _press(key),
                                    onLongPress: key == '⌫' ? () => _press('AC') : null,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (row != _rows.last) SizedBox(height: gap),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  _KeyKind _kindFor(String key) {
    if ('÷×−+='.contains(key)) return _KeyKind.operator;
    if (key == 'AC' || key == '±' || key == '%') return _KeyKind.function;
    return _KeyKind.digit;
  }
}

enum _KeyKind { digit, function, operator }

/// Lights up at once under the finger and fades back, as the iPhone's do.
class _CalcKey extends StatefulWidget {
  const _CalcKey({
    required this.label,
    required this.kind,
    required this.height,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final _KeyKind kind;
  final double height;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_CalcKey> createState() => _CalcKeyState();
}

class _CalcKeyState extends State<_CalcKey> {
  bool _down = false;

  static const Map<String, (IconData, String)> _icons = <String, (IconData, String)>{
    '⌫': (CupertinoIcons.delete_left, 'Delete'),
    '÷': (CupertinoIcons.divide, 'Divide'),
    '×': (CupertinoIcons.multiply, 'Multiply'),
    '−': (CupertinoIcons.minus, 'Subtract'),
    '+': (CupertinoIcons.plus, 'Add'),
    '=': (CupertinoIcons.equal, 'Equals'),
    '±': (CupertinoIcons.plus_slash_minus, 'Plus or minus'),
    '%': (CupertinoIcons.percent, 'Percent'),
  };

  @override
  Widget build(BuildContext context) {
    final (background, lit, foreground) = switch (widget.kind) {
      _KeyKind.digit => (const Color(0xFF333336), const Color(0xFF737376), Colors.white),
      _KeyKind.function => (const Color(0xFF5C5C60), const Color(0xFFA5A5A8), Colors.white),
      _KeyKind.operator => widget.selected
          ? (Colors.white, Colors.white, const Color(0xFFFF9F0A))
          : (const Color(0xFFFF9F0A), const Color(0xFFFFC46B), Colors.white),
    };
    final size = (widget.height * 0.42).clamp(15.0, 36.0).toDouble();
    final icon = _icons[widget.label];
    return Semantics(
      button: true,
      label: icon?.$2 ?? widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _down ? 0 : 320),
          decoration: ShapeDecoration(color: _down ? lit : background, shape: const StadiumBorder()),
          alignment: Alignment.center,
          child: icon != null
              ? Icon(icon.$1, color: foreground, size: size * (widget.kind == _KeyKind.operator ? 1 : 0.86))
              : Text(
                  widget.label,
                  style: TextStyle(color: foreground, fontSize: size, fontWeight: FontWeight.w400, height: 1.1),
                ),
        ),
      ),
    );
  }
}
