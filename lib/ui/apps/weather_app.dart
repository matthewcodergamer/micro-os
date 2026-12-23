import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../services/weather_service.dart';
import '../window_frame.dart' show WindowChrome;

/// iOS-style Weather: current conditions, the next 24 hours and 7 days for a
/// place you choose, from Open-Meteo. Offline it shows the last forecast with
/// its time, never invented numbers.
class WeatherApp extends StatefulWidget {
  const WeatherApp({super.key, this.service});

  final WeatherService? service;

  @override
  State<WeatherApp> createState() => _WeatherAppState();
}

class _WeatherAppState extends State<WeatherApp> {
  late final WeatherService _service = widget.service ?? WeatherService();
  WeatherPlace _place = WeatherPlace.fallback;
  bool _celsius = true;
  WeatherReport? _report;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final (place, celsius) = await _service.savedChoice();
    final last = await _service.lastReport();
    if (!mounted) return;
    setState(() {
      _place = place;
      _celsius = celsius;
      if (last != null && last.place.name == place.name && last.celsius == celsius) _report = last;
    });
    await _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await _service.fetch(_place, celsius: _celsius);
      if (!mounted) return;
      setState(() => _report = report);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Could not update the weather. ${_friendly(error)}');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendly(Object error) {
    final text = error.toString();
    if (text.contains('Timeout') || text.contains('SocketException') || text.contains('ClientException')) {
      return 'Check your internet connection.';
    }
    return text.replaceFirst('Bad state: ', '');
  }

  Future<void> _choosePlace() async {
    final place = await showModalBottomSheet<WeatherPlace>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (context) => _PlaceSearch(service: _service),
    );
    if (place == null || !mounted) return;
    setState(() {
      _place = place;
      _report = null;
    });
    await _service.saveChoice(place, _celsius);
    await _refresh();
  }

  Future<void> _toggleUnit() async {
    setState(() => _celsius = !_celsius);
    await _service.saveChoice(_place, _celsius);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final night = report != null && !report.isDay;
    final colors = _sky(report?.code ?? 1, night);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white, decoration: TextDecoration.none),
        child: _underBar(
          WindowChrome.maybeOf(context),
          RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
            children: [
              _header(report),
              const SizedBox(height: 18),
              if (_error != null) _notice(_error!, retry: true),
              if (report == null && _loading)
                const Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(child: CircularProgressIndicator(color: Colors.white)),
                ),
              if (report != null) ...[
                _hourly(report),
                const SizedBox(height: 12),
                _daily(report),
                const SizedBox(height: 12),
                _details(report),
              ],
              const SizedBox(height: 14),
              _footer(report),
            ],
          ),
          ),
        ),
      ),
    );
  }

  /// The window's lights on the sky, above what scrolls.
  Widget _underBar(WindowChrome? chrome, Widget child) {
    if (chrome == null) return child;
    return Column(
      children: [
        SizedBox(
          height: 40,
          child: Stack(
            children: [
              Positioned.fill(child: chrome.handle(const SizedBox.expand())),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(padding: const EdgeInsets.only(left: 8), child: chrome.lights),
              ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  Widget _header(WeatherReport? report) {
    final unit = _celsius ? 'C' : 'F';
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 44),
            Expanded(
              child: GestureDetector(
                onTap: _choosePlace,
                child: Column(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(_place.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w500)),
                        ),
                        const Icon(CupertinoIcons.chevron_down, size: 16, color: Colors.white70),
                      ],
                    ),
                    if (_place.region.isNotEmpty)
                      Text(_place.region, style: const TextStyle(fontSize: 13, color: Colors.white70)),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 44,
              child: TextButton(
                onPressed: _toggleUnit,
                style: TextButton.styleFrom(foregroundColor: Colors.white, padding: EdgeInsets.zero),
                child: Text('°$unit', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        if (report != null) ...[
          Text('${report.temperature.round()}°',
              style: const TextStyle(fontSize: 92, fontWeight: FontWeight.w200, height: 1.05)),
          Text(WeatherService.describe(report.code),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: Colors.white)),
          if (report.days.isNotEmpty)
            Text('H:${report.days.first.high.round()}°  L:${report.days.first.low.round()}°',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        ],
      ],
    );
  }

  Widget _card({required String title, required IconData icon, required Widget child}) {
    return Container(
      decoration: BoxDecoration(color: const Color(0x2E000000), borderRadius: BorderRadius.circular(16)),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 14, color: Colors.white60),
            const SizedBox(width: 6),
            Text(title.toUpperCase(),
                style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
          ]),
          const Divider(color: Color(0x33FFFFFF), height: 16, thickness: 0.5),
          child,
        ],
      ),
    );
  }

  Widget _hourly(WeatherReport report) {
    return _card(
      title: 'Hourly forecast',
      icon: CupertinoIcons.clock_fill,
      child: SizedBox(
        height: 92,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: report.hours.length,
          separatorBuilder: (_, __) => const SizedBox(width: 18),
          itemBuilder: (context, i) {
            final h = report.hours[i];
            final label = i == 0 ? 'Now' : _hour(h.time);
            return Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                Icon(weatherIcon(h.code, h.isDay), size: 26, color: _iconColor(h.code, h.isDay)),
                Text('${h.temperature.round()}°', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _daily(WeatherReport report) {
    final low = report.days.map((d) => d.low).fold<double>(double.infinity, math.min);
    final high = report.days.map((d) => d.high).fold<double>(-double.infinity, math.max);
    final span = math.max(high - low, 1);
    return _card(
      title: '7-day forecast',
      icon: CupertinoIcons.calendar,
      child: Column(
        children: [
          for (var i = 0; i < report.days.length; i++)
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(i == 0 ? 'Today' : _weekday(report.days[i].day),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
                  ),
                  SizedBox(
                    width: 44,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(weatherIcon(report.days[i].code, true), size: 22, color: _iconColor(report.days[i].code, true)),
                        if ((report.days[i].rainChance ?? 0) >= 20)
                          Text('${report.days[i].rainChance}%',
                              style: const TextStyle(fontSize: 10, color: Color(0xFF8FD3FF), fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    child: Text('${report.days[i].low.round()}°',
                        textAlign: TextAlign.right, style: const TextStyle(fontSize: 17, color: Colors.white60)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LayoutBuilder(builder: (context, c) {
                      final left = (report.days[i].low - low) / span * c.maxWidth;
                      final width = math.max((report.days[i].high - report.days[i].low) / span * c.maxWidth, 6.0);
                      return SizedBox(
                        height: 5,
                        child: Stack(children: [
                          Container(decoration: BoxDecoration(color: const Color(0x33000000), borderRadius: BorderRadius.circular(3))),
                          Positioned(
                            left: left,
                            width: width,
                            top: 0,
                            bottom: 0,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                gradient: const LinearGradient(colors: [Color(0xFF7ED4C7), Color(0xFFFFD54F), Color(0xFFFF9F43)]),
                              ),
                            ),
                          ),
                        ]),
                      );
                    }),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 36,
                    child: Text('${report.days[i].high.round()}°', style: const TextStyle(fontSize: 17)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _details(WeatherReport report) {
    Widget tile(String title, String value, IconData icon) => Expanded(
          child: Container(
            height: 96,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0x2E000000), borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(icon, size: 14, color: Colors.white60),
                  const SizedBox(width: 6),
                  Text(title.toUpperCase(),
                      style: const TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.w600)),
                ]),
                const Spacer(),
                Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w500)),
              ],
            ),
          ),
        );
    return Row(children: [
      tile('Feels like', '${report.feelsLike.round()}°', CupertinoIcons.thermometer),
      const SizedBox(width: 10),
      tile('Humidity', '${report.humidity}%', CupertinoIcons.drop_fill),
      const SizedBox(width: 10),
      tile('Wind', '${report.wind.round()} ${report.celsius ? 'km/h' : 'mph'}', CupertinoIcons.wind),
    ]);
  }

  Widget _notice(String text, {bool retry = false}) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: const Color(0x40000000), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          const Icon(Icons.cloud_off_rounded, size: 18, color: Colors.white70),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          if (retry)
            TextButton(
              onPressed: _loading ? null : _refresh,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Retry'),
            ),
        ]),
      );

  Widget _footer(WeatherReport? report) {
    final updated = report == null ? 'Not updated yet' : 'Updated ${_clock(report.fetchedAt)}';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('$updated · Open-Meteo', style: const TextStyle(fontSize: 12, color: Colors.white60)),
        const SizedBox(width: 4),
        _loading
            ? const SizedBox(
                width: 32, height: 32, child: Padding(padding: EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)))
            : IconButton(
                onPressed: _refresh,
                tooltip: 'Refresh',
                icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18, color: Colors.white70),
              ),
      ],
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _hour(DateTime t) => t.hour == 0 ? '12AM' : (t.hour < 12 ? '${t.hour}AM' : (t.hour == 12 ? '12PM' : '${t.hour - 12}PM'));
  static String _clock(DateTime t) => '${t.hour % 12 == 0 ? 12 : t.hour % 12}:${_two(t.minute)} ${t.hour < 12 ? 'AM' : 'PM'}';
  static String _weekday(DateTime d) => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d.weekday - 1];

  static List<Color> _sky(int code, bool night) {
    if (night) return const [Color(0xFF0B1730), Color(0xFF1C2A4A)];
    if (code >= 95) return const [Color(0xFF39404D), Color(0xFF5B6371)];
    if (code >= 51) return const [Color(0xFF4A6A88), Color(0xFF7C93A8)];
    if (code >= 3) return const [Color(0xFF5E7F9E), Color(0xFF8FA9C2)];
    return const [Color(0xFF2F7FD8), Color(0xFF6BB5F0)];
  }

  static Color _iconColor(int code, bool isDay) {
    if (code <= 1) return isDay ? const Color(0xFFFFD54F) : Colors.white;
    if (code >= 51 && code < 95) return const Color(0xFF9FD8FF);
    return Colors.white;
  }
}

