import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/ui/apps/calculator_app.dart';

String run(List<String> keys) {
  final engine = CalculatorEngine();
  for (final key in keys) {
    engine.input(key);
  }
  return engine.display;
}

void main() {
  test('basic arithmetic', () {
    expect(run(['1', '2', '+', '3', '=']), '15');
    expect(run(['9', '−', '1', '2', '=']), '-3');
    expect(run(['1', '2', '8', '×', '3', '=']), '384');
    expect(run(['7', '÷', '2', '=']), '3.5');
  });

  test('operators chain left to right and = repeats', () {
    expect(run(['2', '+', '3', '×', '4', '=']), '20');
    expect(run(['2', '+', '3', '=', '=']), '8');
  });

  test('decimals, percent, sign and clear', () {
    expect(run(['.', '5', '+', '.', '2', '5', '=']), '0.75');
    expect(run(['5', '0', '%']), '0.5');
    expect(run(['4', '±']), '-4');
    expect(run(['4', '2', 'C']), '0');
    expect(run(['1', '2', '3', '⌫']), '12');
  });

  test('division by zero shows an error and recovers', () {
    expect(run(['5', '÷', '0', '=']), 'Error');
    expect(run(['5', '÷', '0', '=', '3']), '3');
  });

  test('the line above the number shows the sum, with separators', () {
    final engine = CalculatorEngine();
    for (final key in ['1', '2', '0', '0', '×']) {
      engine.input(key);
    }
    expect(engine.expression, '1,200 ×');
    engine.input('3');
    engine.input('=');
    expect(engine.display, '3600');
    expect(engine.expression, '1,200 × 3');
    expect(CalculatorEngine.grouped(engine.display), '3,600');
    expect(CalculatorEngine.grouped('-1234567.25'), '-1,234,567.25');
    expect(CalculatorEngine.grouped('Error'), 'Error');
    engine.input('7');
    expect(engine.expression, isEmpty);
  });
}
