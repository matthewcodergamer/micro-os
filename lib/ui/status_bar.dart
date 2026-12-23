import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../core/format.dart';
import '../core/macos_design.dart';
import '../core/shell_mode.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../services/system_stats.dart';
import '../state/desktop_state.dart';
import 'glass.dart';

/// The macOS-style menu bar: Misty menu, the active app's menus, status
/// items (Wi-Fi, battery, Spotlight, Control Center) and the clock.
class StatusBar extends StatefulWidget {
  const StatusBar({
    super.key,
    required this.height,
    required this.onSpotlight,
    required this.onLaunchpad,
    required this.onControlCenter,
    required this.onLock,
    this.onOpenApp,
  });

  final double height;
  final VoidCallback onSpotlight;
  final VoidCallback onLaunchpad;
  final VoidCallback onControlCenter;
  final VoidCallback onLock;
  final ValueChanged<AppId>? onOpenApp;

  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final desktop = scope.desktop;
    final settings = scope.settings;
    final focused = desktop.focused;
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 720;
    final appName = focused?.app.title ?? 'Finder';

    return Material(
      color: Colors.transparent,
      // Frosted glass from the pre-blurred wallpaper (see glass.dart), not a
      // BackdropFilter: the menu bar spans the same pixels as maximised
      // windows, and blurring a region that contains the native X11
      // TextureView blanks it on some GPUs.
      child: Glass(
        tint: GlassTint.menuBar,
        rim: false,
        sheen: false,
        child: Container(
        height: widget.height,
        // The status bar includes the cutout inset, but the menu items must sit
        // in the clear strip below a notch or camera island.
        padding: EdgeInsets.only(
          top: math.max(0, widget.height - kMenuBarHeight),
          left: 8,
          right: 8,
        ),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Colors.black.withValues(alpha: 0.18),
              width: 0.6,
            ),
          ),
        ),
        child: Row(
          children: [
            // The menus shrink (the app name ellipsizes) before the status
            // items do, so a 360dp phone never overflows the bar.
            Expanded(
              child: Row(
                children: [
                  _MenuButton(
                    tooltip: 'Misty menu',
                    child: const Icon(CupertinoIcons.cloud_fill, size: 17, color: Colors.white),
                    items: () => [
                      _item('About Misty OS', () => widget.onOpenApp?.call(AppId.settings)),
                      _item('System Settings…', () => widget.onOpenApp?.call(AppId.settings)),
                      const PopupMenuDivider(),
                      _header('Experience'),
                      for (final experience in Experience.values)
                        CheckedPopupMenuItem<void>(
                          checked: settings.experience == experience,
                          onTap: () => settings.applyExperience(experience),
                          child: Text('${experience.title}  ·  ${experience.tagline}'),
                        ),
                      CheckedPopupMenuItem<void>(
                        checked: settings.cursorMode,
                        onTap: () => settings.setCursorMode(!settings.cursorMode),
                        child: const Text('Trackpad cursor'),
                      ),
                      const PopupMenuDivider(),
                      _item('Launchpad', widget.onLaunchpad),
                      _item('Lock Screen', widget.onLock),
                    ],
                  ),
                  Flexible(
                    child: _MenuButton(
                      tooltip: '$appName menu',
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: wide ? 180 : 140),
                        child: Text(
                          appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                      items: () => [
                        _item('About $appName', () => widget.onOpenApp?.call(AppId.settings)),
                        const PopupMenuDivider(),
                        _item(
                          'Hide $appName',
                          focused == null ? null : () => desktop.minimize(focused.id),
                        ),
                        _item(
                          'Quit $appName',
                          focused == null
                              ? null
                              : () {
                                  for (final w in [...desktop.windows]) {
                                    if (w.app == focused.app) desktop.close(w.id);
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                  if (wide) ...[
                    _MenuButton(
                      tooltip: 'File',
                      child: const _MenuLabel('File'),
                      items: () => [
                        _item(
                          'New Window',
                          () => desktop.open(focused?.app ?? AppId.files, newWindow: true),
                        ),
                        _item('New Terminal Window', () => desktop.open(AppId.terminal, newWindow: true)),
                        _item('New Note', () => desktop.open(AppId.notes)),
                        const PopupMenuDivider(),
                        _item('Close Window', focused == null ? null : () => desktop.close(focused.id)),
                      ],
                    ),
                    _MenuButton(
                      tooltip: 'Window',
                      child: const _MenuLabel('Window'),
                      items: () => _windowMenu(desktop, focused, screen),
                    ),
                  ],
                ],
              ),
            ),
            _NetworkAndBattery(stats: scope.stats, showPercent: screen.width >= 380),
            _StatusIcon(icon: CupertinoIcons.search, tooltip: 'Spotlight', onTap: widget.onSpotlight),
            // Launchpad also lives in the Dock; phones keep the bar uncluttered.
            if (screen.width >= 560)
              _StatusIcon(icon: CupertinoIcons.square_grid_3x2_fill, tooltip: 'Launchpad', onTap: widget.onLaunchpad),
            _StatusIcon(
              icon: Icons.toggle_on_outlined,
              glyph: const ControlCenterGlyph(),
              tooltip: 'Control Center',
              onTap: widget.onControlCenter,
            ),
            const SizedBox(width: 6),
            Text(
              // Phones show the time like iOS; wider screens add the day/date.
              screen.width < 520 ? lockTime(_now) : menuBarDate(_now, compact: !wide),
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  List<PopupMenuEntry<void>> _windowMenu(
    DesktopState desktop,
    ManagedWindow? focused,
    Size screen,
  ) {
    final arrangeable = focused != null && !focused.pinned ? focused : null;
    return [
      _item('Minimize', focused == null ? null : () => desktop.minimize(focused.id)),
      _item('Zoom', arrangeable == null ? null : () => desktop.toggleMaximize(arrangeable.id, screen)),
      _item('Tile Window to Left of Screen',
          arrangeable == null ? null : () => desktop.snap(arrangeable.id, SnapZone.left, screen)),
      _item('Tile Window to Right of Screen',
          arrangeable == null ? null : () => desktop.snap(arrangeable.id, SnapZone.right, screen)),
      const PopupMenuDivider(),
      _item('Show Desktop', desktop.windows.isEmpty ? null : desktop.toggleShowDesktop),
      if (desktop.windows.isNotEmpty) const PopupMenuDivider(),
      for (final window in desktop.ordered.reversed)
        CheckedPopupMenuItem<void>(
          checked: identical(window, focused),
          onTap: () => desktop.focus(window.id),
          child: Text(window.title, overflow: TextOverflow.ellipsis),
        ),
    ];
  }

  PopupMenuItem<void> _item(String label, VoidCallback? onTap) {
    return PopupMenuItem<void>(
      height: 36,
      enabled: onTap != null,
      onTap: onTap,
      child: Text(label, style: const TextStyle(fontSize: 13.5)),
    );
  }

  PopupMenuItem<void> _header(String label) {
    return PopupMenuItem<void>(
      enabled: false,
      height: 28,
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.45),
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
    );
  }
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.tooltip, required this.child, required this.items});

  final String tooltip;
  final Widget child;
  final List<PopupMenuEntry<void>> Function() items;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      offset: const Offset(0, 26),
      itemBuilder: (_) => items(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: child,
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.icon, required this.tooltip, required this.onTap, this.glyph});

  final IconData icon;

  /// Drawn instead of [icon] when set (the macOS-style Control Center
  /// switches).
  final Widget? glyph;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: glyph ?? Icon(icon, size: 18, color: Colors.white),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 28),
      onPressed: onTap,
      tooltip: tooltip,
    );
  }
}

/// Wi-Fi and battery, like the right side of the macOS menu bar.
class _NetworkAndBattery extends StatelessWidget {
  const _NetworkAndBattery({required this.stats, this.showPercent = true});

  final SystemStats stats;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: stats,
      builder: (context, _) {
        final online = stats.connection != 'offline';
        final level = stats.batteryLevel;
        return Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                online ? CupertinoIcons.wifi : CupertinoIcons.wifi_slash,
                size: 16,
                color: online ? Colors.white : Colors.white54,
              ),
              if (level > 0) ...[
                if (showPercent) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$level%',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ] else
                  const SizedBox(width: 6),
                const SizedBox(width: 3),
                _BatteryGlyph(level: level, charging: stats.charging),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _BatteryGlyph extends StatelessWidget {
  const _BatteryGlyph({required this.level, required this.charging});

  final int level;
  final bool charging;

  @override
  Widget build(BuildContext context) {
    final fill = (level.clamp(0, 100)) / 100;
    final color = charging
        ? Sequoia.green
        : level <= 20
            ? Sequoia.red
            : Colors.white;
    return SizedBox(
      width: 24,
      height: 12,
      child: Row(
        children: [
          Container(
            width: 21,
            height: 11,
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white70, width: 1),
              borderRadius: BorderRadius.circular(3),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: fill.toDouble(),
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
          ),
          Container(
            width: 2,
            height: 4,
            margin: const EdgeInsets.only(left: 1),
            decoration: BoxDecoration(
              color: Colors.white70,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ],
      ),
    );
  }
}


/// The macOS Control Center symbol: two stacked switches, the top one off
/// (outlined, knob on the left), the bottom one on (filled, knob on the
/// right).
class ControlCenterGlyph extends StatelessWidget {
  const ControlCenterGlyph({super.key, this.size = 17, this.color = Colors.white});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _ControlCenterPainter(color)),
    );
  }
}

class _ControlCenterPainter extends CustomPainter {
  const _ControlCenterPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 16;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35 * u;
    final fill = Paint()..color = color;

    // Top switch: outlined, knob left.
    final top = RRect.fromLTRBR(1.2 * u, 2.2 * u, 14.8 * u, 7.4 * u, Radius.circular(2.6 * u));
    canvas.drawRRect(top, line);
    canvas.drawCircle(Offset(4.0 * u, 4.8 * u), 1.75 * u, fill);

    // Bottom switch: filled, with the knob punched out on the right.
    canvas.saveLayer(Offset.zero & size, Paint());
    final bottom = RRect.fromLTRBR(1.2 * u, 8.6 * u, 14.8 * u, 13.8 * u, Radius.circular(2.6 * u));
    canvas.drawRRect(bottom, fill);
    canvas.drawCircle(
      Offset(12.0 * u, 11.2 * u),
      1.75 * u,
      Paint()..blendMode = BlendMode.clear,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ControlCenterPainter oldDelegate) => oldDelegate.color != color;
}
