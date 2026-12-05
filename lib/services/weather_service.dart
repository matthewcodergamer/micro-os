import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// A place to show the weather for.
class WeatherPlace {
  const WeatherPlace({required this.name, required this.region, required this.latitude, required this.longitude});

  final String name;
  final String region;
  final double latitude;
  final double longitude;

  static const WeatherPlace fallback =
      WeatherPlace(name: 'Kingston', region: 'Jamaica', latitude: 17.9971, longitude: -76.7936);

  Map<String, Object> toJson() =>
      <String, Object>{'name': name, 'region': region, 'lat': latitude, 'lon': longitude};

  factory WeatherPlace.fromJson(Map<String, Object?> json) => WeatherPlace(
        name: json['name'] as String? ?? '',
        region: json['region'] as String? ?? '',
        latitude: (json['lat'] as num?)?.toDouble() ?? 0,
        longitude: (json['lon'] as num?)?.toDouble() ?? 0,
      );
}

class HourForecast {
  const HourForecast(this.time, this.temperature, this.code, this.isDay);
  final DateTime time;
  final double temperature;
  final int code;
  final bool isDay;
}

class DayForecast {
  const DayForecast(this.day, this.code, this.high, this.low, this.rainChance);
  final DateTime day;
  final int code;
  final double high;
  final double low;
  final int? rainChance;
}

/// One forecast from Open-Meteo (https://open-meteo.com, free, no key).
class WeatherReport {
  const WeatherReport({
    required this.place,
    required this.celsius,
    required this.temperature,
    required this.feelsLike,
    required this.humidity,
    required this.wind,
    required this.code,
    required this.isDay,
    required this.hours,
    required this.days,
    required this.fetchedAt,
  });

  final WeatherPlace place;
  final bool celsius;
  final double temperature;
  final double feelsLike;
  final int humidity;
  final double wind;
  final int code;
  final bool isDay;
  final List<HourForecast> hours;
  final List<DayForecast> days;
  final DateTime fetchedAt;

  /// Parses an Open-Meteo forecast response. [now] picks where the 24-hour
  /// strip starts (the forecast's own local times are used as they are).
  static WeatherReport parse(Map<String, Object?> json, WeatherPlace place,
      {required bool celsius, required DateTime fetchedAt, DateTime? now}) {
    final current = json['current']! as Map<String, Object?>;
    final hourly = json['hourly']! as Map<String, Object?>;
    final daily = json['daily']! as Map<String, Object?>;
    List<T> list<T>(Map<String, Object?> m, String key, T Function(Object? v) f) =>
        ((m[key] as List<Object?>?) ?? const <Object?>[]).map(f).toList();
    double d(Object? v) => (v as num?)?.toDouble() ?? 0;
    int i(Object? v) => (v as num?)?.toInt() ?? 0;

    final hourTimes = list(hourly, 'time', (v) => DateTime.parse(v! as String));
    final hourTemps = list(hourly, 'temperature_2m', d);
    final hourCodes = list(hourly, 'weather_code', i);
    final hourDay = list(hourly, 'is_day', (v) => i(v) == 1);
    final currentTime = DateTime.tryParse(current['time'] as String? ?? '') ?? now ?? fetchedAt;
    final startHour = DateTime(currentTime.year, currentTime.month, currentTime.day, currentTime.hour);
    var start = hourTimes.indexWhere((t) => !t.isBefore(startHour));
    if (start < 0) start = 0;
    final hours = <HourForecast>[
      for (var k = start; k < hourTimes.length && k < start + 24; k++)
        HourForecast(hourTimes[k], k < hourTemps.length ? hourTemps[k] : 0, k < hourCodes.length ? hourCodes[k] : 0,
            k < hourDay.length ? hourDay[k] : true),
    ];

    final dayTimes = list(daily, 'time', (v) => DateTime.parse(v! as String));
    final highs = list(daily, 'temperature_2m_max', d);
    final lows = list(daily, 'temperature_2m_min', d);
    final codes = list(daily, 'weather_code', i);
    final rain = list(daily, 'precipitation_probability_max', (v) => (v as num?)?.toInt());
    final days = <DayForecast>[
      for (var k = 0; k < dayTimes.length; k++)
        DayForecast(dayTimes[k], k < codes.length ? codes[k] : 0, k < highs.length ? highs[k] : 0,
            k < lows.length ? lows[k] : 0, k < rain.length ? rain[k] : null),
    ];

    return WeatherReport(
      place: place,
      celsius: celsius,
      temperature: d(current['temperature_2m']),
      feelsLike: d(current['apparent_temperature']),
      humidity: i(current['relative_humidity_2m']),
      wind: d(current['wind_speed_10m']),
      code: i(current['weather_code']),
      isDay: i(current['is_day']) == 1,
      hours: hours,
      days: days,
      fetchedAt: fetchedAt,
    );
  }
}

