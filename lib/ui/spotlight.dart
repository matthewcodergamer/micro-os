import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../core/linux_apps.dart';
import '../core/macos_design.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import 'app_actions.dart';
import 'drag_payload.dart';
import 'glass.dart';
import 'mac_icons.dart';
import 'mac_menu.dart';

/// One searchable Launchpad/Spotlight result, native or a real Linux app.
class _LauncherEntry {
  const _LauncherEntry.native(AppId app)
    : native = app,
      linux = null;

  const _LauncherEntry.linux(LinuxApp app)
    : native = null,
      linux = app;

  final AppId? native;
  final LinuxApp? linux;

  String get title => native?.title ?? linux!.title;
  String get subtitle => native?.subtitle ?? linux!.subtitle;

  bool get available => native == null || isAppAvailable(native!);

  String get label =>
      native != null && !isAppAvailable(native!) ? '$title · soon' : title;

  /// Shorter names for the Launchpad grid ("Settings", "Writer").
  String get gridLabel => native?.shortTitle ?? linux!.shortTitle;

  MistyDrag get drag => native != null ? AppDrag(native!) : LinuxAppDrag(linux!);

  Widget icon(double size) {
    final linuxApp = linux;
    if (linuxApp != null) {
      return LinuxAppIcon(app: linuxApp, size: size);
    }
    return MacAppIcon(app: native!, size: size);
  }
}


/// Spotlight: tap the magnifier in the menu bar, type, hit Return to launch.
class SpotlightOverlay extends StatefulWidget {
  const SpotlightOverlay({
    super.key,
    required this.topPadding,
    required this.onClose,
    required this.onOpen,
    required this.onOpenLinux,
  });

  final double topPadding;
  final VoidCallback onClose;
  final ValueChanged<AppId> onOpen;
  final ValueChanged<LinuxApp> onOpenLinux;

  @override
  State<SpotlightOverlay> createState() => _SpotlightOverlayState();
}

