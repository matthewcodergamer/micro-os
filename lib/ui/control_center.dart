import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/macos_design.dart';
import '../core/shell_mode.dart';
import '../services/desktop_audio.dart';
import '../services/linux_runtime.dart';
import '../services/settings_store.dart';
import '../services/system_controls.dart';
import '../services/system_stats.dart';
import 'glass.dart';

/// Control Center, laid out on one grid of equal cells.
///
/// * Mobile: like iOS, the whole screen frosts over and the controls sit on a
///   four-column grid, so nothing behind them competes for attention.
/// * Desktop: the same grid as a compact panel under the menu bar.
///
/// The frost comes from the pre-blurred wallpaper (see glass.dart), never a
/// live [BackdropFilter]: blurring a region that contains the native X11 view
/// turns into a flat grey rectangle on several Android GPUs.
class ControlCenterOverlay extends StatelessWidget {
  const ControlCenterOverlay({
    super.key,
    required this.topPadding,
    this.fromBottom,
    required this.onClose,
    required this.runtime,
    required this.stats,
    this.mobile = false,
    this.settings,
    this.onOpenDesktop,
    this.onOpenSettings,
    this.onShowWindows,
    this.onLock,
  });

  final double topPadding;

  /// Set by the taskbar layout: the panel rises this far above the bottom
  /// edge instead of hanging from the menu bar.
  final double? fromBottom;
  final VoidCallback onClose;
  final LinuxRuntime runtime;
  final SystemStats stats;

  /// Full-screen iOS presentation instead of the menu-bar panel.
  final bool mobile;

  /// When given, Control Center shows the Desktop / Mobile switch.
  final SettingsStore? settings;
  final VoidCallback? onOpenDesktop;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onShowWindows;
  final VoidCallback? onLock;

  static const double _gap = 14;

  @override
  Widget build(BuildContext context) {
    return mobile ? _fullScreen(context) : _panel(context);
  }

  Widget _fullScreen(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A landscape phone is too short for the stack, so the two halves of the
    // grid sit side by side there.
    final sideBySide = size.width > size.height && size.height < 520;
    final available = size.width - 48;
    final width = sideBySide ? math.min(available, 640.0) : math.min(available, 360.0);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -250) onClose();
      },
      child: FrostedWallpaper(
        tint: const Color(0x8C000000),
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24, topPadding + (sideBySide ? 8 : 26), 24, 24),
            child: SizedBox(width: width, child: _grid(width, _gap, sideBySide)),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = math.min(312.0, media.size.width - 20);
    final top = topPadding + 8;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onClose),
        ),
        Positioned(
          top: fromBottom == null ? top : null,
          bottom: fromBottom == null ? null : fromBottom! + 8,
          right: 10,
          width: width,
          child: Glass(
            borderRadius: BorderRadius.circular(26),
            tint: const Color(0x99121216),
            shadow: true,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(240, media.size.height - top - (fromBottom ?? media.padding.bottom) - 12),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: _grid(width - 24, 10, false),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _grid(double width, double gap, bool sideBySide) {
    final half = sideBySide ? (width - gap) / 2 : width;
    final cell = (half - gap * 3) / 4;
    final block = cell * 2 + gap;
    final top = SizedBox(
      height: block,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: block, child: _ConnectivitySquare(stats: stats)),
          SizedBox(width: gap),
          SizedBox(
            width: block,
            child: _LinuxSquare(runtime: runtime, stats: stats, onTap: runtime.isReady ? onOpenDesktop : null),
          ),
        ],
      ),
    );
    final middle = SizedBox(
      height: block,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: block,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: cell,
                  child: settings == null ? const SizedBox.shrink() : _ExperienceSwitch(settings: settings!),
                ),
                SizedBox(height: gap),
                SizedBox(
                  height: cell,
                  child: Row(
                    children: [
                      if (settings != null)
                        _CircleCell(
                          size: cell,
                          icon: CupertinoIcons.cursor_rays,
                          label: 'Trackpad cursor',
                          active: settings!.cursorMode,
                          onTap: () => settings!.setCursorMode(!settings!.cursorMode),
                        ),
                      SizedBox(width: gap),
                      _LinuxSoundCell(size: cell),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: gap),
          SizedBox(width: block, child: _Sliders(gap: gap, stats: stats)),
        ],
      ),
    );
    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (onOpenSettings != null)
          _CircleCell(size: cell, icon: CupertinoIcons.gear_alt_fill, label: 'Settings', caption: 'Settings', onTap: onOpenSettings!),
        if (onOpenDesktop != null)
          _CircleCell(size: cell, icon: CupertinoIcons.device_desktop, label: 'Linux desktop', caption: 'Linux', onTap: onOpenDesktop!),
        if (onShowWindows != null)
          _CircleCell(size: cell, icon: CupertinoIcons.rectangle_stack_fill, label: 'Open apps', caption: 'Apps', onTap: onShowWindows!),
        if (onLock != null)
          _CircleCell(size: cell, icon: CupertinoIcons.lock_fill, label: 'Lock', caption: 'Lock', onTap: onLock!),
      ],
    );
    if (sideBySide) {
      return Column(
        children: [
          Row(children: [SizedBox(width: half, child: top), SizedBox(width: gap), SizedBox(width: half, child: middle)]),
          SizedBox(height: gap),
          SizedBox(width: half, child: actions),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [top, SizedBox(height: gap), middle, SizedBox(height: gap), actions],
    );
  }
}

