import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../services/file_ops.dart';
import 'app_actions.dart';
import 'drag_payload.dart';

/// The Trash, on the desktop and the home screen.
///
/// Drop files on it (from Finder or the desktop) to move them to the Linux
/// Trash, or an app picked up from the Dock to take it off the Dock. Tap it
/// to open the Trash in Finder. The can fills up while it holds anything.
class TrashIcon extends StatefulWidget {
  const TrashIcon({
    super.key,
    required this.size,
    required this.onOpen,
    this.labelStyle,
    this.showLabel = true,
    this.interactive = true,
  });

  final double size;
  final VoidCallback onOpen;
  final TextStyle? labelStyle;
  final bool showLabel;

  /// Off on the desktop, whose icons handle clicks themselves; drops still
  /// land here.
  final bool interactive;

  @override
  State<TrashIcon> createState() => _TrashIconState();
}

class _TrashIconState extends State<TrashIcon> {
  bool _full = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    FileOps.revision.addListener(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    FileOps.revision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final full = FileOps.trashHasItems(AppScope.of(context).runtime);
    if (full != _full) setState(() => _full = full);
  }

  Future<void> _accept(MistyDrag data) async {
    dropFeedback();
    final scope = AppScope.of(context);
    if (data is LinuxAppDrag && data.desktopId == null) {
      await deleteLinuxApp(context, data.app);
      return;
    }
    if (data is AppDrag && data.fromDock) {
      await scope.settings.removeFromDock(data.app.name);
      return;
    }
    if (data is! FileDrag) {
      // A shortcut or a standard folder: only its icon goes.
      final id = data.desktopId;
      if (id != null) await scope.settings.removeFromDesktop(id);
      return;
    }
    try {
      await FileOps.moveToTrash(scope.runtime, data.paths);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not move to Trash: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    return DragTarget<MistyDrag>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        return data is FileDrag || data.desktopId != null || data is LinuxAppDrag || (data is AppDrag && data.fromDock);
      },
      onAcceptWithDetails: (details) => _accept(details.data),
      builder: (context, candidates, _) {
        final hovering = candidates.isNotEmpty;
        return Semantics(
          button: true,
          label: 'Trash',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: widget.interactive ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
              onTapDown: widget.interactive ? (_) => setState(() => _pressed = true) : null,
              onTapUp: widget.interactive ? (_) => setState(() => _pressed = false) : null,
              onTapCancel: widget.interactive ? () => setState(() => _pressed = false) : null,
              onTap: widget.interactive ? widget.onOpen : null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedScale(
                    scale: hovering ? 1.18 : _pressed ? 0.9 : 1,
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    child: Image.asset(
                      _full || hovering ? 'assets/icons/apps/trash_full.png' : 'assets/icons/apps/trash.png',
                      width: size,
                      height: size,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                    ),
                  ),
                  if (widget.showLabel) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Trash',
                      style: widget.labelStyle ??
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            shadows: [Shadow(color: Color(0xB3000000), blurRadius: 4)],
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
