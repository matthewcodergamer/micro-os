import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:xterm/xterm.dart';

/// Encodes one mouse report. Wheel up is code 64 and wheel down 65 in every
/// terminal protocol; xterm 4.0's own encoder used 68/69, which TUIs ignore.
String wheelReport({
  required MouseReportMode mode,
  required int code,
  required int x,
  required int y,
}) {
  return switch (mode) {
    MouseReportMode.sgr => '\x1b[<$code;$x;${y}M',
    MouseReportMode.urxvt => '\x1b[${32 + code};$x;${y}M',
    MouseReportMode.utf || MouseReportMode.normal =>
      '\x1b[M${String.fromCharCode(32 + code)}'
          '${String.fromCharCode(32 + x)}${String.fromCharCode(32 + y)}',
  };
}

/// Switches off xterm's own scrolling inside a [TerminalTouchScroll].
///
/// xterm 4.0 scrolls the scrollback with its own Scrollable and, in
/// full-screen apps (OpenCode, vim, htop), turns drags into mouse-wheel
/// reports. It works out the wheel's cell from the *screen* position as if it
/// were a position inside the terminal, so on a phone the reports land several
/// rows too low: in OpenCode a swipe in the lower half of the screen hits the
/// prompt or footer instead of the conversation, and nothing scrolls. Blocking
/// those built-in scrollers here lets [TerminalTouchScroll] do both jobs with
/// the right coordinates.
class TerminalScrollBehavior extends ScrollBehavior {
  const TerminalScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      // Ignores user drags and wheel events, but still flings when
      // TerminalTouchScroll drives the position itself.
      const NeverScrollableScrollPhysics(parent: ClampingScrollPhysics());

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      child;

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// Finger and wheel scrolling for a terminal, like a phone app:
///
/// * In the shell (scrollback), the content follows the finger and flings.
/// * In full-screen apps that read the mouse (OpenCode, Claude Code, htop),
///   swipes become mouse-wheel reports at the cell under the finger, with
///   momentum, so you can read back through a conversation while the agent
///   keeps working. Apps without mouse support get arrow keys instead.
/// * Mouse wheels and the two-finger trackpad scroll do the same.
///
/// Taps still reach the terminal (focus, keyboard, clicks in OpenCode) and a
/// long press still selects text, because a scroll only starts once the
/// finger has clearly moved.
class TerminalTouchScroll extends StatefulWidget {
  const TerminalTouchScroll({
    super.key,
    required this.terminal,
    required this.scrollController,
    required this.viewKey,
    this.onScrollStart,
    required this.child,
  });

  final Terminal terminal;
  final ScrollController scrollController;

  /// Key of the [TerminalView] inside [child], used to map positions to cells.
  final GlobalKey<TerminalViewState> viewKey;

  /// Called when a finger scroll begins (to cancel long-press menus).
  final VoidCallback? onScrollStart;
  final Widget child;

  @override
  State<TerminalTouchScroll> createState() => _TerminalTouchScrollState();
}

class _TerminalTouchScrollState extends State<TerminalTouchScroll>
    with SingleTickerProviderStateMixin {
  static const Set<PointerDeviceKind> _fingers = <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.unknown,
  };

  // Scrollback.
  Drag? _drag;
  ScrollHoldController? _hold;

  // Wheel reports for full-screen apps.
  bool _wheeling = false;
  double _remainder = 0;
  Offset _wheelAt = Offset.zero;
  late final Ticker _flingTicker = createTicker(_onFlingTick);
  Simulation? _fling;
  double _flingLast = 0;

  @override
  void dispose() {
    _flingTicker.dispose();
    _hold?.cancel();
    _drag?.cancel();
    super.dispose();
  }

  bool get _fullScreenApp => widget.terminal.isUsingAltBuffer;

  ScrollPosition? get _position =>
      widget.scrollController.hasClients ? widget.scrollController.position : null;

  double get _lineHeight {
    try {
      final height = widget.viewKey.currentState?.renderTerminal.lineHeight;
      if (height != null && height > 1) return height;
    } catch (_) {}
    return 18;
  }

  /// The cell under a screen position, measured inside the terminal.
  CellOffset _cellAt(Offset global) {
    try {
      final render = widget.viewKey.currentState?.renderTerminal;
      if (render != null && render.attached) {
        return render.getCellOffset(render.globalToLocal(global));
      }
    } catch (_) {}
    final terminal = widget.terminal;
    return CellOffset(terminal.viewWidth ~/ 2, terminal.viewHeight ~/ 2);
  }

