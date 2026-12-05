import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/macos_design.dart';
import '../core/shell_mode.dart';
import '../services/desktop_audio.dart';
import '../services/linux_runtime.dart';
import '../services/settings_store.dart';
import '../services/system_controls.dart';
import '../services/system_stats.dart';
import 'glass.dart';

/// macOS Sequoia-inspired Control Center.
///
/// The panel intentionally avoids a live [BackdropFilter]: on Android the
/// native X11 desktop is an AndroidView, and blurring a region that contains a
/// platform view can turn into a flat grey rectangle on several GPUs. Layered
/// gradients, hairline borders and a soft shadow give the same depth while
/// staying stable over both the wallpaper and the native desktop.
class ControlCenterOverlay extends StatelessWidget {
  const ControlCenterOverlay({
    super.key,
    required this.topPadding,
    required this.onClose,
    required this.runtime,
    required this.stats,
    this.settings,
    this.onOpenDesktop,
    this.onOpenSettings,
    this.onLock,
  });

  final double topPadding;
  final VoidCallback onClose;
  final LinuxRuntime runtime;
  final SystemStats stats;

  /// When given, Control Center shows the Desktop / Mobile switch.
  final SettingsStore? settings;
  final VoidCallback? onOpenDesktop;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onLock;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final panelWidth = math.min(360.0, media.size.width - 20);
    final top = topPadding + 8;
    final maxHeight = math.max(
      260.0,
      media.size.height - top - media.padding.bottom - 12,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClose,
            child: const ColoredBox(color: Color(0x26000000)),
          ),
        ),
        Positioned(
          top: top,
          right: 10,
          width: panelWidth,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Transform.scale(
              scale: 0.94 + 0.06 * value,
              alignment: Alignment.topRight,
              child: Opacity(
                opacity: value.clamp(0.0, 1.0).toDouble(),
                child: child,
              ),
            ),
            child: _panel(context, panelWidth, maxHeight),
          ),
        ),
      ],
    );
  }

  Widget _panel(BuildContext context, double width, double maxHeight) {
    // macOS Tahoe Control Center: a frosted panel of rounded glass modules,
    // circular toggles and pill sliders. No header; tap outside to close.
    final ready = runtime.isReady;
    final busy = runtime.isBusy;
    final linuxValue = ready
        ? 'Ubuntu ready'
        : busy
            ? 'Unpacking ${(runtime.progress * 100).round()}%'
            : 'Not set up';
    final online = stats.connection != 'offline';
    return Glass(
      borderRadius: BorderRadius.circular(30),
      tint: const Color(0x5C2A2A33),
      shadow: true,
      child: Container(
        width: width,
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 11,
                      child: _CCModule(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ConnectivityTiles(
                              fallback: _CCToggleRow(
                                icon: switch (stats.connection) {
                                  'mobile' => Icons.signal_cellular_alt_rounded,
                                  'ethernet' => Icons.settings_ethernet_rounded,
                                  'offline' => Icons.wifi_off_rounded,
                                  _ => Icons.wifi_rounded,
                                },
                                accent: Sequoia.blue,
                                active: online,
                                title: _networkTitle(stats.connection),
                                subtitle: online ? 'Connected' : 'Not connected',
                              ),
                            ),
                            const SizedBox(height: 8),
                            _CCToggleRow(
                              icon: stats.charging
                                  ? Icons.battery_charging_full_rounded
                                  : Icons.battery_full_rounded,
                              accent: Sequoia.green,
                              active: stats.batteryLevel > 0,
                              title: 'Battery',
                              subtitle: '${stats.batteryLevel}%${stats.charging ? ' · Charging' : ''}',
                            ),
                            const SizedBox(height: 8),
                            _CCToggleRow(
                              icon: Icons.terminal_rounded,
                              accent: ready ? Sequoia.green : Sequoia.orange,
                              active: ready || busy,
                              title: 'Linux',
                              subtitle: linuxValue,
                              onTap: ready ? onOpenDesktop : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 9,
                      child: _CCModule(
                        onTap: ready ? onOpenDesktop : null,
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: ready ? 0.95 : 0.2),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.desktop_windows_rounded,
                                size: 21,
                                color: ready ? Sequoia.blue : Colors.white,
                              ),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'Linux Desktop',
                              style: _ccTitle,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              ready ? 'Tap to open' : linuxValue,
                              style: _ccSubtitle,
                            ),
                            if (busy) ...[
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: runtime.progress.clamp(0.0, 1.0).toDouble(),
                                  minHeight: 4,
                                  backgroundColor: Colors.white.withValues(alpha: 0.18),
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (settings != null) ...[
                const SizedBox(height: 10),
                _experienceRow(settings!),
              ],
              const _DisplayCard(),
              const SizedBox(height: 10),
              const _SoundCard(),
              const SizedBox(height: 10),
              _memoryCard(),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (onOpenSettings != null)
                    _CCRoundButton(
                      icon: Icons.settings_rounded,
                      label: 'Settings',
                      onTap: onOpenSettings!,
                    ),
                  if (onOpenDesktop != null)
                    _CCRoundButton(
                      icon: Icons.desktop_windows_rounded,
                      label: 'Desktop',
                      onTap: onOpenDesktop!,
                    ),
                  if (onLock != null)
                    _CCRoundButton(
                      icon: Icons.lock_rounded,
                      label: 'Lock',
                      onTap: onLock!,
                    ),
                  _CCRoundButton(
                    icon: Icons.close_rounded,
                    label: 'Close',
                    onTap: onClose,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Desktop / Mobile as two round toggles in one pill, plus the trackpad
  /// cursor, like the small toggle tiles in Tahoe's Control Center.
  Widget _experienceRow(SettingsStore settings) {
    final current = settings.experience;
    return Row(
      children: [
        Expanded(
          child: _CCModule(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                for (final experience in Experience.values) ...[
                  Expanded(
                    child: _CCToggleRow(
                      icon: experience == Experience.desktop
                          ? Icons.mouse_rounded
                          : Icons.phone_iphone_rounded,
                      accent: Sequoia.blue,
                      active: current == experience,
                      title: experience.title,
                      subtitle: experience == Experience.desktop ? 'Windows' : 'Full screen',
                      onTap: () => settings.applyExperience(experience),
                    ),
                  ),
                  if (experience != Experience.values.last) const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        _CCModule(
          onTap: () => settings.setCursorMode(!settings.cursorMode),
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CCCircle(
                icon: Icons.ads_click_rounded,
                active: settings.cursorMode,
                accent: Sequoia.blue,
              ),
              const SizedBox(height: 4),
              const Text('Cursor', style: _ccSubtitle),
            ],
          ),
        ),
      ],
    );
  }

  Widget _memoryCard() {
    final ramTotal = stats.ramTotalMb;
    final swapTotal = stats.swapTotalMb;
    final ramFraction = ramTotal > 0
        ? (stats.ramUsedMb / ramTotal).clamp(0.0, 1.0).toDouble()
        : null;
    final swapFraction = swapTotal > 0
        ? (stats.swapUsedMb / swapTotal).clamp(0.0, 1.0).toDouble()
        : null;
    return _CCModule(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      child: Column(
        children: [
          _MeterRow(
            icon: Icons.memory_rounded,
            label: 'Memory',
            value: ramTotal > 0
                ? '${_megabytes(stats.ramUsedMb)} / ${_megabytes(ramTotal)}'
                : _megabytes(stats.ramUsedMb),
            fraction: ramFraction ?? 0,
            color: Sequoia.blue,
          ),
          const SizedBox(height: 11),
          _MeterRow(
            icon: Icons.storage_rounded,
            label: 'ZRAM',
            value: swapTotal > 0
                ? '${_megabytes(stats.swapUsedMb)} / ${_megabytes(swapTotal)}'
                : 'Unavailable',
            fraction: swapFraction ?? 0,
            color: Sequoia.purple,
          ),
        ],
      ),
    );
  }

  String _networkTitle(String connection) {
    return switch (connection) {
      'mobile' => 'Mobile Data',
      'ethernet' => 'Ethernet',
      'wifi' || 'offline' => 'Wi-Fi',
      _ => 'Network',
    };
  }

  static String _megabytes(int mb) {
    if (mb <= 0) return '0 MB';
    if (mb >= 1024) {
      final gb = mb / 1024;
      return gb >= 10 ? '${gb.round()} GB' : '${gb.toStringAsFixed(1)} GB';
    }
    return '$mb MB';
  }
}

/// Wi-Fi, Bluetooth and VPN as real switches (see [SystemControls]). Where
/// the phone does not let Misty read them (the browser edition), the plain
/// connection status in [fallback] is shown instead.
class _ConnectivityTiles extends StatefulWidget {
  const _ConnectivityTiles({required this.fallback});

  final Widget fallback;

  @override
  State<_ConnectivityTiles> createState() => _ConnectivityTilesState();
}

class _ConnectivityTilesState extends State<_ConnectivityTiles> {
  @override
  void initState() {
    super.initState();
    systemControls.watch();
  }

  @override
  void dispose() {
    systemControls.unwatch();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: systemControls,
      builder: (context, _) {
        final c = systemControls;
        if (!c.available) return widget.fallback;
        final bt = c.bluetoothEnabled;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CCToggleRow(
              icon: c.wifiEnabled ? Icons.wifi_rounded : Icons.wifi_off_rounded,
              accent: Sequoia.blue,
              active: c.wifiEnabled,
              title: 'Wi-Fi',
              subtitle: c.onWifi
                  ? 'Connected'
                  : (c.wifiEnabled ? (c.onCellular ? 'On · using mobile data' : 'On · not connected') : 'Off'),
              onTap: () => c.setWifi(!c.wifiEnabled),
              onLongPress: () => c.openPanel('wifi'),
            ),
            const SizedBox(height: 8),
            _CCToggleRow(
              icon: bt == true ? Icons.bluetooth_rounded : Icons.bluetooth_disabled_rounded,
              accent: Sequoia.blue,
              active: bt == true,
              title: 'Bluetooth',
              subtitle: !c.bluetoothAvailable
                  ? 'Not available'
                  : bt == null
                      ? 'Tap to open settings'
                      : bt
                          ? (c.bluetoothPaired.isEmpty ? 'On' : 'On · ${c.bluetoothPaired.length} paired')
                          : 'Off',
              onTap: !c.bluetoothAvailable
                  ? null
                  : (bt == null ? () => c.openPanel('bluetooth') : () => c.setBluetooth(!bt)),
              onLongPress: () => c.openPanel('bluetooth'),
            ),
            const SizedBox(height: 8),
            _CCToggleRow(
              icon: Icons.vpn_lock_rounded,
              accent: Sequoia.blue,
              active: c.vpnActive,
              title: 'VPN',
              subtitle: c.vpnActive ? 'Connected' : 'Not connected',
              onTap: () => c.openPanel('vpn'),
            ),
            if (c.note != null) ...[
              const SizedBox(height: 6),
              Text(c.note!, style: _ccSubtitle),
            ],
          ],
        );
      },
    );
  }
}

/// Brightness and media volume, the phone's own (hidden in the browser).
class _DisplayCard extends StatelessWidget {
  const _DisplayCard();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: systemControls,
      builder: (context, _) {
        final c = systemControls;
        if (!c.available) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _CCModule(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('Display', style: _ccTitle),
                    const Spacer(),
                    if (!c.brightnessIsSystem)
                      GestureDetector(
                        onTap: c.useSystemBrightness,
                        child: const Text('Auto', style: _ccSubtitle),
                      ),
                  ],
                ),
                _ccSlider(context,
                    value: c.brightness,
                    low: Icons.brightness_low_rounded,
                    high: Icons.brightness_high_rounded,
                    label: 'Brightness',
                    onChanged: c.setBrightness),
                const SizedBox(height: 4),
                const Text('Volume', style: _ccTitle),
                _ccSlider(context,
                    value: c.volume,
                    low: c.volume <= 0.001 ? Icons.volume_off_rounded : Icons.volume_mute_rounded,
                    high: Icons.volume_up_rounded,
                    label: 'Volume',
                    onChanged: c.setVolume),
              ],
            ),
          ),
        );
      },
    );
  }
}

