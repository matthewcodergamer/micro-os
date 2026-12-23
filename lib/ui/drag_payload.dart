import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' 
    show
        DelayedMultiDragGestureRecognizer,
        GestureMultiDragStartCallback,
        ImmediateMultiDragGestureRecognizer,
        MultiDragGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/linux_apps.dart';
import '../models/window_state.dart';
import 'mac_icons.dart';

/// What is being dragged around the shell: an app icon or Linux files.
///
/// Drag sources (Dock, home screen, Finder) put one of these on a
/// [Draggable]; drop targets (the Trash, folders, the Dock, Terminal) accept
/// the kinds they understand.
sealed class MistyDrag {
  const MistyDrag({this.desktopId});

  /// Set when it was picked up from the desktop: the icon that was grabbed.
  final String? desktopId;
}

/// A Linux program's icon.
class LinuxAppDrag extends MistyDrag {
  const LinuxAppDrag(this.app, {super.desktopId});

  final LinuxApp app;
}

/// One of the desktop's standard folders (Home, Phone...): it moves around
/// the desktop, and dropping it on the Trash only takes the icon away.
class PlaceDrag extends MistyDrag {
  const PlaceDrag({required super.desktopId});
}

/// An app icon. [fromDock] / [fromHome] say where it was picked up, which
/// decides what dropping it on the Trash means (remove from Dock / Home).
class AppDrag extends MistyDrag {
  const AppDrag(this.app, {this.fromDock = false, this.fromHome = false, super.desktopId});

  final AppId app;
  final bool fromDock;
  final bool fromHome;
}

/// One or more files or folders, as absolute paths inside the Linux guest.
class FileDrag extends MistyDrag {
  const FileDrag(this.paths, {required this.label, this.isDirectory = false, super.desktopId});

  final List<String> paths;

  /// Name shown under the drag image ("photo.png", "3 items").
  final String label;
  final bool isDirectory;
}

/// A [Draggable] that only answers some pointers: a finger has to hold first
/// (a quick swipe still scrolls), a mouse picks things up right away.
class _KindDraggable extends Draggable<MistyDrag> {
  const _KindDraggable({
    required this.mouse,
    this.delay = Duration.zero,
    required super.data,
    required super.feedback,
    required super.child,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
  }) : super(dragAnchorStrategy: pointerDragAnchorStrategy);

  final bool mouse;
  final Duration delay;

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) {
    if (mouse) {
      return ImmediateMultiDragGestureRecognizer(
        supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
      )..onStart = onStart;
    }
    return DelayedMultiDragGestureRecognizer(
      delay: delay,
      supportedDevices: const <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      },
    )..onStart = (Offset position) {
        final drag = onStart(position);
        if (drag != null) HapticFeedback.selectionClick();
        return drag;
      };
  }
}

/// Press-and-hold to pick something up, iOS and macOS style.
///
/// Holding without moving and letting go opens [onMenu] (the item's context
/// menu); holding and moving drags [data] to any [DragTarget<MistyDrag>].
/// One gesture covers both, so long-press menus keep working everywhere. A
/// mouse needs no hold: it drags at once and has the right button for menus.
class MistyDraggable extends StatefulWidget {
  const MistyDraggable({
    super.key,
    required this.data,
    required this.feedback,
    required this.child,
    this.onMenu,
    this.onDragStarted,
    this.onDragEnded,
    this.onMoved,
    this.delay = const Duration(milliseconds: 350),
  });

  final MistyDrag data;

  /// The lifted copy that follows the finger or cursor.
  final Widget feedback;
  final Widget child;

  /// Called with the press position when the item was held but not moved.
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onDragStarted;
  final VoidCallback? onDragEnded;

  /// Called once, when a picked-up item really starts to travel.
  final VoidCallback? onMoved;
  final Duration delay;

  @override
  State<MistyDraggable> createState() => _MistyDraggableState();
}

class _MistyDraggableState extends State<MistyDraggable> {
  Offset? _start;
  double _travel = 0;

  @override
  Widget build(BuildContext context) {
    final feedback = Material(
      type: MaterialType.transparency,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.scale(scale: 1.08, child: widget.feedback),
      ),
    );
    Widget draggable({required bool mouse, required Widget child}) => _KindDraggable(
          mouse: mouse,
          delay: widget.delay,
          data: widget.data,
          feedback: feedback,
          childWhenDragging: Opacity(opacity: 0.35, child: widget.child),
          onDragStarted: () {
            _travel = 0;
            widget.onDragStarted?.call();
          },
          onDragUpdate: (details) {
            _start ??= details.globalPosition;
            final before = _travel;
            _travel = math.max(_travel, (details.globalPosition - _start!).distance);
            if (before < 14 && _travel >= 14) widget.onMoved?.call();
          },
          onDragEnd: (details) {
            final start = _start;
            final moved = _travel;
            _start = null;
            widget.onDragEnded?.call();
            // Held still and released: that was a long press, not a drag.
            if (!mouse && !details.wasAccepted && moved < 14 && widget.onMenu != null) {
              widget.onMenu!(start ?? details.offset);
            }
          },
          child: child,
        );
    return draggable(mouse: true, child: draggable(mouse: false, child: widget.child));
  }
}

/// The lifted look of a dragged app icon.
class AppDragFeedback extends StatelessWidget {
  const AppDragFeedback({super.key, required this.app, required this.size});

  final AppId app;
  final double size;

  @override
  Widget build(BuildContext context) => MacAppIcon(app: app, size: size);
}

/// The lifted look of dragged files: their icon with the name underneath.
class FileDragFeedback extends StatelessWidget {
  const FileDragFeedback({super.key, required this.drag, this.size = 56});

  final FileDrag drag;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            FinderItemIcon(
              kind: drag.isDirectory ? 'folder' : 'file',
              name: drag.label,
              size: size,
            ),
            if (drag.paths.length > 1)
              Positioned(
                right: -6,
                top: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF3B30),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${drag.paths.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Container(
          constraints: const BoxConstraints(maxWidth: 140),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF0A84FF),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            drag.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// Shell-quotes [path] for pasting into a terminal (what macOS Terminal does
/// when a file is dropped on it).
String shellQuote(String path) {
  if (RegExp(r'^[A-Za-z0-9_./+:@%-]+$').hasMatch(path)) return path;
  return "'${path.replaceAll("'", r"'\''")}'";
}

/// A light tap of haptics when something lands on a target.
void dropFeedback() => HapticFeedback.selectionClick();