/// Wi-Fi, Bluetooth, mobile data and VPN as big round toggles, like iOS.
/// Wi-Fi and Bluetooth really switch the radios (see [SystemControls]); where
/// Android refuses, its own panel opens. Long-press opens the system panel.
/// Without phone access (the browser edition) the square only shows status.
class _ConnectivitySquare extends StatefulWidget {
  const _ConnectivitySquare({required this.stats});

  final SystemStats stats;

  @override
  State<_ConnectivitySquare> createState() => _ConnectivitySquareState();
}

class _ConnectivitySquareState extends State<_ConnectivitySquare> {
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
        final live = c.available;
        final online = widget.stats.connection != 'offline';
        final wifiOn = live ? c.wifiEnabled : widget.stats.connection == 'wifi';
        final bt = c.bluetoothEnabled;
        final cells = <Widget>[
          _RoundToggle(
            icon: wifiOn ? CupertinoIcons.wifi : CupertinoIcons.wifi_slash,
            active: wifiOn,
            color: Sequoia.blue,
            label: 'Wi-Fi',
            onTap: live ? () => c.setWifi(!c.wifiEnabled) : null,
            onLongPress: live ? () => c.openPanel('wifi') : null,
          ),
          if (live)
            _RoundToggle(
              icon: bt == true ? CupertinoIcons.bluetooth : Icons.bluetooth_disabled_rounded,
              active: bt == true,
              color: Sequoia.blue,
              label: 'Bluetooth',
              onTap: !c.bluetoothAvailable
                  ? null
                  : (bt == null ? () => c.openPanel('bluetooth') : () => c.setBluetooth(!bt)),
              onLongPress: () => c.openPanel('bluetooth'),
            )
          else
            _RoundToggle(
              icon: online ? CupertinoIcons.globe : Icons.public_off_rounded,
              active: online,
              color: Sequoia.green,
              label: online ? 'Online' : 'Offline',
            ),
          if (live) ...[
            _RoundToggle(
              icon: Icons.signal_cellular_alt_rounded,
              active: c.onCellular,
              color: Sequoia.green,
              label: 'Mobile Data',
              onTap: () => c.openPanel('internet'),
            ),
            _RoundToggle(
              icon: Icons.vpn_lock_rounded,
              active: c.vpnActive,
              color: Sequoia.blue,
              label: 'VPN',
              onTap: () => c.openPanel('vpn'),
            ),
          ],
        ];
        return _Module(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              for (var i = 0; i < cells.length; i += 2)
                Expanded(
                  child: Row(
                    children: [
                      Expanded(child: cells[i]),
                      if (i + 1 < cells.length) Expanded(child: cells[i + 1]),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The Linux system: its state, and how much memory is left for apps.
class _LinuxSquare extends StatelessWidget {
  const _LinuxSquare({required this.runtime, required this.stats, this.onTap});

  final LinuxRuntime runtime;
  final SystemStats stats;
  final VoidCallback? onTap;

  static String _gb(int mb) => mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '$mb MB';

  @override
  Widget build(BuildContext context) {
    final ready = runtime.isReady;
    final busy = runtime.isBusy;
    final total = stats.ramTotalMb;
    final free = math.max(0, total - stats.ramUsedMb);
    final level = busy
        ? runtime.progress.clamp(0.0, 1.0).toDouble()
        : (total > 0 ? (stats.ramUsedMb / total).clamp(0.0, 1.0).toDouble() : null);
    return _Module(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_rounded, size: 22, color: ready ? Colors.white : Colors.white54),
              const Spacer(),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ready ? Sequoia.green : Sequoia.orange,
                ),
              ),
            ],
          ),
          const Spacer(),
          const Text('Linux', style: _title),
          Text(
            busy
                ? 'Unpacking ${(runtime.progress * 100).round()}%'
                : ready
                    ? (total > 0 ? '${_gb(free)} free' : 'Ready')
                    : 'Not set up',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _subtitle,
          ),
          if (level != null) ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: level,
                minHeight: 4,
                backgroundColor: Colors.white.withValues(alpha: 0.18),
                color: !busy && level > 0.88 ? Sequoia.orange : Colors.white,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Mobile / Desktop as one two-part switch.
class _ExperienceSwitch extends StatelessWidget {
  const _ExperienceSwitch({required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) {
    final current = settings.experience;
    return _Module(
      pill: true,
      padding: const EdgeInsets.all(5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final experience in const [Experience.mobile, Experience.desktop])
            Expanded(
              child: _Press(
                label: '${experience.title} experience',
                selected: current == experience,
                onTap: () => settings.applyExperience(experience),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: current == experience ? Colors.white : Colors.transparent,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        experience == Experience.desktop ? CupertinoIcons.device_laptop : CupertinoIcons.device_phone_portrait,
                        size: 20,
                        color: current == experience ? const Color(0xFF1C1C1E) : Colors.white,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        experience.title,
                        style: _subtitle.copyWith(
                          color: current == experience ? const Color(0xFF1C1C1E) : Colors.white70,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Mutes everything Linux plays (YouTube in Chrome, VLC, music) without
/// touching the phone's own volume.
class _LinuxSoundCell extends StatefulWidget {
  const _LinuxSoundCell({required this.size});

  final double size;

  @override
  State<_LinuxSoundCell> createState() => _LinuxSoundCellState();
}

class _LinuxSoundCellState extends State<_LinuxSoundCell> {
  bool get _on => DesktopAudio.volume > 0.001;

  @override
  Widget build(BuildContext context) {
    return _CircleCell(
      size: widget.size,
      icon: _on ? CupertinoIcons.music_note : CupertinoIcons.speaker_slash_fill,
      label: 'Linux sound',
      active: _on,
      onTap: () async {
        await DesktopAudio.setVolume(_on ? 0 : 1);
        if (mounted) setState(() {});
      },
    );
  }
}

/// Brightness and volume as the tall iOS sliders: the phone's own levels.
/// The browser cannot change either, so it shows the battery instead.
class _Sliders extends StatelessWidget {
  const _Sliders({required this.gap, required this.stats});

  final double gap;
  final SystemStats stats;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: systemControls,
      builder: (context, _) {
        final c = systemControls;
        if (!c.available) return _BatterySquare(stats: stats);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _TallSlider(
                value: c.brightness,
                icon: c.brightnessIsSystem ? CupertinoIcons.circle_lefthalf_fill : CupertinoIcons.sun_max_fill,
                label: 'Brightness',
                onChanged: c.setBrightness,
                onLongPress: c.useSystemBrightness,
              ),
            ),
            SizedBox(width: gap),
            Expanded(
              child: _TallSlider(
                value: c.volume,
                icon: c.volume <= 0.001
                    ? CupertinoIcons.speaker_slash_fill
                    : c.volume < 0.5
                        ? CupertinoIcons.speaker_1_fill
                        : CupertinoIcons.speaker_2_fill,
                label: 'Volume',
                onChanged: c.setVolume,
                onLongPress: () => c.openPanel('volume'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BatterySquare extends StatelessWidget {
  const _BatterySquare({required this.stats});

  final SystemStats stats;

  @override
  Widget build(BuildContext context) {
    final level = stats.batteryLevel;
    final known = level > 0;
    return _Module(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            stats.charging ? Icons.battery_charging_full_rounded : Icons.battery_full_rounded,
            size: 22,
            color: known && level <= 20 && !stats.charging ? Sequoia.red : Sequoia.green,
          ),
          const Spacer(),
          const Text('Battery', style: _title),
          Text(known ? '$level%${stats.charging ? ' · Charging' : ''}' : 'Not reported', style: _subtitle),
        ],
      ),
    );
  }
}

/// A tall rounded slider whose white fill follows the finger, icon at the
/// bottom, as in iOS Control Center.
class _TallSlider extends StatelessWidget {
  const _TallSlider({
    required this.value,
    required this.icon,
    required this.label,
    required this.onChanged,
    this.onLongPress,
  });

  final double value;
  final IconData icon;
  final String label;
  final ValueChanged<double> onChanged;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final v = value.clamp(0.0, 1.0).toDouble();
        void set(Offset local) => onChanged((1 - local.dy / height).clamp(0.0, 1.0).toDouble());
        return Semantics(
          slider: true,
          label: label,
          value: '${(v * 100).round()}%',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => set(d.localPosition),
            onVerticalDragUpdate: (d) => set(d.localPosition),
            // Claims the gesture so a drag here never closes Control Center.
            onVerticalDragEnd: (_) {},
            onLongPress: onLongPress,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(_radius),
              child: ColoredBox(
                color: _plate,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    SizedBox(
                      height: height * v,
                      width: double.infinity,
                      child: const ColoredBox(color: Color(0xF2FFFFFF)),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Icon(icon, size: 24, color: v > 0.17 ? const Color(0xFF48484A) : Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A round button inside the connectivity square.
class _RoundToggle extends StatelessWidget {
  const _RoundToggle({
    required this.icon,
    required this.active,
    required this.color,
    required this.label,
    this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final bool active;
  final Color color;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = math.min(56.0, math.min(constraints.maxWidth, constraints.maxHeight) - 6);
        final circle = AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? color : Colors.white.withValues(alpha: 0.14),
          ),
          child: Icon(icon, size: size * 0.48, color: Colors.white),
        );
        return Center(
          child: _Press(label: label, selected: active, onTap: onTap, onLongPress: onLongPress, child: circle),
        );
      },
    );
  }
}

/// One grid cell holding a round control; white when switched on.
class _CircleCell extends StatelessWidget {
  const _CircleCell({
    required this.size,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.caption,
  });

  final double size;
  final IconData icon;
  final String label;
  final String? caption;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final circle = _Press(
      label: label,
      selected: active,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: active ? Colors.white : _plate),
        child: Icon(icon, size: size * 0.4, color: active ? const Color(0xFF1C1C1E) : Colors.white),
      ),
    );
    if (caption == null) return circle;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [circle, const SizedBox(height: 6), Text(caption!, style: _subtitle)],
    );
  }
}

const double _radius = 24;
const Color _plate = Color(0x33FFFFFF);

const TextStyle _title = TextStyle(
  color: Colors.white,
  fontSize: 15,
  fontWeight: FontWeight.w600,
  letterSpacing: -0.2,
  decoration: TextDecoration.none,
);

const TextStyle _subtitle = TextStyle(
  color: Color(0xCCFFFFFF),
  fontSize: 12,
  fontWeight: FontWeight.w500,
  decoration: TextDecoration.none,
);

/// The plate every module sits on.
class _Module extends StatelessWidget {
  const _Module({required this.child, this.padding, this.onTap, this.pill = false});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final module = Container(
      padding: padding,
      decoration: ShapeDecoration(
        color: _plate,
        shape: pill
            ? const StadiumBorder()
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(_radius)),
      ),
      child: child,
    );
    // Taps between controls must not fall through and close Control Center.
    if (onTap == null) return GestureDetector(onTap: () {}, child: module);
    return _Press(label: 'Open Linux desktop', onTap: onTap, child: module);
  }
}

/// A control that shrinks a little and ticks while pressed.
class _Press extends StatefulWidget {
  const _Press({required this.label, required this.child, this.onTap, this.onLongPress, this.selected});

  final String label;
  final bool? selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool _down = false;

  void _set(bool value) {
    if (_down != value) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    return Semantics(
      button: onTap != null,
      toggled: widget.selected,
      label: widget.label,
      child: onTap == null
          ? widget.child
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _set(true),
              onTapUp: (_) => _set(false),
              onTapCancel: () => _set(false),
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              onLongPress: widget.onLongPress,
              child: AnimatedScale(
                scale: _down ? 0.93 : 1,
                duration: const Duration(milliseconds: 120),
                child: widget.child,
              ),
            ),
    );
  }
}
