import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/exchange_rates.dart';
import 'package:micro_os/services/weather_service.dart';
import 'package:micro_os/ui/apps/currency_converter.dart';

void main() {
  test('an Open-Meteo forecast parses into now, 24 hours and 7 days', () {
    final json = <String, Object?>{
      'current': <String, Object?>{
        'time': '2026-12-05T13:15',
        'temperature_2m': 29.6,
        'apparent_temperature': 33.1,
        'relative_humidity_2m': 70,
        'weather_code': 2,
        'wind_speed_10m': 18.4,
        'is_day': 1,
      },
      'hourly': <String, Object?>{
        'time': <String>[for (var h = 0; h < 48; h++) '2026-12-${(5 + h ~/ 24).toString().padLeft(2, '0')}T${(h % 24).toString().padLeft(2, '0')}:00'],
        'temperature_2m': <double>[for (var h = 0; h < 48; h++) 20.0 + h % 24 / 2],
        'weather_code': <int>[for (var h = 0; h < 48; h++) h % 3],
        'is_day': <int>[for (var h = 0; h < 48; h++) (h % 24 >= 6 && h % 24 < 18) ? 1 : 0],
      },
      'daily': <String, Object?>{
        'time': <String>[for (var d = 5; d < 12; d++) '2026-12-${d.toString().padLeft(2, '0')}'],
        'weather_code': <int>[0, 1, 2, 3, 61, 95, 0],
        'temperature_2m_max': <double>[31, 30, 29, 30, 28, 27, 31],
        'temperature_2m_min': <double>[23, 22, 22, 23, 21, 21, 22],
        'precipitation_probability_max': <int?>[5, 10, 20, 30, 80, 90, null],
      },
    };
    final report = WeatherReport.parse(json, WeatherPlace.fallback, celsius: true, fetchedAt: DateTime(2026, 12, 5, 13, 20));
    expect(report.temperature, 29.6);
    expect(report.humidity, 70);
    expect(report.isDay, isTrue);
    expect(report.hours.length, 24);
    expect(report.hours.first.time, DateTime(2026, 12, 5, 13));
    expect(report.days.length, 7);
    expect(report.days[4].rainChance, 80);
    expect(report.days.last.rainChance, isNull);
    expect(WeatherService.describe(report.code), 'Partly Cloudy');
    expect(WeatherService.describe(95), 'Thunderstorms');
  });

  test('forecast requests ask for the chosen unit', () {
    final uri = WeatherService.forecastUri(WeatherPlace.fallback, celsius: false);
    expect(uri.host, 'api.open-meteo.com');
    expect(uri.queryParameters['temperature_unit'], 'fahrenheit');
    expect(uri.queryParameters['wind_speed_unit'], 'mph');
  });

  test('currency conversion goes through the base currency', () {
    final table = RateTable.parse(<String, Object?>{
      'result': 'success',
      'base_code': 'USD',
      'time_last_update_unix': 1764892800,
      'rates': <String, Object?>{'USD': 1, 'JMD': 160.5, 'EUR': 0.92, 'GBP': 0.79},
    }, fetchedAt: DateTime(2026, 12, 5));
    expect(table.convert(10, 'USD', 'JMD'), closeTo(1605, 1e-9));
    expect(table.convert(1605, 'JMD', 'USD'), closeTo(10, 1e-9));
    expect(table.convert(100, 'EUR', 'GBP'), closeTo(100 / 0.92 * 0.79, 1e-9));
    expect(table.convert(1, 'USD', 'XYZ'), isNull);
    expect(() => RateTable.parse(<String, Object?>{'result': 'error', 'error-type': 'quota'}, fetchedAt: DateTime(2026)),
        throwsStateError);
  });

  test('converted amounts are formatted for reading', () {
    expect(CurrencyConverterFormat.format(1605), '1,605');
    expect(CurrencyConverterFormat.format(1234567.891), '1,234,567.89');
    expect(CurrencyConverterFormat.format(0.0062317), '0.006232');
    expect(CurrencyConverterFormat.format(12.5), '12.5');
  });
}