/// The symbol for a WMO weather code.
IconData weatherIcon(int code, bool isDay) {
  if (code == 0 || code == 1) return isDay ? CupertinoIcons.sun_max_fill : CupertinoIcons.moon_fill;
  if (code == 2) return isDay ? CupertinoIcons.cloud_sun_fill : CupertinoIcons.cloud_moon_fill;
  if (code == 3) return CupertinoIcons.cloud_fill;
  if (code == 45 || code == 48) return CupertinoIcons.cloud_fog_fill;
  if (code >= 71 && code <= 77 || code == 85 || code == 86) return CupertinoIcons.snow;
  if (code >= 95) return CupertinoIcons.cloud_bolt_rain_fill;
  if (code >= 51) return CupertinoIcons.drop_fill;
  return CupertinoIcons.cloud_fill;
}

class _PlaceSearch extends StatefulWidget {
  const _PlaceSearch({required this.service});
  final WeatherService service;

  @override
  State<_PlaceSearch> createState() => _PlaceSearchState();
}

class _PlaceSearchState extends State<_PlaceSearch> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<WeatherPlace> _results = const <WeatherPlace>[];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => unawaited(_search(text)));
  }

  Future<void> _search(String text) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final found = await widget.service.search(text);
      if (!mounted || _query.text != text) return;
      setState(() => _results = found);
    } catch (_) {
      if (mounted) setState(() => _error = 'Search needs an internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                controller: _query,
                autofocus: true,
                onChanged: _changed,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Search for a city',
                  hintStyle: const TextStyle(color: Colors.white54),
                  prefixIcon: const Icon(CupertinoIcons.search, color: Colors.white54),
                  suffixIcon: _busy
                      ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                      : null,
                  filled: true,
                  fillColor: const Color(0xFF2C2C2E),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
              ),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: Colors.white70))),
            Expanded(
              child: ListView.builder(
                itemCount: _results.length,
                itemBuilder: (context, i) {
                  final place = _results[i];
                  return ListTile(
                    leading: const Icon(CupertinoIcons.location, color: Colors.white70),
                    title: Text(place.name, style: const TextStyle(color: Colors.white)),
                    subtitle: Text(place.region, style: const TextStyle(color: Colors.white54)),
                    onTap: () => Navigator.of(context).pop(place),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