Widget _ccSlider(
  BuildContext context, {
  required double value,
  required IconData low,
  required IconData high,
  required String label,
  required ValueChanged<double> onChanged,
}) {
  return Row(
    children: [
      Icon(low, size: 17, color: Colors.white70),
      Expanded(
        child: Material(
          type: MaterialType.transparency,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 22,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 0, pressedElevation: 0),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: value.clamp(0.0, 1.0),
              onChanged: onChanged,
              semanticFormatterCallback: (v) => '$label ${(v * 100).round()}%',
            ),
          ),
        ),
      ),
      Icon(high, size: 18, color: Colors.white70),
    ],
  );
}

/// macOS-style Sound slider for everything the Linux side plays (YouTube in
/// the browser, VLC, music). The phone's volume keys still set the overall
/// level; this is the Linux output's own level on top of it.
class _SoundCard extends StatefulWidget {
  const _SoundCard();

  @override
  State<_SoundCard> createState() => _SoundCardState();
}

class _SoundCardState extends State<_SoundCard> {
  double _value = DesktopAudio.volume;

  void _set(double value) {
    setState(() => _value = value);
    DesktopAudio.setVolume(value);
  }

  @override
  Widget build(BuildContext context) {
    return _CCModule(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Linux Sound', style: _ccTitle),
          const SizedBox(height: 6),
          Row(
            children: [
              GestureDetector(
                onTap: () => _set(_value <= 0.001 ? 1 : 0),
                child: Icon(
                  _value <= 0.001 ? Icons.volume_off_rounded : Icons.volume_mute_rounded,
                  size: 17,
                  color: Colors.white70,
                ),
              ),
              Expanded(
                // Slider needs a Material ancestor; the panel is glass.
                child: Material(
                  type: MaterialType.transparency,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 22,
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                      thumbColor: Colors.white,
                      overlayShape: SliderComponentShape.noOverlay,
                      // The knob is the round end of the white fill, as in
                      // Control Center; no shadow ring around it.
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 11,
                        elevation: 0,
                        pressedElevation: 0,
                      ),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      value: _value,
                      onChanged: _set,
                      semanticFormatterCallback: (v) => 'Sound ${(v * 100).round()}%',
                    ),
                  ),
                ),
              ),
              const Icon(Icons.volume_up_rounded, size: 18, color: Colors.white70),
            ],
          ),
        ],
      ),
    );
  }
}