  /// Sends one wheel report to the full-screen app.
  ///
  /// The report is encoded here instead of through `Terminal.mouseInput`
  /// because xterm 4.0 numbers the wheel buttons 68/69. The terminal protocol
  /// (and every TUI, OpenCode included) expects 64 (up) and 65 (down), so the
  /// old reports were read as "button 4 + Shift" and the conversation did not
  /// move. Encoding the standard codes here also keeps the fallback honest:
  /// apps that never asked for mouse input get arrow keys.
  void _sendWheel({required bool up}) {
    final terminal = widget.terminal;
    final mode = terminal.mouseMode;
    if (mode == MouseMode.none || mode == MouseMode.clickOnly) {
      // less, man and friends: the alternate-scroll convention.
      terminal.keyInput(up ? TerminalKey.arrowUp : TerminalKey.arrowDown);
      return;
    }
    final cell = _cellAt(_wheelAt);
    final report = wheelReport(
      mode: terminal.mouseReportMode,
      code: up ? 64 : 65,
      x: cell.x + 1,
      y: cell.y + 1,
    );
    terminal.onOutput?.call(report);
  }

  /// Moves a full-screen app's view by [fingerDelta] pixels (positive: the
  /// finger went down, so earlier lines come into view).
  void _wheelBy(double fingerDelta, {int maxReports = 12}) {
    final line = _lineHeight;
    _remainder += fingerDelta;
    var sent = 0;
    while (_remainder.abs() >= line && sent < maxReports) {
      final up = _remainder > 0;
      _sendWheel(up: up);
      _remainder += up ? -line : line;
      sent++;
    }
    // A very fast fling doesn't queue a backlog of reports.
    if (_remainder.abs() >= line) _remainder = _remainder.sign * (line - 0.5);
  }

  // ------------------------------------------------------------ gestures

  void _onDown(DragDownDetails details) {
    _stopFling();
    if (_fullScreenApp) return;
    final position = _position;
    if (position != null && _hold == null && _drag == null) {
      _hold = position.hold(_disposeHold);
    }
  }

  void _onStart(DragStartDetails details) {
    widget.onScrollStart?.call();
    _wheeling = _fullScreenApp;
    if (_wheeling) {
      _hold?.cancel();
      _remainder = 0;
      _wheelAt = details.globalPosition;
      return;
    }
    final position = _position;
    if (position == null) return;
    _drag = position.drag(details, _disposeDrag);
  }

  void _onUpdate(DragUpdateDetails details) {
    if (_wheeling) {
      _wheelAt = details.globalPosition;
      _wheelBy(details.primaryDelta ?? details.delta.dy);
      return;
    }
    _drag?.update(details);
  }

  void _onEnd(DragEndDetails details) {
    if (_wheeling) {
      _wheeling = false;
      _startFling(details.primaryVelocity ?? 0);
      return;
    }
    _drag?.end(details);
  }

  void _onCancel() {
    _wheeling = false;
    _hold?.cancel();
    _drag?.cancel();
  }

  void _disposeHold() => _hold = null;

  void _disposeDrag() => _drag = null;

  // --------------------------------------------------------------- fling

  void _startFling(double velocity) {
    if (velocity.abs() < 250) return;
    _fling = FrictionSimulation(0.12, 0, velocity.clamp(-6000.0, 6000.0).toDouble());
    _flingLast = 0;
    _flingTicker
      ..stop()
      ..start();
  }

  void _onFlingTick(Duration elapsed) {
    final fling = _fling;
    if (fling == null) {
      _stopFling();
      return;
    }
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final x = fling.x(t);
    _wheelBy(x - _flingLast, maxReports: 4);
    _flingLast = x;
    if (fling.isDone(t) || fling.dx(t).abs() < 40 || t > 4) _stopFling();
  }

  void _stopFling() {
    if (_flingTicker.isActive) _flingTicker.stop();
    _fling = null;
  }

  // ------------------------------------------------- mouse and trackpad

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      final scroll = resolved as PointerScrollEvent;
      final dy = scroll.scrollDelta.dy;
      if (_fullScreenApp) {
        _stopFling();
        _wheelAt = scroll.position;
        // A positive delta scrolls down, toward newer lines.
        _wheelBy(-dy);
        return;
      }
      final position = _position;
      if (position == null) return;
      final target = (position.pixels + dy)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (target != position.pixels) position.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: RawGestureDetector(
        gestures: <Type, GestureRecognizerFactory>{
          VerticalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            () => VerticalDragGestureRecognizer(debugOwner: this, supportedDevices: _fingers),
            (recognizer) {
              recognizer
                ..dragStartBehavior = DragStartBehavior.start
                ..onDown = _onDown
                ..onStart = _onStart
                ..onUpdate = _onUpdate
                ..onEnd = _onEnd
                ..onCancel = _onCancel;
            },
          ),
        },
        child: ScrollConfiguration(
          behavior: const TerminalScrollBehavior(),
          child: widget.child,
        ),
      ),
    );
  }
}
