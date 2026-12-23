import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../models/window_state.dart';
import '../state/desktop_state.dart';
import 'glass.dart';
import 'mac_icons.dart';
import 'window_snapshots.dart';

/// iPhone-style app switcher for the Mobile experience.
///
/// Open apps are overlapping cards that show the apps as they were left, the
/// most recent on the right. Tap a card to jump back into it, swipe it up to
/// quit it, tap empty space to go back. Opened by touching and holding the
/// home indicator.
class AppSwitcherOverlay extends StatefulWidget {
  const AppSwitcherOverlay({super.key, required this.desktop, required this.onDismiss});

  final DesktopState desktop;
  final VoidCallback onDismiss;

  @override
  State<AppSwitcherOverlay> createState() => _AppSwitcherOverlayState();
}

class _AppSwitcherOverlayState extends State<AppSwitcherOverlay> with SingleTickerProviderStateMixin {
  /// Which card is in the middle: 0 is the most recent app.
  late final AnimationController _at = AnimationController.unbounded(vsync: this);

  /// The order when the switcher opened; focusing apps must not shuffle it.
  late final List<int> _order;

  @override
  void initState() {
    super.initState();
    for (final window in widget.desktop.windows) {
      if (!window.minimized) WindowSnapshots.capture(window.id);
    }
    _order = [for (final window in widget.desktop.ordered.reversed) window.id];
    // The last app rests at the right and the one before it is in the
    // middle, one tap away.
    if (_order.length > 1) _glide(1, 0);
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _settle(double velocity) =>
      _glide((_at.value + velocity * 0.32).round().clamp(0, math.max(0, _order.length - 1)).toDouble(), velocity);

  void _glide(double target, double velocity) {
    _at.animateWith(
      SpringSimulation(const SpringDescription(mass: 1, stiffness: 190, damping: 25), _at.value, target, velocity),
    );
  }

  void _quit(ManagedWindow window) {
    HapticFeedback.mediumImpact();
    _order.remove(window.id);
    widget.desktop.close(window.id);
    _settle(0);
  }

  /// Where a card stands, in card widths from the middle: newer cards slide
  /// off to the right, older ones tuck in behind on the left.
  static double _place(double distance) {
    if (distance <= 0) return -distance * 0.8;
    return -0.26 * (1 - math.exp(-distance * 0.75));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.desktop,
      builder: (context, _) {
        final byId = {for (final window in widget.desktop.windows) window.id: window};
        final windows = [for (final id in _order) ?byId[id]];
        return Material(
          color: Colors.transparent,
          child: FrostedWallpaper(
            tint: const Color(0x8C000000),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (windows.isEmpty) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    child: const Center(
                      child: Text(
                        'No Recent Apps',
                        style: TextStyle(color: Colors.white70, fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                    ),
                  );
                }
                final screen = constraints.biggest;
                // Shaped like the windows they show.
                final front = windows.first.rect;
                final shape = front.isEmpty ? screen.width / screen.height : front.width / front.height;
                final height = math.min(screen.width * 0.7 / shape, math.min(screen.height * 0.72, screen.height - 140));
                final width = height * shape;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onDismiss,
                  onHorizontalDragStart: (_) => _at.stop(),
                  onHorizontalDragUpdate: (details) {
                    final past = _at.value < 0 || _at.value > windows.length - 1;
                    _at.value += details.delta.dx / (width * (past ? 2.4 : 0.8));
                  },
                  onHorizontalDragEnd: (details) => _settle((details.primaryVelocity ?? 0) / (width * 0.8)),
                  child: AnimatedBuilder(
                    animation: _at,
                    builder: (context, _) => Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Oldest first: newer cards lie on top.
                        for (var i = windows.length - 1; i >= 0; i--)
                          if (i - _at.value < 4.5 && i - _at.value > -1.6)
                            Positioned(
                              key: ValueKey<int>(windows[i].id),
                              left: (screen.width - width) / 2 + _place(i - _at.value) * width,
                              top: (screen.height - height) / 2 - 22,
                              width: width,
                              height: height + 44,
                              child: _SwitcherCard(
                                window: windows[i],
                                // A name hidden behind the next card fades.
                                label: (1 - (i - _at.value) * 1.6).clamp(0.0, 1.0).toDouble(),
                                shade: ((i - _at.value) * 0.14).clamp(0.0, 0.4).toDouble(),
                                onOpen: () {
                                  HapticFeedback.selectionClick();
                                  widget.desktop.focus(windows[i].id);
                                  widget.onDismiss();
                                },
                                onQuit: () => _quit(windows[i]),
                              ),
                            ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _SwitcherCard extends StatelessWidget {
  const _SwitcherCard({
    required this.window,
    required this.label,
    required this.shade,
    required this.onOpen,
    required this.onQuit,
  });

  final ManagedWindow window;
  final double label;
  final double shade;
  final VoidCallback onOpen;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(34);
    // Android and the browser draw these themselves; there is no picture.
    final drawn = window.app != AppId.desktop && window.app != AppId.browser;
    final image = drawn ? WindowSnapshots.of(window.id) : null;
    return Semantics(
      button: true,
      label: window.app.shortTitle,
      onDismiss: onQuit,
      child: Dismissible(
        key: ValueKey<String>('switcher-${window.id}'),
        direction: DismissDirection.up,
        resizeDuration: null,
        dismissThresholds: const <DismissDirection, double>{DismissDirection.up: 0.22},
        onDismissed: (_) => onQuit(),
        child: GestureDetector(
          onTap: onOpen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 44,
                child: Opacity(
                  opacity: label,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 22, bottom: 10),
                    child: Row(
                      children: [
                        MacAppIcon(app: window.app, size: 28),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            window.app.shortTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFF111113),
                    borderRadius: radius,
                    boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 28, offset: Offset(0, 10))],
                  ),
                  foregroundDecoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: shade),
                    borderRadius: radius,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: image == null
                      ? Center(child: MacAppIcon(app: window.app, size: 84))
                      : RawImage(
                          image: image,
                          fit: BoxFit.fitWidth,
                          alignment: Alignment.topCenter,
                          filterQuality: FilterQuality.medium,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
