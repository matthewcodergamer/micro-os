import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';

/// The last picture of each window, for the app switcher's cards.
///
/// A minimized window is not painted, so its picture is taken just before it
/// goes. Pictures are small (about 2 MB) and go when their window closes.
class WindowSnapshots {
  WindowSnapshots._();

  static final Map<int, ui.Image> _images = <int, ui.Image>{};
  static final Map<int, GlobalKey> _keys = <int, GlobalKey>{};

  static ui.Image? of(int id) => _images[id];

  static GlobalKey _keyFor(int id) => _keys.putIfAbsent(id, () => GlobalKey(debugLabel: 'window $id'));

  static void capture(int id) {
    final boundary = _keys[id]?.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.attached || !boundary.hasSize || boundary.size.isEmpty) return;
    try {
      final image = boundary.toImageSync(pixelRatio: 1.25);
      _images.remove(id)?.dispose();
      _images[id] = image;
    } catch (_) {
      // Never painted, or painted by Android itself: the card shows the icon.
    }
  }

  static void forget(int id) {
    _images.remove(id)?.dispose();
    _keys.remove(id);
  }
}

/// Wraps a window's content so [WindowSnapshots] can picture it.
class SnapshotWindow extends StatefulWidget {
  const SnapshotWindow({super.key, required this.id, required this.minimized, required this.child});

  final int id;
  final bool minimized;
  final Widget child;

  @override
  State<SnapshotWindow> createState() => _SnapshotWindowState();
}

class _SnapshotWindowState extends State<SnapshotWindow> {
  @override
  void didUpdateWidget(SnapshotWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Still painted as it was: this frame has not laid anything out yet.
    if (widget.minimized && !oldWidget.minimized) WindowSnapshots.capture(widget.id);
  }

  @override
  void dispose() {
    WindowSnapshots.forget(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(key: WindowSnapshots._keyFor(widget.id), child: widget.child);
}