const TextStyle _ccTitle = TextStyle(
  color: Colors.white,
  fontSize: 13,
  fontWeight: FontWeight.w600,
  letterSpacing: -0.1,
  decoration: TextDecoration.none,
);

const TextStyle _ccSubtitle = TextStyle(
  color: Color(0xB3FFFFFF),
  fontSize: 11,
  fontWeight: FontWeight.w500,
  decoration: TextDecoration.none,
);

/// A rounded glass module: the lighter plates on Control Center's panel.
class _CCModule extends StatelessWidget {
  const _CCModule({required this.child, this.padding, this.onTap});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final module = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.20),
            Colors.white.withValues(alpha: 0.11),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
      ),
      child: child,
    );
    if (onTap == null) return module;
    return _Press(onTap: onTap!, child: module);
  }
}

/// A circular toggle: white with a coloured glyph when on, frosted when off.
class _CCCircle extends StatelessWidget {
  const _CCCircle({required this.icon, required this.active, required this.accent});

  static const double size = 34;

  final IconData icon;
  final bool active;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: active ? Colors.white : Colors.white.withValues(alpha: 0.18),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: size * 0.52, color: active ? accent : Colors.white),
    );
  }
}

/// Circle toggle with a title and a status line, as in Tahoe's Wi-Fi tile.
class _CCToggleRow extends StatelessWidget {
  const _CCToggleRow({
    required this.icon,
    required this.accent,
    required this.active,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final Color accent;
  final bool active;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        _CCCircle(icon: icon, active: active, accent: accent),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ccTitle),
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ccSubtitle),
            ],
          ),
        ),
      ],
    );
    if (onTap == null) return row;
    return _Press(onTap: onTap!, onLongPress: onLongPress, child: row);
  }
}

/// A large round button with a caption, for the bottom row.
class _CCRoundButton extends StatelessWidget {
  const _CCRoundButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Press(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
            ),
            child: Icon(icon, size: 21, color: Colors.white),
          ),
          const SizedBox(height: 5),
          Text(label, style: _ccSubtitle),
        ],
      ),
    );
  }
}

/// Shrinks a little while pressed, like Control Center controls.
class _Press extends StatefulWidget {
  const _Press({required this.onTap, required this.child, this.onLongPress});

  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? 0.95 : 1,
        duration: const Duration(milliseconds: 110),
        child: widget.child,
      ),
    );
  }
}

class _MeterRow extends StatelessWidget {
  const _MeterRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.fraction,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final double? fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: Colors.white60),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                decoration: TextDecoration.none,
              ),
            ),
            const Spacer(),
            Text(
              value,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 11,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
            color: color,
          ),
        ),
      ],
    );
  }
}