/// Open-Meteo forecast and place search, with the last place and forecast
/// remembered for offline starts.
class WeatherService {
  WeatherService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const String _kPlace = 'weather.place';
  static const String _kCelsius = 'weather.celsius';
  static const String _kLast = 'weather.last';

  static Uri forecastUri(WeatherPlace place, {required bool celsius}) => Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': place.latitude.toStringAsFixed(4),
        'longitude': place.longitude.toStringAsFixed(4),
        'current': 'temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day',
        'hourly': 'temperature_2m,weather_code,is_day',
        'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max',
        'timezone': 'auto',
        'forecast_days': '7',
        'temperature_unit': celsius ? 'celsius' : 'fahrenheit',
        'wind_speed_unit': celsius ? 'kmh' : 'mph',
      });

  Future<WeatherReport> fetch(WeatherPlace place, {required bool celsius}) async {
    final response = await _client.get(forecastUri(place, celsius: celsius)).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('The weather service answered ${response.statusCode}.');
    }
    final json = jsonDecode(response.body) as Map<String, Object?>;
    final report = WeatherReport.parse(json, place, celsius: celsius, fetchedAt: DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLast, jsonEncode(<String, Object?>{
      'place': place.toJson(),
      'celsius': celsius,
      'at': report.fetchedAt.toIso8601String(),
      'body': json,
    }));
    return report;
  }

  Future<List<WeatherPlace>> search(String name) async {
    final query = name.trim();
    if (query.length < 2) return const <WeatherPlace>[];
    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search',
        {'name': query, 'count': '8', 'language': 'en', 'format': 'json'});
    final response = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('Place search answered ${response.statusCode}.');
    final results = (jsonDecode(response.body) as Map<String, Object?>)['results'] as List<Object?>? ?? const <Object?>[];
    return <WeatherPlace>[
      for (final r in results.cast<Map<String, Object?>>())
        WeatherPlace(
          name: r['name'] as String? ?? '',
          region: <String>[
            if ((r['admin1'] as String?)?.isNotEmpty ?? false) r['admin1']! as String,
            if ((r['country'] as String?)?.isNotEmpty ?? false) r['country']! as String,
          ].join(', '),
          latitude: (r['latitude'] as num).toDouble(),
          longitude: (r['longitude'] as num).toDouble(),
        ),
    ];
  }

  Future<(WeatherPlace, bool)> savedChoice() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPlace);
    final place = raw == null ? WeatherPlace.fallback : WeatherPlace.fromJson(jsonDecode(raw) as Map<String, Object?>);
    return (place, prefs.getBool(_kCelsius) ?? true);
  }

  Future<void> saveChoice(WeatherPlace place, bool celsius) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPlace, jsonEncode(place.toJson()));
    await prefs.setBool(_kCelsius, celsius);
  }

  /// The last forecast fetched, for showing something while offline.
  Future<WeatherReport?> lastReport() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLast);
      if (raw == null) return null;
      final saved = jsonDecode(raw) as Map<String, Object?>;
      return WeatherReport.parse(
        saved['body']! as Map<String, Object?>,
        WeatherPlace.fromJson(saved['place']! as Map<String, Object?>),
        celsius: saved['celsius'] as bool? ?? true,
        fetchedAt: DateTime.parse(saved['at']! as String),
      );
    } catch (_) {
      return null;
    }
  }

  /// WMO weather code → words, as the Weather app shows them.
  static String describe(int code) => switch (code) {
        0 => 'Clear',
        1 => 'Mostly Clear',
        2 => 'Partly Cloudy',
        3 => 'Cloudy',
        45 || 48 => 'Fog',
        51 || 53 || 55 => 'Drizzle',
        56 || 57 => 'Freezing Drizzle',
        61 => 'Light Rain',
        63 => 'Rain',
        65 => 'Heavy Rain',
        66 || 67 => 'Freezing Rain',
        71 || 73 || 75 || 77 => 'Snow',
        80 || 81 => 'Showers',
        82 => 'Heavy Showers',
        85 || 86 => 'Snow Showers',
        95 => 'Thunderstorms',
        96 || 99 => 'Thunderstorms with Hail',
        _ => 'Unknown',
      };
}
