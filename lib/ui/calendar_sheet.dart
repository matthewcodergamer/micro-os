import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/format.dart';
import 'glass.dart';

/// Opens the expanded clock and calendar, the way tapping the date widget or
/// the clock does on iOS and macOS: the screen blurs and a frosted panel shows
/// the live time and a month you can page through.
Future<void> showCalendarSheet(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close calendar',
    barrierColor: Colors.black.withValues(alpha: 0.2),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (context, animation, secondaryAnimation) => const _CalendarSheet(),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return AnimatedBuilder(
        animation: curved,
        builder: (context, child) => BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14 * curved.value, sigmaY: 14 * curved.value),
          child: child,
        ),
        child: FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.9, end: 1).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
}

class _CalendarSheet extends StatefulWidget {
  const _CalendarSheet();

  @override
  State<_CalendarSheet> createState() => _CalendarSheetState();
}

class _CalendarSheetState extends State<_CalendarSheet> {
  late DateTime _now = DateTime.now();
  late DateTime _month = DateTime(_now.year, _now.month);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _shift(int months) {
    setState(() => _month = DateTime(_month.year, _month.month + months));
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = width < 460 ? width - 32 : 420.0;
    final seconds = _now.second.toString().padLeft(2, '0');
    return SafeArea(
      child: Center(
        child: SizedBox(
          width: panelWidth,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The clock, large, like the lock screen.
                Text(
                  lockTime(_now),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 72,
                    fontWeight: FontWeight.w300,
                    height: 1,
                    letterSpacing: -2,
                    shadows: [Shadow(color: Color(0x66000000), blurRadius: 12)],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${meridiem(_now)} · :$seconds · ${longDate(_now)}',
                  style: const TextStyle(
                    color: Color(0xE6FFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    shadows: [Shadow(color: Color(0x66000000), blurRadius: 8)],
                  ),
                ),
                const SizedBox(height: 22),
                Glass(
                  borderRadius: BorderRadius.circular(28),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: _MonthView(
                    month: _month,
                    today: _now,
                    onPrevious: () => _shift(-1),
                    onNext: () => _shift(1),
                    onToday: () => setState(() => _month = DateTime(_now.year, _now.month)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthView extends StatelessWidget {
  const _MonthView({
    required this.month,
    required this.today,
    required this.onPrevious,
    required this.onNext,
    required this.onToday,
  });

  final DateTime month;
  final DateTime today;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onToday;

  static const _initials = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    // Sunday-first grid, like the iOS calendar in the US.
    final leading = DateTime(month.year, month.month).weekday % 7;
    final cells = leading + daysInMonth;
    final rows = (cells / 7).ceil();
    final isCurrentMonth = month.year == today.year && month.month == today.month;
    return GestureDetector(
      // Swipe left/right to change month.
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -200) onNext();
        if (velocity > 200) onPrevious();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${monthLong(month)} ${month.year}',
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              if (!isCurrentMonth)
                TextButton(
                  onPressed: onToday,
                  child: const Text('Today', style: TextStyle(color: Color(0xFFFF6961), fontWeight: FontWeight.w600)),
                ),
              IconButton(
                tooltip: 'Previous month',
                onPressed: onPrevious,
                icon: const Icon(CupertinoIcons.chevron_left, size: 17, color: Color(0xFFFF6961)),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: onNext,
                icon: const Icon(CupertinoIcons.chevron_right, size: 16, color: Color(0xFFFF6961)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final letter in _initials)
                Expanded(
                  child: Center(
                    child: Text(
                      letter,
                      style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var row = 0; row < rows; row++)
            Row(
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(child: _day(row * 7 + column - leading + 1, daysInMonth, isCurrentMonth)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _day(int day, int daysInMonth, bool isCurrentMonth) {
    if (day < 1 || day > daysInMonth) return const SizedBox(height: 40);
    final isToday = isCurrentMonth && day == today.day;
    return SizedBox(
      height: 40,
      child: Center(
        child: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: isToday
              ? const BoxDecoration(color: Color(0xFFFF453A), shape: BoxShape.circle)
              : null,
          child: Text(
            '$day',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}
