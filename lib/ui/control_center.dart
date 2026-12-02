import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/macos_design.dart';
import '../core/shell_mode.dart';
import '../services/bluetooth_state.dart';
import '../services/desktop_audio.dart';
import '../services/display_brightness.dart';
import '../services/linux_runtime.dart';
import '../services/settings_store.dart';
import '../services/system_stats.dart';
import '../services/vpn_state.dart';
import 'glass.dart';

/// iOS 18-style Control Center.
///
/// The reference is the iPadOS panel: tiles floating directly on the blurred
/// wallpaper (no outer card), translucent dark glass plates, opaque white
/// connectivity circles and capsule sliders. On a phone the same modules span
/// the screen edge to edge, like iPhone Control Center.
///
/// The panel deliberately avoids a live [BackdropFilter]: the native X11
/// desktop is an AndroidView, and blurring a region that contains a platform
/// view can turn into a flat grey rectangle on several GPUs. [FrostedWallpaper]
/// paints the pre-blurred wallpaper copy instead, which is one image draw.
class ControlCenterOverlay extends StatefulWidget {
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

  /// When given, Control Center shows the Desktop / Mobile switch and the
  /// Edit Controls button.
  final SettingsStore? settings;
  final VoidCallback? onOpenDesktop;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onLock;

  @override
  State<ControlCenterOverlay> createState() => _ControlCenterOverlayState();
}

class _ControlCenterOverlayState extends State<ControlCenterOverlay> {
  late double _brightness = DisplayBrightness.value;
  late double _sound = DesktopAudio.volume;

  @override
  void initState() {
    super.initState();
    BluetoothState.instance.addListener(_onBluetoothChanged);
    BluetoothState.instance.init();
    VpnState.instance.addListener(_onVpnChanged);
    VpnState.instance.init(widget.settings);
  }

  @override
  void dispose() {
    BluetoothState.instance.removeListener(_onBluetoothChanged);
    VpnState.instance.removeListener(_onVpnChanged);
    super.dispose();
  }

  void _onBluetoothChanged() {
    if (mounted) setState(() {});
  }

  void _onVpnChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleBluetooth() async {
    HapticFeedback.selectionClick();
    final bluetooth = BluetoothState.instance;
    if (bluetooth.isOn) {
      await bluetooth.openSettings();
      return;
    }
    if (!bluetooth.isAvailable) return;
    if (Platform.isAndroid) {
      final status = await Permission.bluetoothConnect.status;
      if (status.isDenied) {
        await Permission.bluetoothConnect.request();
      }
    }
    final started = await bluetooth.requestEnable();
    await bluetooth.refresh();
    if (!started && bluetooth.state == 'unauthorized') {
      await bluetooth.openSettings();
    }
  }

  void _setBrightness(double value) {
    final next = value.clamp(0.2, 1.0).toDouble();
    setState(() => _brightness = next);
    DisplayBrightness.set(next);
  }

