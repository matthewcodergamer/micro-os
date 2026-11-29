import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/linux_apps.dart';
import '../core/macos_design.dart';
import '../models/window_state.dart';
import '../services/linux_runtime.dart';
import '../services/system_stats.dart';
import 'dock.dart';
import 'mac_icons.dart';

/// A folder shortcut on the desktop.
class DesktopShortcut {
  const DesktopShortcut(this.label, this.path, this.glyph);

  final String label;
  final String path;
  final IconData glyph;
}

const List<DesktopShortcut> kDesktopShortcuts = <DesktopShortcut>[
  DesktopShortcut('Home', '/root', Icons.home_rounded),
  DesktopShortcut('Projects', '/root/Projects', Icons.code_rounded),
  DesktopShortcut('Downloads', '/root/Downloads', Icons.download_rounded),
  DesktopShortcut('Phone', '/mnt/android', Icons.phone_iphone_rounded),
];

/// Everything that lives on the desktop behind the windows.
///
/// * Desktop layout: macOS-style widgets on the left and folder icons on the
///   right (click to select, double-click to open; tap opens with touch).
/// * Mobile layout: a home screen with a large clock, every app as a big
///   touch target, and the Linux programs one tap away.
class HomeLayer extends StatelessWidget {
  const HomeLayer({
    super.key,
    required this.mobile,
    required this.cursorMode,
    required this.topInset,
    required this.bottomInset,
    required this.stats,
    required this.runtime,
    required this.onOpenApp,
    required this.onOpenLinux,
    required this.onOpenFolder,
    required this.onLaunchpad,
  });

  final bool mobile;
  final bool cursorMode;
  final double topInset;
  final double bottomInset;
  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<AppId> onOpenApp;
  final ValueChanged<LinuxApp> onOpenLinux;
  final ValueChanged<String> onOpenFolder;
  final VoidCallback onLaunchpad;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: topInset, bottom: bottomInset),
      child: mobile
          ? _MobileHome(
              stats: stats,
              onOpenApp: onOpenApp,
              onOpenLinux: onOpenLinux,
              onLaunchpad: onLaunchpad,
            )
          : _DesktopHome(
              cursorMode: cursorMode,
              stats: stats,
              runtime: runtime,
              onOpenFolder: onOpenFolder,
            ),
    );
  }
}

// ---------------------------------------------------------------- desktop

class _DesktopHome extends StatefulWidget {
  const _DesktopHome({
    required this.cursorMode,
    required this.stats,
    required this.runtime,
    required this.onOpenFolder,
  });

  final bool cursorMode;
  final SystemStats stats;
  final LinuxRuntime runtime;
  final ValueChanged<String> onOpenFolder;

  @override
  State<_DesktopHome> createState() => _DesktopHomeState();
}

