import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/exchange_rates.dart';

/// The Calculator's currency page: live rates (ExchangeRate-API, updated
/// daily), cached for offline use with the time they are from.
class CurrencyConverter extends StatefulWidget {
  const CurrencyConverter({super.key, this.rates});

  final ExchangeRates? rates;

  @override
  State<CurrencyConverter> createState() => _CurrencyConverterState();
}

class _CurrencyConverterState extends State<CurrencyConverter> {
  late final ExchangeRates _rates = widget.rates ?? ExchangeRates();
  final TextEditingController _amount = TextEditingController(text: '1');
  RateTable? _table;
  String _from = 'USD';
  String _to = 'JMD';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
    unawaited(_start());
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final (from, to) = await _rates.savedPair();
    final cached = await _rates.cached();
    if (!mounted) return;
    setState(() {
      _from = from;
      _to = to;
      _table = cached;
    });
    await _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final table = await _rates.fetch();
      if (mounted) setState(() => _table = table);
    } catch (_) {
      if (mounted) {
        setState(() => _error = _table == null
            ? 'Live rates need an internet connection.'
            : 'Offline: showing the last rates downloaded.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _swap() {
    setState(() {
      final from = _from;
      _from = _to;
      _to = from;
    });
    unawaited(_rates.savePair(_from, _to));
  }

  List<String> get _codes {
    final all = _table?.rates.keys.toSet() ?? kPopularCurrencies.toSet();
    final popular = kPopularCurrencies.where(all.contains).toList();
    final rest = all.where((c) => !kPopularCurrencies.contains(c)).toList()..sort();
    return <String>[...popular, ...rest];
  }

  Future<void> _pick(bool from) async {
    final codes = _codes;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (context) => ListView.builder(
        itemCount: codes.length,
        itemBuilder: (context, i) => ListTile(
          title: Text(codes[i], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          trailing: codes[i] == (from ? _from : _to) ? const Icon(CupertinoIcons.checkmark_alt, color: Color(0xFFFF9F0A)) : null,
          onTap: () => Navigator.of(context).pop(codes[i]),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      if (from) {
        _from = chosen;
      } else {
        _to = chosen;
      }
    });
    unawaited(_rates.savePair(_from, _to));
  }

  static String format(double value) {
    if (value.abs() >= 1e12) return value.toStringAsExponential(4);
    final decimals = value.abs() >= 100 ? 2 : (value.abs() >= 1 ? 4 : 6);
    var text = value.toStringAsFixed(decimals);
    if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
    final parts = text.split('.');
    final whole = parts.first.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
    return parts.length > 1 ? '$whole.${parts[1]}' : whole;
  }

  @override
  Widget build(BuildContext context) {
    final amount = double.tryParse(_amount.text.replaceAll(',', '')) ?? 0;
    final table = _table;
    final result = table?.convert(amount, _from, _to);
    final unit = table?.convert(1, _from, _to);
    return ColoredBox(
      color: Colors.transparent,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        children: [
          _row(
            code: _from,
            onPick: () => _pick(true),
            child: TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w400),
              decoration: const InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          Center(
            child: IconButton(
              onPressed: _swap,
              tooltip: 'Swap currencies',
              icon: const Icon(CupertinoIcons.arrow_up_arrow_down, color: Color(0xFFFF9F0A), size: 28),
            ),
          ),
          _row(
            code: _to,
            onPick: () => _pick(false),
            child: Text(
              result == null ? (_loading ? '…' : '—') : format(result),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w400),
            ),
          ),
          const SizedBox(height: 14),
          if (unit != null)
            Text('1 $_from = ${format(unit)} $_to',
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB86B), fontSize: 12)),
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  table == null ? 'No rates yet' : 'Rates from ${_date(table.updated)} · ExchangeRate-API',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ),
              _loading
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54)),
                    )
                  : IconButton(
                      onPressed: _refresh,
                      tooltip: 'Refresh rates',
                      icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18, color: Colors.white54),
                    ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row({required String code, required VoidCallback onPick, required Widget child}) {
    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: const Color(0xFF2C2C2E), borderRadius: BorderRadius.circular(20)),
      child: Row(
        children: [
          InkWell(
            onTap: onPick,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(children: [
                Text(code, style: const TextStyle(color: Color(0xFFFF9F0A), fontSize: 18, fontWeight: FontWeight.w700)),
                const Icon(CupertinoIcons.chevron_down, color: Color(0xFFFF9F0A), size: 13),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: child),
        ],
      ),
    );
  }

  static String _date(DateTime t) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[t.month - 1]} ${t.day}, ${t.hour % 12 == 0 ? 12 : t.hour % 12}:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }
}

/// How the converter writes amounts: thousands separators, sensible decimals.
class CurrencyConverterFormat {
  CurrencyConverterFormat._();

  static String format(double value) => _CurrencyConverterState.format(value);
}
