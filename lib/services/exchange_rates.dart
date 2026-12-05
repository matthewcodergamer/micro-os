import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Exchange rates against one base currency.
class RateTable {
  const RateTable({required this.base, required this.rates, required this.updated, required this.fetchedAt});

  final String base;
  final Map<String, double> rates;

  /// When the provider last updated the rates.
  final DateTime updated;

  /// When Misty downloaded them.
  final DateTime fetchedAt;

  /// [amount] of [from] in [to], or null when either currency is unknown.
  double? convert(double amount, String from, String to) {
    final rateFrom = from == base ? 1.0 : rates[from];
    final rateTo = to == base ? 1.0 : rates[to];
    if (rateFrom == null || rateTo == null || rateFrom == 0) return null;
    return amount / rateFrom * rateTo;
  }

  /// Parses an open.er-api.com `/v6/latest/<BASE>` response.
  static RateTable parse(Map<String, Object?> json, {required DateTime fetchedAt}) {
    if (json['result'] != 'success') throw StateError('The rates service said: ${json['error-type'] ?? 'error'}');
    final rates = (json['rates']! as Map<String, Object?>).map((k, v) => MapEntry(k, (v! as num).toDouble()));
    final unix = (json['time_last_update_unix'] as num?)?.toInt();
    return RateTable(
      base: json['base_code'] as String? ?? 'USD',
      rates: rates,
      updated: unix == null ? fetchedAt : DateTime.fromMillisecondsSinceEpoch(unix * 1000),
      fetchedAt: fetchedAt,
    );
  }
}

/// Live rates from ExchangeRate-API's open endpoint (no key, refreshed daily,
/// https://www.exchangerate-api.com), cached for offline use.
class ExchangeRates {
  ExchangeRates({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const String _kCache = 'currency.rates';
  static const String _kPair = 'currency.pair';

  Future<RateTable> fetch() async {
    final response =
        await _client.get(Uri.https('open.er-api.com', '/v6/latest/USD')).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('The rates service answered ${response.statusCode}.');
    final json = jsonDecode(response.body) as Map<String, Object?>;
    final table = RateTable.parse(json, fetchedAt: DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCache, jsonEncode(<String, Object?>{'at': table.fetchedAt.toIso8601String(), 'body': json}));
    return table;
  }

  Future<RateTable?> cached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCache);
      if (raw == null) return null;
      final saved = jsonDecode(raw) as Map<String, Object?>;
      return RateTable.parse(saved['body']! as Map<String, Object?>, fetchedAt: DateTime.parse(saved['at']! as String));
    } catch (_) {
      return null;
    }
  }

  Future<(String, String)> savedPair() async {
    final prefs = await SharedPreferences.getInstance();
    final pair = prefs.getStringList(_kPair);
    return pair != null && pair.length == 2 ? (pair[0], pair[1]) : ('USD', 'JMD');
  }

  Future<void> savePair(String from, String to) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kPair, <String>[from, to]);
  }
}

/// Common currencies first; every other code the provider returns follows.
const List<String> kPopularCurrencies = <String>[
  'USD', 'EUR', 'GBP', 'JMD', 'CAD', 'JPY', 'CNY', 'INR', 'AUD', 'CHF', 'MXN', 'BRL', 'TTD', 'BBD', 'XCD', 'NGN',
];
