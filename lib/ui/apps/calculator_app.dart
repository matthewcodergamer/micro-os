import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

  void input(String key) {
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
          _lastOperand = right;
          _lastOperator = _operator;
          _operator = null;
          _accumulator = null;
          _setValue(result);
        } else if (_lastOperator != null && _lastOperand != null) {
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

/// macOS-style calculator: graphite keys, orange operators, keyboard input.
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
    ['0', '.', '='],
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
    return ColoredBox(
      color: const Color(0xFF1C1C1E),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(value: false, label: Text('Calculator'), icon: Icon(Icons.calculate_outlined, size: 16)),
                  ButtonSegment<bool>(value: true, label: Text('Currency'), icon: Icon(Icons.currency_exchange_rounded, size: 16)),
                ],
                selected: <bool>{_currency},
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  backgroundColor: const Color(0xFF2C2C2E),
                  foregroundColor: Colors.white70,
                  selectedBackgroundColor: const Color(0xFF636366),
                  selectedForegroundColor: Colors.white,
                  side: BorderSide.none,
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onSelectionChanged: (value) => setState(() => _currency = value.first),
              ),
            ),
          ),
          Expanded(child: _currency ? const CurrencyConverter() : _keypad(context)),
        ],
      ),
    );
  }

  Widget _keypad(BuildContext context) {
    final clearLabel = _engine.isClear || _engine.display == '0' ? 'AC' : 'C';
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        onTap: _focus.requestFocus,
        child: ColoredBox(
          color: const Color(0xFF1C1C1E),
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final keyHeight = ((constraints.maxHeight - 96 - gap * 6) / 5)
                  .clamp(36.0, 88.0)
                  .toDouble();
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.bottomRight,
                          child: Text(
                            _engine.display,
                            maxLines: 1,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 56,
                              fontWeight: FontWeight.w300,
                              letterSpacing: -1,
                            ),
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
                              Expanded(
                                flex: key == '0' ? 2 : 1,
                                child: _CalcKey(
                                  label: key == 'AC' ? clearLabel : key,
                                  kind: _kindFor(key),
                                  selected: _engine.pendingOperator == key,
                                  onTap: () => _press(key),
                                ),
                              ),
                              if (key != row.last) SizedBox(width: gap),
                            ],
                          ],
                        ),
                      ),
                      if (row != _rows.last) SizedBox(height: gap),
                    ],
                  ],
                ),
              );
            },
          ),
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

class _CalcKey extends StatelessWidget {
  const _CalcKey({
    required this.label,
    required this.kind,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final _KeyKind kind;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (kind) {
      _KeyKind.digit => (const Color(0xFF3A3A3C), Colors.white),
      _KeyKind.function => (const Color(0xFF636366), Colors.white),
      _KeyKind.operator => selected
          ? (Colors.white, const Color(0xFFFF9F0A))
          : (const Color(0xFFFF9F0A), Colors.white),
    };
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 22,
              fontWeight: kind == _KeyKind.digit ? FontWeight.w400 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