  void _setSound(double value) {
    setState(() => _sound = value);
    DesktopAudio.setVolume(value);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final phone = screenWidth < 600;
    final panelWidth = phone
        ? math.max(280.0, screenWidth - 24)
        : math.min(432.0, screenWidth * 0.46);
    // Every dimension below is taken from the 432 px reference panel and
    // scaled with the panel, so the tablet layout is 1:1 and a phone shrinks
    // the same modules proportionally.
    final s = panelWidth / 432.0;
    // The reference leaves a clear gap between the status bar and the first
    // tile; 8 px put the panel too high.
    final top = widget.topPadding + 22;
    final right = phone ? 12.0 : 14.0;

    return Stack(
      fit: StackFit.expand,
      children: [
        // The status bar strip stays sharp (and tappable); everything below it
        // gets iOS Control Center's frosted backdrop.
        Positioned(
          top: widget.topPadding,
          left: 0,
          right: 0,
          bottom: 0,
          child: FrostedWallpaper(
            tint: const Color(0x1AFFFFFF),
          ),
        ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onClose,
            child: const ColoredBox(color: Colors.transparent),
          ),
        ),
        Positioned(
          top: top,
          right: right,
          width: panelWidth,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Transform.scale(
              scale: 0.96 + 0.04 * value,
              alignment: phone ? Alignment.topCenter : Alignment.topRight,
              child: Opacity(
                opacity: value.clamp(0.0, 1.0).toDouble(),
                child: child,
              ),
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: 28 * s),
              child: _panel(context, s),
            ),
          ),
        ),
      ],
    );
  }

  Widget _panel(BuildContext context, double s) {
    final stats = widget.stats;
    final ready = widget.runtime.isReady;
    final busy = widget.runtime.isBusy;
    final online = stats.connection != 'offline';
    final settings = widget.settings;

    final linuxValue = ready
        ? 'Ubuntu ready'
        : busy
            ? 'Unpacking ${(widget.runtime.progress * 100).round()}%'
            : 'Not set up';

    final battery = settings?.ccBattery ?? true;
    final memory = settings?.ccMemory ?? true;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 204 * s,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 205,
                child: _connectivityGroup(s, online: online, ready: ready, busy: busy),
              ),
              SizedBox(width: 22 * s),
              Expanded(
                flex: 207,
                child: _desktopTile(s, ready: ready, busy: busy, value: linuxValue),
              ),
            ],
          ),
        ),
        SizedBox(height: 26 * s),
        SizedBox(
          height: 76 * s,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 205,
                child: _experiencePill(s, settings),
              ),
              SizedBox(width: 22 * s),
              Expanded(
                flex: 92,
                child: _squareTile(
                  s,
                  icon: Icons.ads_click_rounded,
                  active: settings?.cursorMode ?? false,
                  tooltip: 'Cursor',
                  onTap: settings == null
                      ? null
                      : () => settings.setCursorMode(!settings.cursorMode),
                ),
              ),
              SizedBox(width: 12 * s),
              Expanded(
                flex: 92,
                child: _squareTile(
                  s,
                  icon: Icons.lock_rounded,
                  tooltip: 'Lock',
                  onTap: widget.onLock,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 18 * s),
        SizedBox(
          height: 99 * s,
          child: _sliderTile(
            s,
            title: 'Display',
            value: _brightness,
            leading: Icons.wb_sunny_rounded,
            trailing: Icons.wb_sunny_rounded,
            onChanged: _setBrightness,
          ),
        ),
        SizedBox(height: 20 * s),
        SizedBox(
          height: 94 * s,
          child: _sliderTile(
            s,
            title: 'Sound',
            value: _sound,
            leading: Icons.volume_mute_rounded,
            trailing: Icons.volume_up_rounded,
            onChanged: _setSound,
          ),
        ),
        if (battery || memory) ...[
          SizedBox(height: 20 * s),
          SizedBox(
            height: 85 * s,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (battery)
                  Expanded(
                    child: _batteryTile(
                      s,
                      level: stats.batteryLevel,
                      charging: stats.charging,
                    ),
                  ),
                if (battery && memory) SizedBox(width: 22 * s),
                if (memory)
                  Expanded(
                    child: _memoryTile(
                      s,
                      usedMb: stats.ramUsedMb,
                      totalMb: stats.ramTotalMb,
                    ),
                  ),
              ],
            ),
          ),
        ],
        SizedBox(height: 22 * s),
        SizedBox(
          height: 94 * s,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (widget.onOpenSettings != null)
                _quickCircle(
                  s,
                  icon: Icons.settings_rounded,
                  tooltip: 'Settings',
                  onTap: widget.onOpenSettings!,
                )
              else
                SizedBox(width: 94 * s),
              if (widget.onOpenDesktop != null)
                _quickCircle(
                  s,
                  icon: Icons.desktop_windows_rounded,
                  tooltip: 'Desktop',
                  onTap: widget.onOpenDesktop!,
                )
              else
                SizedBox(width: 94 * s),
              if (widget.onLock != null)
                _quickCircle(
                  s,
                  icon: Icons.lock_rounded,
                  tooltip: 'Lock',
                  onTap: widget.onLock!,
                )
              else
                SizedBox(width: 94 * s),
              _quickCircle(
                s,
                icon: Icons.close_rounded,
                tooltip: 'Close',
                onTap: widget.onClose,
              ),
            ],
          ),
        ),
        if (settings != null) ...[
          SizedBox(height: 24 * s),
          Center(
            child: _Press(
              onTap: () => _showEditSheet(settings),
              child: Container(
                width: 140 * s,
                height: 31 * s,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(16 * s),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                    width: 0.6,
                  ),
                ),
                child: Text(
                  'Edit Controls',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.94),
                    fontSize: 13 * s,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ------------------------------------------------------------ top-left

  Widget _connectivityGroup(
    double s, {
    required bool online,
    required bool ready,
    required bool busy,
  }) {
    return Column(
      children: [
        SizedBox(
          height: 92 * s,
          child: _Tile(
            radius: 26 * s,
            padding: EdgeInsets.symmetric(horizontal: 11 * s, vertical: 12 * s),
            child: Row(
              children: [
                _whiteCircle(
                  s,
                  46 * s,
                  icon: online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                  color: online ? Sequoia.blue : Sequoia.graphite,
                  iconSize: 25 * s,
                ),
                SizedBox(width: 10 * s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('Wi-Fi', style: _title(s), maxLines: 1),
                      Text(
                        online ? 'Connected' : 'Not connected',
                        style: _subtitle(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 22 * s),
        Expanded(
          child: Row(
            children: [
              _bluetoothCircle(s),
              const Spacer(),
              _vpnCircle(s),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bluetoothCircle(double s) {
    final bluetooth = BluetoothState.instance;
    final on = bluetooth.isOn;
    final tooltip = switch (bluetooth.state) {
      'unauthorized' => 'Allow Bluetooth access',
      'unsupported' => 'Bluetooth unavailable',
      'turningOn' => 'Bluetooth turning on…',
      'turningOff' => 'Bluetooth turning off…',
      _ => on ? 'Bluetooth on — tap to manage' : 'Bluetooth off — tap to turn on',
    };
    return _whiteCircle(
      s,
      88 * s,
      icon: Icons.bluetooth_rounded,
      color: on ? Sequoia.blue : const Color(0xFF8A8A8E),
      iconSize: 40 * s,
      tooltip: tooltip,
      onTap: bluetooth.isAvailable ? _toggleBluetooth : null,
    );
  }

  Widget _vpnCircle(double s) {
    final vpn = VpnState.instance;
    final active = vpn.isActive;
    return _whiteCircle(
      s,
      88 * s,
      icon: active ? Icons.shield_rounded : Icons.shield_outlined,
      color: active ? Sequoia.blue : const Color(0xFF8A8A8E),
      iconSize: 38 * s,
      tooltip: active ? 'VPN connected' : 'VPN off — tap to manage',
      onTap: _showVpnSheet,
    );
  }

  /// VPN status and the one tunnel Misty OS can genuinely switch.
  ///
  /// Android does not allow one app to toggle another app's VPN, so this sheet
  /// is honest about it: it shows the real state, opens installed VPN apps, and
  /// drives a named WireGuard tunnel through WireGuard's remote-control API.
  Future<void> _showVpnSheet() async {
    final vpn = VpnState.instance;
    await vpn.refresh();
    if (!mounted) return;
    final controller = TextEditingController(text: vpn.wireGuardTunnel);
    var saving = false;
    String? error;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          void fail(Object value) {
            if (!sheetContext.mounted) return;
            setSheet(() => error = value is StateError ? value.message : '$value');
          }

          Future<void> toggle(bool up) async {
            if (vpn.wireGuardTunnel.trim().isEmpty) {
              if (!sheetContext.mounted) return;
              setSheet(() => error = 'Type the tunnel name from WireGuard first.');
              return;
            }
            if (!sheetContext.mounted) return;
            setSheet(() {
              saving = true;
              error = null;
            });
            try {
              final sent = await vpn.setWireGuard(up: up);
              if (!sent) {
                fail(StateError('WireGuard did not accept the command.'));
              } else if (up && !vpn.isActive) {
                fail(StateError(
                  'WireGuard did not connect. Turn on “Allow remote control apps” in WireGuard, then try again.',
                ));
              }
            } catch (failure) {
              fail(failure);
            } finally {
              if (sheetContext.mounted) setSheet(() => saving = false);
            }
          }

          return AnimatedBuilder(
            animation: vpn,
            builder: (context, _) {
              final apps = vpn.apps;
              final active = vpn.isActive;
              final hasWireGuard = vpn.wireGuardInstalled;
              return Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                decoration: BoxDecoration(
                  color: const Color(0xF21C1C1E),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 0.8,
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.78,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: (active ? Sequoia.blue : Colors.white)
                                      .withValues(alpha: active ? 0.22 : 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  active ? Icons.shield_rounded : Icons.shield_outlined,
                                  color: active ? Sequoia.blue : Colors.white70,
                                  size: 21,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'VPN',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    Text(
                                      active ? 'Connected' : 'Not connected',
                                      style: TextStyle(
                                        color: active
                                            ? Sequoia.green
                                            : Colors.white.withValues(alpha: 0.6),
                                        fontSize: 12.5,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Refresh',
                                onPressed: vpn.refresh,
                                icon: Icon(
                                  Icons.refresh_rounded,
                                  color: Colors.white.withValues(alpha: 0.7),
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          if (hasWireGuard) ...[
                            Text(
                              'WIREGUARD TUNNEL',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.45),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                                decoration: TextDecoration.none,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: controller,
                                    onSubmitted: (value) async {
                                      await vpn.setTunnel(value);
                                      if (sheetContext.mounted) {
                                        setSheet(() => error = null);
                                      }
                                    },
                                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: 'Tunnel name from WireGuard',
                                      hintStyle: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.35),
                                        fontSize: 13,
                                      ),
                                      filled: true,
                                      fillColor: Colors.white.withValues(alpha: 0.07),
                                      contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 11,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: 'Save tunnel name',
                                  onPressed: () async {
                                    await vpn.setTunnel(controller.text);
                                    if (sheetContext.mounted) {
                                      setSheet(() => error = null);
                                    }
                                  },
                                  icon: const Icon(Icons.check_rounded, color: Colors.white70, size: 20),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SwitchListTile.adaptive(
                              value: active,
                              onChanged: saving ? null : toggle,
                              title: const Text(
                                'WireGuard',
                                style: TextStyle(color: Colors.white, fontSize: 14.5),
                              ),
                              subtitle: Text(
                                saving
                                    ? 'Talking to WireGuard…'
                                    : vpn.wireGuardTunnel.trim().isEmpty
                                        ? 'Save a tunnel name to switch it from here'
                                        : 'One tap on or off for “${vpn.wireGuardTunnel}”',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  fontSize: 12,
                                ),
                              ),
                              contentPadding: EdgeInsets.zero,
                              activeTrackColor: Sequoia.blue,
                            ),
                            if (!vpn.wireGuardPermission)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: TextButton.icon(
                                  onPressed: () async {
                                    await vpn.requestWireGuardPermission();
                                    await vpn.refresh();
                                  },
                                  icon: const Icon(Icons.lock_open_rounded, size: 16),
                                  label: const Text('Allow Misty OS to control WireGuard'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Sequoia.blue,
                                    alignment: Alignment.centerLeft,
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                            Text(
                              'WireGuard must also have “Allow remote control apps” turned on in its settings.',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.42),
                                fontSize: 11,
                                height: 1.35,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ] else ...[
                            Container(
                              padding: const EdgeInsets.all(13),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Install WireGuard to switch a tunnel from here',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'It is free, open source and works with Proton VPN, Mullvad and your own server.',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.55),
                                      fontSize: 11.5,
                                      height: 1.35,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  FilledButton(
                                    onPressed: () => vpn.openApp('com.wireguard.android'),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: const Color(0xFF15181E),
                                      minimumSize: const Size.fromHeight(38),
                                    ),
                                    child: const Text(
                                      'Get WireGuard',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (error != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              error!,
                              style: const TextStyle(
                                color: Color(0xFFFF9F9A),
                                fontSize: 12,
                                height: 1.35,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Text(
                            'VPN APPS ON THIS PHONE',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.45),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (apps.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                'No VPN app found. Proton VPN Free is the best free option: unlimited data, no ads, and it keeps no activity logs.',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: 12,
                                  height: 1.4,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          for (final app in apps)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              leading: Icon(
                                Icons.shield_outlined,
                                color: Colors.white.withValues(alpha: 0.75),
                                size: 20,
                              ),
                              title: Text(
                                app.label,
                                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                              ),
                              subtitle: app.vpnService
                                  ? Text(
                                      'Can provide a VPN',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.4),
                                        fontSize: 11,
                                      ),
                                    )
                                  : null,
                              trailing: Icon(
                                Icons.open_in_new_rounded,
                                color: Colors.white.withValues(alpha: 0.4),
                                size: 15,
                              ),
                              onTap: () => vpn.openApp(app.package),
                            ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: TextButton(
                                  onPressed: () => vpn.openApp('ch.protonvpn.android'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Sequoia.blue,
                                    padding: EdgeInsets.zero,
                                    alignment: Alignment.centerLeft,
                                  ),
                                  child: const Text(
                                    'Get Proton VPN Free',
                                    style: TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: vpn.openSettings,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white70,
                                  padding: EdgeInsets.zero,
                                  alignment: Alignment.centerRight,
                                ),
                                child: const Text(
                                  'Android VPN settings',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            'Android only lets the VPN’s own app start or stop its tunnel, so Misty OS opens other VPN apps instead of pretending to switch them.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.35),
                              fontSize: 10.5,
                              height: 1.35,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
    controller.dispose();
  }

  // ----------------------------------------------------------- top-right

  Widget _desktopTile(
    double s, {
    required bool ready,
    required bool busy,
    required String value,
  }) {
    final settings = widget.settings;
    final coverAsset = settings?.wallpaperAsset;
    return _Tile(
      radius: 26 * s,
      padding: EdgeInsets.all(14 * s),
      onTap: ready ? widget.onOpenDesktop : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(13 * s),
            child: SizedBox(
              width: 84 * s,
              height: 84 * s,
              child: coverAsset == null
                  ? const ColoredBox(color: Color(0xFF3B82F6))
                  : Image.asset(
                      coverAsset,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    ),
            ),
          ),
          SizedBox(height: 8 * s),
          Text(
            'Linux Desktop',
            style: _title(s),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            value,
            style: _subtitle(s),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (widget.onOpenSettings != null)
                _transportButton(
                  s,
                  icon: Icons.settings_rounded,
                  tooltip: 'Settings',
                  onTap: widget.onOpenSettings!,
                )
              else
                SizedBox(width: 34 * s),
              _transportButton(
                s,
                icon: ready ? Icons.play_arrow_rounded : Icons.hourglass_top_rounded,
                tooltip: ready ? 'Open Desktop' : (busy ? 'Starting Linux' : 'Set up Linux'),
                onTap: ready ? widget.onOpenDesktop : null,
              ),
              if (widget.onLock != null)
                _transportButton(
                  s,
                  icon: Icons.lock_rounded,
                  tooltip: 'Lock',
                  onTap: widget.onLock!,
                )
              else
                SizedBox(width: 34 * s),
            ],
          ),
        ],
      ),
    );
  }

  Widget _transportButton(
    double s, {
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: _Press(
        onTap: onTap ?? () {},
        child: SizedBox(
          width: 34 * s,
          height: 30 * s,
          child: Icon(
            icon,
            size: 24 * s,
            color: Colors.white.withValues(alpha: onTap == null ? 0.45 : 0.95),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- rows

  Widget _experiencePill(double s, SettingsStore? settings) {
    final experience = settings?.experience ?? Experience.desktop;
    final dark = experience == Experience.desktop;
    return _Tile(
      radius: 26 * s,
      padding: EdgeInsets.symmetric(horizontal: 9 * s),
      onTap: settings == null
          ? null
          : () => settings.applyExperience(
                dark ? Experience.mobile : Experience.desktop,
              ),
      child: Row(
        children: [
          Container(
            width: 52 * s,
            height: 52 * s,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              dark ? Icons.mouse_rounded : Icons.phone_iphone_rounded,
              size: 25 * s,
              color: Colors.white,
            ),
          ),
          SizedBox(width: 13 * s),
          Expanded(
            child: Text(
              experience.title,
              style: _title(s),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _squareTile(
    double s, {
    required IconData icon,
    required String tooltip,
    bool active = false,
    VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: _Tile(
        radius: 26 * s,
        onTap: onTap,
        child: Center(
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(
              end: active ? Sequoia.blue : Colors.white.withValues(alpha: 0.82),
            ),
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            builder: (context, value, _) => Icon(
              icon,
              size: 30 * s,
              color: value,
            ),
          ),
        ),
      ),
    );
  }

  Widget _sliderTile(
    double s, {
    required String title,
    required double value,
    required IconData leading,
    required IconData trailing,
    required ValueChanged<double> onChanged,
  }) {
    return _Tile(
      radius: 26 * s,
      padding: EdgeInsets.fromLTRB(16 * s, 12 * s, 16 * s, 12 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: _title(s), maxLines: 1),
          const Spacer(),
          _CCSlider(
            s: s,
            value: value,
            leading: leading,
            trailing: trailing,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _batteryTile(double s, {required int level, required bool charging}) {
    final percent = level.clamp(0, 100);
    return _Tile(
      radius: 27 * s,
      padding: EdgeInsets.symmetric(horizontal: 13 * s),
      child: Row(
        children: [
          _whiteCircle(
            s,
            44 * s,
            icon: charging
                ? Icons.battery_charging_full_rounded
                : Icons.battery_full_rounded,
            color: percent <= 20 ? Sequoia.red : const Color(0xFF1C1C1E),
            iconSize: 24 * s,
          ),
          SizedBox(width: 11 * s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('Battery', style: _title(s), maxLines: 1),
                Text(
                  charging ? '$percent% · Charging' : '$percent%',
                  style: _subtitle(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _memoryTile(double s, {required int usedMb, required int totalMb}) {
    return _Tile(
      radius: 27 * s,
      padding: EdgeInsets.symmetric(horizontal: 14 * s),
      child: Row(
        children: [
          Icon(
            Icons.memory_rounded,
            size: 32 * s,
            color: Colors.white.withValues(alpha: 0.95),
          ),
          SizedBox(width: 12 * s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('Memory', style: _title(s), maxLines: 1),
                Text(
                  totalMb > 0
                      ? '${_megabytes(usedMb)} of ${_megabytes(totalMb)}'
                      : _megabytes(usedMb),
                  style: _subtitle(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickCircle(
    double s, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: SizedBox(
        width: 94 * s,
        height: 94 * s,
        child: _Tile(
          radius: 47 * s,
          onTap: onTap,
          child: Center(
            child: Icon(icon, size: 31 * s, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _whiteCircle(
    double s,
    double size, {
    required IconData icon,
    required Color color,
    required double iconSize,
    String? tooltip,
    VoidCallback? onTap,
  }) {
    Widget circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.94),
        shape: BoxShape.circle,
      ),
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        builder: (context, value, _) => AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.86, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: Icon(
            icon,
            key: ValueKey<IconData>(icon),
            size: iconSize,
            color: value,
          ),
        ),
      ),
    );
    if (onTap != null) circle = _Press(onTap: onTap, child: circle);
    if (tooltip == null) return circle;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: circle,
    );
  }

  Future<void> _showEditSheet(SettingsStore settings) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          Widget row(
            String title,
            String subtitle,
            bool value,
            ValueChanged<bool> onChanged,
          ) {
            return SwitchListTile.adaptive(
              value: value,
              onChanged: (next) {
                setSheet(() {});
                onChanged(next);
              },
              title: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              subtitle: Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12.5,
                ),
              ),
              contentPadding: EdgeInsets.zero,
              activeTrackColor: Sequoia.blue,
            );
          }

          return Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            decoration: BoxDecoration(
              color: const Color(0xF21C1C1E),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 0.8,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Edit Controls',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 10),
                row(
                  'Battery',
                  'Phone battery and charging state',
                  settings.ccBattery,
                  settings.setCcBattery,
                ),
                row(
                  'Memory',
                  'RAM used by the Linux guest',
                  settings.ccMemory,
                  settings.setCcMemory,
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 42,
                  child: TextButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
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

// --------------------------------------------------------------------- text

TextStyle _title(double s) => TextStyle(
      color: Colors.white,
      fontSize: 17 * s,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.25 * s,
      height: 1.12,
      decoration: TextDecoration.none,
    );

TextStyle _subtitle(double s) => TextStyle(
      color: Colors.white.withValues(alpha: 0.74),
      fontSize: 15 * s,
      fontWeight: FontWeight.w400,
      letterSpacing: -0.15 * s,
      height: 1.16,
      decoration: TextDecoration.none,
    );

// -------------------------------------------------------------------- glass

/// A translucent Control Center plate: dark glass over the frosted wallpaper,
/// with a hairline highlight along the edge and no drop shadow.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.radius,
    required this.child,
    this.padding,
    this.onTap,
  });

  final double radius;
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x3D000000), Color(0x26000000)],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.20),
          width: 0.7,
        ),
      ),
      child: child,
    );
    if (onTap == null) return surface;
    return _Press(onTap: onTap!, child: surface);
  }
}

/// The reference slider: a short white track and a taller white capsule knob.
class _CCSlider extends StatelessWidget {
  const _CCSlider({
    required this.s,
    required this.value,
    required this.leading,
    required this.trailing,
    required this.onChanged,
  });

  final double s;
  final double value;
  final IconData leading;
  final IconData trailing;
  final ValueChanged<double> onChanged;

  // Measured from the iOS reference panel: a thin track with a tall pill
  // knob, and small sun/speaker glyphs sitting just outside each end.
  static const double _trackHeight = 15;
  static const double _knobWidth = 52;
  static const double _knobHeight = 38;

  @override
  Widget build(BuildContext context) {
    final track = _trackHeight * s;
    final knobW = _knobWidth * s;
    final knobH = _knobHeight * s;
    final height = knobH;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Icon(
            leading,
            size: 19 * s,
            color: Colors.white.withValues(alpha: 0.9),
          ),
          SizedBox(width: 8 * s),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final travel = math.max(1.0, constraints.maxWidth - knobW);
                final x = (value.clamp(0.0, 1.0) * travel).toDouble();

                void seek(Offset local) {
                  final dx = (local.dx - knobW / 2).clamp(0.0, travel);
                  onChanged((dx / travel).clamp(0.0, 1.0));
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) => seek(details.localPosition),
                  onHorizontalDragUpdate: (details) =>
                      seek(details.localPosition),
                  child: SizedBox(
                    height: height,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: (height - track) / 2,
                          child: Container(
                            height: track,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.30),
                              borderRadius: BorderRadius.circular(track / 2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          top: (height - track) / 2,
                          width: math.min(constraints.maxWidth, x + knobW / 2),
                          child: Container(
                            height: track,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(track / 2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: x,
                          top: 0,
                          child: Container(
                            width: knobW,
                            height: knobH,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(knobH / 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(width: 8 * s),
          Icon(
            trailing,
            size: 19 * s,
            color: Colors.white.withValues(alpha: 0.9),
          ),
        ],
      ),
    );
  }
}

/// Shrinks a little while pressed, like Control Center controls.
class _Press extends StatefulWidget {
  const _Press({required this.onTap, required this.child});

  final VoidCallback onTap;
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
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: const Duration(milliseconds: 110),
        child: widget.child,
      ),
    );
  }
}