class _DesktopHomeState extends State<_DesktopHome> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final showWidgets = constraints.maxWidth >= 560 && constraints.maxHeight >= 300;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => setState(() => _selected = null),
          child: Stack(
            children: [
              if (showWidgets)
                Positioned(
                  left: 18,
                  top: 18,
                  width: 196,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _ClockWidget(),
                      const SizedBox(height: 12),
                      _SystemWidget(stats: widget.stats, runtime: widget.runtime),
                    ],
                  ),
                ),
              Positioned(
                right: 10,
                top: 12,
                bottom: 8,
                width: 96,
                child: LayoutBuilder(
                  builder: (context, column) {
                    // Shrink the icons on short (landscape phone) screens so
                    // the column never runs off the bottom.
                    final perIcon = column.maxHeight / kDesktopShortcuts.length;
                    final iconSize = (perIcon - 34).clamp(30.0, 54.0).toDouble();
                    return Column(
                      children: [
                        for (final shortcut in kDesktopShortcuts)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _DesktopIcon(
                              shortcut: shortcut,
                              iconSize: iconSize,
                              selected: _selected == shortcut.path,
                              onSelect: () => setState(() => _selected = shortcut.path),
                              onOpen: () {
                                setState(() => _selected = shortcut.path);
                                widget.onOpenFolder(shortcut.path);
                              },
                              openOnTap: !widget.cursorMode,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopIcon extends StatelessWidget {
  const _DesktopIcon({
    required this.shortcut,
    required this.iconSize,
    required this.selected,
    required this.onSelect,
    required this.onOpen,
    required this.openOnTap,
  });

  final DesktopShortcut shortcut;
  final double iconSize;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onOpen;
  final bool openOnTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: openOnTap ? onOpen : onSelect,
      onDoubleTap: openOnTap ? null : onOpen,
      child: SizedBox(
        width: 92,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: selected ? Colors.black.withValues(alpha: 0.28) : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: MacFolderIcon(size: iconSize, glyph: shortcut.glyph),
            ),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: selected ? Sequoia.blue : Colors.transparent,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                shortcut.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(color: Color(0xAA000000), blurRadius: 4, offset: Offset(0, 1))],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// macOS-style blue folder with a white glyph embossed on the front.
class MacFolderIcon extends StatelessWidget {
  const MacFolderIcon({super.key, required this.size, this.glyph});

  final double size;
  final IconData? glyph;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size * 0.82,
      child: CustomPaint(
        painter: const _FolderPainter(),
        child: glyph == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: size * 0.24),
                child: Center(
                  child: Icon(
                    glyph,
                    size: size * 0.32,
                    color: const Color(0xFF1E6FD9).withValues(alpha: 0.85),
                  ),
                ),
              ),
      ),
    );
  }
}

class _FolderPainter extends CustomPainter {
  const _FolderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final r = w * 0.07;
    final back = Path()
      ..addRRect(RRect.fromRectAndCorners(
        Rect.fromLTWH(0, h * 0.04, w * 0.46, h * 0.2),
        topLeft: Radius.circular(r),
        topRight: Radius.circular(r),
      ))
      ..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, h * 0.12, w, h * 0.86), Radius.circular(r)));
    canvas.drawPath(
      back,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF5BB0F6), Color(0xFF3A8EE6)],
        ).createShader(Offset.zero & size),
    );
    final frontRect = Rect.fromLTWH(0, h * 0.24, w, h * 0.76);
    final front = RRect.fromRectAndRadius(frontRect, Radius.circular(r));
    canvas.drawShadow(Path()..addRRect(front), Colors.black, 2, false);
    canvas.drawRRect(
      front,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8FD0FF), Color(0xFF5CB3FA)],
        ).createShader(frontRect),
    );
    canvas.drawLine(
      Offset(r, h * 0.245),
      Offset(w - r, h * 0.245),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({required this.child, this.padding = const EdgeInsets.all(14)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF2A2A30).withValues(alpha: 0.72),
            const Color(0xFF16161A).withValues(alpha: 0.62),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 18, offset: const Offset(0, 8)),
        ],
      ),
      child: child,
    );
  }
}

/// Live clock widget (re-renders only itself, every 20 seconds).
class _ClockWidget extends StatefulWidget {
  const _ClockWidget({this.large = false});

  final bool large;

  @override
  State<_ClockWidget> createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<_ClockWidget> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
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
    if (widget.large) {
      return Column(
        children: [
          Text(
            lockDate(_now),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 17,
              fontWeight: FontWeight.w600,
              shadows: const [Shadow(color: Color(0x66000000), blurRadius: 10)],
            ),
          ),
          Text(
            lockTime(_now),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 76,
              fontWeight: FontWeight.w300,
              height: 1.05,
              letterSpacing: -2,
              shadows: [Shadow(color: Color(0x55000000), blurRadius: 18)],
            ),
          ),
        ],
      );
    }
    return _GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lockDate(_now).toUpperCase(),
            style: const TextStyle(
              color: Color(0xFFFF6961),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            lockTime(_now),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 40,
              fontWeight: FontWeight.w300,
              height: 1.1,
              letterSpacing: -1,
            ),
          ),
        ],
      ),
    );
  }
}

class _SystemWidget extends StatelessWidget {
  const _SystemWidget({required this.stats, required this.runtime});