class _SpotlightOverlayState extends State<SpotlightOverlay> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<_LauncherEntry> get _results {
    final q = _query.trim().toLowerCase();
    final all = <_LauncherEntry>[
      for (final app in AppId.values) _LauncherEntry.native(app),
      // Chrome is already here as the Browser; list it once.
      for (final app in kLinuxApps)
        if (app.id != 'chrome') _LauncherEntry.linux(app),
    ];
    if (q.isEmpty) return all;
    return all
        .where(
          (entry) =>
              entry.title.toLowerCase().contains(q) ||
              entry.subtitle.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  void _open(_LauncherEntry entry) {
    final linuxApp = entry.linux;
    if (linuxApp != null) {
      widget.onOpenLinux(linuxApp);
    } else {
      widget.onOpen(entry.native!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onClose,
            child: const ColoredBox(color: Color(0x55000000)),
          ),
        ),
        Positioned(
          top: widget.topPadding + 14,
          left: 14,
          right: 14,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Sequoia.spotlightMaxWidth,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _glass(
                    radius: Sequoia.sheetRadius,
                    child: SizedBox(
                      height: 52,
                      child: Row(
                        children: [
                          const SizedBox(width: 16),
                          const Icon(
                            CupertinoIcons.search,
                            color: Colors.white70,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              autofocus: true,
                              textInputAction: TextInputAction.go,
                              cursorColor: Colors.white,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Spotlight Search',
                                hintStyle: TextStyle(color: Colors.white54),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (v) => setState(() => _query = v),
                              onSubmitted: (_) {
                                if (results.isNotEmpty) {
                                  _open(results.first);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
                  ),
                  if (results.isNotEmpty) const SizedBox(height: 8),
                  if (results.isNotEmpty)
                    _glass(
                      radius: Sequoia.popoverRadius,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < results.length && i < 6; i++)
                            _row(results[i], highlighted: i == 0),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(_LauncherEntry entry, {required bool highlighted}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(entry),
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: highlighted && _query.isNotEmpty
              ? MicroColors.accent.withValues(alpha: 0.85)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(Sequoia.cardRadius),
        ),
        child: Row(
          children: [
            entry.icon(30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  Text(
                    entry.subtitle,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glass({required double radius, required Widget child}) {
    // Frosted from the pre-blurred wallpaper (glass.dart). Deliberately no
    // BackdropFilter: Spotlight can open above the native X11 TextureView,
    // and blurring that surface can turn it into a flat grey rectangle.
    return Glass(
      borderRadius: BorderRadius.circular(radius),
      tint: GlassTint.heavy,
      shadow: true,
      child: child,
    );
  }
}

/// Launchpad-style app grid for the complete Misty OS app registry.
class LaunchpadOverlay extends StatefulWidget {
  const LaunchpadOverlay({
    super.key,
    required this.topPadding,
    required this.onClose,
    required this.onOpen,
    required this.onOpenLinux,
  });

  final double topPadding;
  final VoidCallback onClose;
  final ValueChanged<AppId> onOpen;
  final ValueChanged<LinuxApp> onOpenLinux;

  @override
  State<LaunchpadOverlay> createState() => _LaunchpadOverlayState();
}

class _LaunchpadOverlayState extends State<LaunchpadOverlay> {
  /// Hold an icon, or right-click it.
  Future<void> _menu(_LauncherEntry entry, Offset position, {required bool gone}) async {
    final scope = AppScope.of(context);
    final settings = scope.settings;
    final desktop = !scope.desktop.mobileMode;
    final native = entry.native;
    final linux = entry.linux;
    final id = native?.name ?? 'linux:${linux!.id}';
    final choice = await showMacMenu<String>(
      context,
      position,
      title: entry.title,
      <MacMenuItem<String>>[
        MacMenuItem(gone ? 'Install' : 'Open', 'open', icon: CupertinoIcons.arrow_up_right_square),
        if (desktop && native != null) const MacMenuItem('Keep in Dock', 'dock', icon: CupertinoIcons.pin),
        if (desktop && !settings.desktopApps.contains(id))
          const MacMenuItem('Add to Desktop', 'desktop', icon: Icons.add_to_home_screen_rounded),
        if (!desktop && native != null && settings.homeHidden.contains(native.name))
          const MacMenuItem('Add to Home Screen', 'home', icon: Icons.add_to_home_screen_rounded),
        if (linux != null && !gone && canDeleteLinuxApp(linux)) ...[
          const MacMenuItem.divider(),
          const MacMenuItem('Delete App…', 'delete', icon: CupertinoIcons.trash, destructive: true),
        ],
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'open':
        _open(entry);
      case 'dock':
        await settings.addToDock(native!.name);
      case 'desktop':
        await settings.addToDesktop(id);
      case 'home':
        await settings.showOnHome(native!.name);
      case 'delete':
        final overlay = context;
        await deleteLinuxApp(overlay, linux!);
        if (mounted) widget.onClose();
    }
  }

  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(_LauncherEntry entry) {
    final linuxApp = entry.linux;
    if (linuxApp != null) {
      widget.onOpenLinux(linuxApp);
    } else {
      widget.onOpen(entry.native!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final apps = <_LauncherEntry>[
      for (final app in AppId.values) _LauncherEntry.native(app),
      // Chrome is already here as the Browser; list it once.
      for (final app in kLinuxApps)
        if (app.id != 'chrome') _LauncherEntry.linux(app),
    ]
        .where(
          (entry) =>
              query.isEmpty ||
              entry.title.toLowerCase().contains(query) ||
              entry.subtitle.toLowerCase().contains(query),
        )
        .toList();
    // Deleted programs move to the end, faded; a tap installs them again.
    final runtime = AppScope.of(context).runtime;
    final missing = <_LauncherEntry>{
      for (final entry in apps)
        if (entry.linux != null && !linuxAppPresent(runtime, entry.linux!)) entry,
    };
    apps
      ..removeWhere(missing.contains)
      ..addAll(missing);
    // macOS Launchpad: the whole screen turns to frosted glass, a search
    // field sits at the top and the apps float on it. Tapping empty space
    // closes it.
    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: FrostedWallpaper(
          tint: const Color(0x6B000000),
          child: SafeArea(
            child: Column(
              children: [
                SizedBox(height: widget.topPadding > 0 ? 18 : 26),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x24FFFFFF),
                        borderRadius: BorderRadius.circular(19),
                        border: Border.all(color: const Color(0x26FFFFFF), width: 0.8),
                      ),
                      child: SizedBox(
                        height: 38,
                        child: Row(
                          children: [
                            const SizedBox(width: 10),
                            const Icon(CupertinoIcons.search, color: Colors.white70, size: 17),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                                cursorColor: Colors.white,
                                style: const TextStyle(color: Colors.white, fontSize: 15),
                                decoration: const InputDecoration(
                                  hintText: 'Search',
                                  hintStyle: TextStyle(color: Colors.white60),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final columns = width < 380
                          ? 4
                          : width < 620
                              ? 4
                              : width < 900
                                  ? 6
                                  : 7;
                      final icon = math.min(72.0, (width - 48) / columns * 0.62);
                      final side = math.min(width, columns * 128.0);
                      return Center(
                        child: SizedBox(
                          width: side,
                          child: GridView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: columns,
                              mainAxisSpacing: 18,
                              crossAxisSpacing: 4,
                              childAspectRatio: 0.86,
                            ),
                            itemCount: apps.length,
                            itemBuilder: (context, index) {
                              final entry = apps[index];
                              final gone = missing.contains(entry);
                              final art = entry.icon(icon);
                              return MistyDraggable(
                                data: entry.drag,
                                feedback: art,
                                // On its way to the desktop or the Dock: get
                                // out of the way.
                                onMoved: AppScope.of(context).desktop.mobileMode ? null : widget.onClose,
                                onMenu: (position) => _menu(entry, position, gone: gone),
                                child: Semantics(
                                button: true,
                                label: entry.title,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _open(entry),
                                  onSecondaryTapUp: (details) => _menu(entry, details.globalPosition, gone: gone),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      if (gone)
                                        Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            Opacity(opacity: 0.45, child: art),
                                            const Positioned(
                                              right: -4,
                                              bottom: -2,
                                              child: Icon(CupertinoIcons.cloud_download, size: 20, color: Colors.white),
                                            ),
                                          ],
                                        )
                                      else
                                        art,
                                      const SizedBox(height: 8),
                                      Text(
                                        entry.gridLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                          shadows: [Shadow(color: Color(0x80000000), blurRadius: 6)],
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ),
                              );
                            },
                          ),
                        ),
                      );
                    },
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
