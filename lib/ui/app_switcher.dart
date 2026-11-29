import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/window_state.dart';
import '../state/desktop_state.dart';
import 'glass.dart';
import 'mac_icons.dart';

/// iPhone-style app switcher for the Mobile experience.
///
/// Open apps are cards in a horizontal row, most recent on the right. Tap a
/// card to jump back into it, swipe it up to quit it, tap empty space to go
/// back. Opened by touching and holding the home indicator.
class AppSwitcherOverlay extends StatelessWidget {
  const AppSwitcherOverlay({super.key, required this.desktop, required this.onDismiss});

  final DesktopState desktop;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: desktop,
      builder: (context, _) {
        final windows = desktop.ordered;
        return Material(
          color: Colors.transparent,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: FrostedWallpaper(
              tint: const Color(0x80000000),
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Narrow enough that the neighbouring apps peek in from
                    // the sides, like the iPhone switcher.
                    final cardWidth = (constraints.maxWidth * 0.58).clamp(180.0, 320.0).toDouble();
                    final cardHeight = (constraints.maxHeight * 0.56).clamp(200.0, 520.0).toDouble();
                    if (windows.isEmpty) {
                      return const Center(
                        child: Text(
                          'No Open Apps',
                          style: TextStyle(color: Colors.white70, fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                      );
                    }
                    return Center(
                      child: SizedBox(
                        height: cardHeight + 70,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          padding: EdgeInsets.symmetric(
                            horizontal: (constraints.maxWidth - cardWidth) / 2,
                          ),
                          itemCount: windows.length,
                          separatorBuilder: (context, index) => const SizedBox(width: 14),
                          itemBuilder: (context, index) {
                            // reverse: true puts index 0 on the right, so the
                            // most recent (highest z) window comes first.
                            final window = windows[windows.length - 1 - index];
                            return _SwitcherCard(
                              key: ValueKey<int>(window.id),
                              window: window,
                              width: cardWidth,
                              height: cardHeight,
                              onOpen: () {
                                HapticFeedback.selectionClick();
                                desktop.focus(window.id);
                                onDismiss();
                              },
                              onQuit: () {
                                HapticFeedback.mediumImpact();
                                desktop.close(window.id);
                              },
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SwitcherCard extends StatelessWidget {
  const _SwitcherCard({
    super.key,
    required this.window,
    required this.width,
    required this.height,
    required this.onOpen,
    required this.onQuit,
  });

  final ManagedWindow window;
  final double width;
  final double height;
  final VoidCallback onOpen;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey<String>('switcher-${window.id}'),
      direction: DismissDirection.up,
      onDismissed: (_) => onQuit(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MacAppIcon(app: window.app, size: 30),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width - 50),
                child: Text(
                  window.app.shortTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: onOpen,
            child: Container(
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.8),
                boxShadow: const [
                  BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 14)),
                ],
              ),
              child: Column(
                children: [
                  // The app's title bar, as it looks when open.
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2C2C2E),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                      border: Border(
                        bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 0.6),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      window.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFE5E5EA), fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Expanded(
                    child: Center(child: MacAppIcon(app: window.app, size: 84)),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Text(
                      'Swipe up to quit',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