  final SystemStats stats;
  final LinuxRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: stats,
      builder: (context, _) {
        final ram = stats.ramTotalMb == 0 ? 0.0 : stats.ramUsedMb / stats.ramTotalMb;
        return _GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Meter(
                icon: stats.charging ? Icons.battery_charging_full_rounded : Icons.battery_5_bar_rounded,
                label: 'Battery',
                value: stats.batteryLevel <= 0 ? '—' : '${stats.batteryLevel}%',
                fraction: stats.batteryLevel / 100,
                color: Sequoia.green,
              ),
              const SizedBox(height: 10),
              _Meter(
                icon: Icons.memory_rounded,
                label: 'Memory',
                value: stats.ramTotalMb == 0
                    ? '—'
                    : '${(stats.ramUsedMb / 1024).toStringAsFixed(1)} / ${(stats.ramTotalMb / 1024).toStringAsFixed(1)} GB',
                fraction: ram,
                color: ram > 0.85 ? Sequoia.orange : Sequoia.blue,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: runtime.isReady ? Sequoia.green : Sequoia.orange,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      runtime.isReady ? 'Ubuntu 24.04 ready' : 'Linux not installed',
                      style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.icon,
    required this.label,
    required this.value,
    required this.fraction,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(value, style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: fraction.clamp(0.0, 1.0).toDouble(),
            minHeight: 5,
            color: color,
            backgroundColor: Colors.white.withValues(alpha: 0.12),
          ),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- mobile

class _MobileHome extends StatelessWidget {
  const _MobileHome({
    required this.stats,
    required this.onOpenApp,
    required this.onOpenLinux,
    required this.onLaunchpad,
  });

  final SystemStats stats;
  final ValueChanged<AppId> onOpenApp;
  final ValueChanged<LinuxApp> onOpenLinux;
  final VoidCallback onLaunchpad;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final landscape = constraints.maxWidth > constraints.maxHeight;
        // Landscape phones are short: every Misty app fits on one row of
        // compact cells, and the Linux shelf follows right below it instead
        // of hiding behind the Dock.
        final columns = landscape
            ? math.max(5, math.min(10, width ~/ 112))
            : width >= 700
                ? 6
                : (width >= 520 ? 5 : 4);
        final iconSize =
            math.min(landscape ? 54.0 : 64.0, (width - 32) / columns * 0.62);
        final linuxApps = kLinuxApps.take(columns * 2 - 1).toList();
        Widget grid(List<Widget> children) => GridView.count(
              crossAxisCount: columns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: landscape ? 4 : 10,
              childAspectRatio: landscape ? 1.08 : 0.86,
              children: children,
            );
        return ListView(
          padding: EdgeInsets.fromLTRB(16, landscape ? 10 : 18, 16, 16),
          children: [
            if (!landscape) ...[
              const _ClockWidget(large: true),
              const SizedBox(height: 26),
            ],
            grid([
              for (final app in AppId.values)
                _HomeIcon(
                  label: app.shortTitle,
                  icon: MacAppIcon(app: app, size: iconSize),
                  onTap: () => onOpenApp(app),
                ),
            ]),
            const SizedBox(height: 14),
            const _SectionTitle('Linux apps'),
            const SizedBox(height: 8),
            _GlassCard(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: grid([
                for (final app in linuxApps)
                  _HomeIcon(
                    label: app.shortTitle,
                    icon: LinuxAppIcon(app: app, size: iconSize * 0.86),
                    onTap: () => onOpenLinux(app),
                  ),
                _HomeIcon(
                  label: 'All Apps',
                  icon: LaunchpadIcon(size: iconSize * 0.86),
                  onTap: onLaunchpad,
                ),
              ]),
            ),
          ],
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          shadows: [Shadow(color: Color(0x66000000), blurRadius: 8)],
        ),
      ),
    );
  }
}

class _HomeIcon extends StatelessWidget {
  const _HomeIcon({required this.label, required this.icon, required this.onTap});

  final String label;
  final Widget icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            icon,
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 1))],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
