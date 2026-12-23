import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../core/shell_mode.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../services/linux_runtime.dart';

double _clampD(double v, double lo, double hi) {
  if (hi < lo) return lo;
  return v < lo ? lo : (v > hi ? hi : v);
}

/// Where a dragged window lands when it is dropped on a screen edge.
enum SnapZone { maximize, left, right, topLeft, topRight, bottomLeft, bottomRight }

/// Owns the window list, stacking order, focus and the lock state. This is
/// the piece that turns a pile of widgets into something that behaves like a
/// desktop.
///
/// Geometry is expressed in the coordinate space of the interactive layer
/// (the screen minus left/right cutout insets and minus the on-screen
/// keyboard). [topReserve] is the menu bar (plus any top cutout) and
/// [bottomReserve] is the Dock.
///
/// Phone-first behaviour (kept from the original): below
/// [kCompactBreakpoint] apps open maximized as immersive workspaces and the
/// green traffic light restores the floating desktop window.
class DesktopState extends ChangeNotifier {
  DesktopState(this.runtime);

  final LinuxRuntime runtime;

  final List<ManagedWindow> windows = <ManagedWindow>[];

  int _sequence = 0;
  int _zCounter = 0;

  /// The shell always starts at the login screen.
  bool locked = true;

  double topReserve = kMenuBarHeight;
  double bottomReserve = kDockReserved;
  double bottomInset = 0;
  Size _screen = Size.zero;

  /// User-selected window presentation. [ShellMode.automatic] is resolved
  /// against the screen size on every sync, so rotating or resizing never
  /// leaves a phone in the wrong layout.
  ShellMode shellMode = ShellMode.automatic;

  /// The resolved layout for the last measured screen.
  bool _mobileLayout = false;
  bool _layoutResolved = false;

  /// Edge-snap target while a window is being dragged (drawn as a preview).
  SnapZone? snapZone;

  /// Window currently being dragged or resized. Its frame follows the
  /// pointer 1:1 instead of animating towards it.
  int? interactingId;

  void beginInteraction(int id) {
    interactingId = id;
  }

  void endInteraction() {
    if (interactingId == null) return;
    interactingId = null;
    notifyListeners();
  }

  Size get screen => _screen;

  /// True when apps should use the edge-to-edge mobile presentation.
  bool get mobileMode => _layoutResolved
      ? _mobileLayout
      : resolveMobileShell(
          shellMode,
          _screen.isEmpty ? const Size(600, 600) : _screen,
        );

  bool get isCompact => _screen.width > 0 && _screen.width < kCompactBreakpoint;

  ManagedWindow? get focused {
    ManagedWindow? best;
    for (final w in windows) {
      if (w.minimized) continue;
      if (best == null || w.zIndex > best.zIndex) best = w;
    }
    return best;
  }

  List<ManagedWindow> get ordered {
    final list = [...windows]..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    return list;
  }

  bool isRunning(AppId app) => windows.any((w) => w.app == app);

  ManagedWindow? windowFor(AppId app) {
    for (final w in windows) {
      if (w.app == app) return w;
    }
    return null;
  }

  void lock() {
    if (locked) return;
    locked = true;
    notifyListeners();
  }

  void unlock() {
    if (!locked) return;
    locked = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------- geometry

  /// Floating-window area: below the menu bar, above the Dock.
  Rect _area(Size screen) {
    final bottom = math.max(
      topReserve + 160.0,
      screen.height - bottomReserve - bottomInset,
    );
    return Rect.fromLTRB(0, topReserve, screen.width, bottom);
  }

  /// Where a maximized window sits.
  ///
  /// The mobile layout is full screen down to the home-indicator strip that
  /// the shell passes as [bottomReserve] (there is no Dock over apps), or to
  /// the top of the keyboard when that is higher.
  Rect _maxRect(Size screen) {
    if (resolveMobileShell(shellMode, screen)) {
      return Rect.fromLTRB(
        0,
        topReserve,
        screen.width,
        math.max(topReserve + 160.0, screen.height - math.max(bottomReserve, bottomInset)),
      );
    }
    return _area(screen);
  }

  /// Size for a floating window, clamped so classic desktop windows still fit
  /// a phone when the user explicitly chooses [ShellMode.desktop].
  Size _floatingSize(AppId app, Rect area) {
    final preferred = app.defaultSize;
    final maxWidth = math.max(160.0, area.width - 24);
    final maxHeight = math.max(160.0, area.height - 24);
    return Size(
      math.min(preferred.width, maxWidth),
      math.min(preferred.height, maxHeight),
    );
  }

  void _enterMobileLayout(Size screen) {
    for (final w in windows) {
      // Remember how the window looked in the desktop layout so switching
      // back is lossless.
      if (!w.maximized) w.restoreRect = w.rect;
      w.maximized = true;
      w.pinned = true;
      w.rect = _maxRect(screen);
    }
  }

  void _leaveMobileLayout(Size screen) {
    for (final w in windows) {
      if (!w.pinned) continue;
      w.pinned = false;
      final restore = w.restoreRect;
      if (restore != null) {
        w.maximized = false;
        w.rect = restore;
        w.restoreRect = null;
      } else {
        // The window was already maximized in the desktop layout; keep it
        // maximized there instead of shrinking it as a surprise.
        w.maximized = true;
        w.rect = _area(screen);
      }
    }
  }

  void syncToScreen(
    Size screen, {
    double topReserve = kMenuBarHeight,
    double bottomReserve = kDockReserved,
    double bottomInset = 0,
    ShellMode? shellMode,
  }) {
    final nextMode = shellMode ?? this.shellMode;
    final mobile = resolveMobileShell(nextMode, screen);
    final modeChanged = !_layoutResolved || mobile != _mobileLayout;
    final changed = modeChanged ||
        _screen != screen ||
        this.topReserve != topReserve ||
        this.bottomReserve != bottomReserve ||
        this.bottomInset != bottomInset ||
        this.shellMode != nextMode;
    _screen = screen;
    this.topReserve = topReserve;
    this.bottomReserve = bottomReserve;
    this.bottomInset = bottomInset;
    this.shellMode = nextMode;
    _mobileLayout = mobile;
    _layoutResolved = true;

    if (modeChanged) {
      if (mobile) {
        _enterMobileLayout(screen);
      } else {
        _leaveMobileLayout(screen);
      }
    }

    if (changed) {
      // Keep every window inside the usable area when the keyboard,
      // orientation, Dock or presentation mode changes. Mobile and maximized
      // windows are glued to the workspace.
      for (final w in windows) {
        if (w.maximized || w.pinned) {
          w.rect = _maxRect(screen);
        } else {
          final area = _area(screen);
          final width = math.min(w.rect.width, area.width);
          final height = math.min(w.rect.height, area.height);
          final left = _clampD(w.rect.left, area.left, area.right - width);
          final top = _clampD(w.rect.top, area.top, area.bottom - height);
          w.rect = Rect.fromLTWH(left, top, width, height);
        }
      }
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- windows

  ManagedWindow open(
    AppId app, {
    Size? screen,
    List<String>? args,
    bool newWindow = false,
  }) {
    // Keep the legacy screen argument used by the desktop widgets while
    // allowing callers that rely on syncToScreen() to omit it.
    final rawScreen = screen ?? _screen;
    // On the first frames _screen can still be Size.zero. Never build a window
    // with a zero/negative rect: it is invisible and looks exactly like the
    // "blank white window" bug users report.
    final layoutScreen = rawScreen.isEmpty ? const Size(1080, 1920) : rawScreen;
    if (!newWindow) {
      final existing = windowFor(app);
      if (existing != null) {
        if (existing.minimized) {
          existing.minimized = false;
        }
        focus(existing.id);
        return existing;
      }
    }

    final id = ++_sequence;
    final area = _area(layoutScreen);
    final size = _floatingSize(app, area);
    final origin = _cascadeOrigin(area, size);
    var rect = Rect.fromLTWH(
      origin.dx,
      origin.dy,
      size.width,
      size.height,
    );

    // Clamp the floating window inside the workspace before it is ever shown.
    final left = _clampD(rect.left, area.left, area.right - rect.width);
    final top = _clampD(rect.top, area.top, area.bottom - rect.height);
    rect = Rect.fromLTWH(left, top, rect.width, rect.height);

    // Phones use edge-to-edge windows. The floating rect is retained so the
    // user can switch to the desktop layout without losing their place.
    final maximize = resolveMobileShell(shellMode, layoutScreen);
    final floatingRect = rect;
    if (maximize) {
      rect = _maxRect(layoutScreen);
    }

    // Defensive clamp so a window can never be born with no visible area.
    final minWidth = math.min(320.0, layoutScreen.width);
    final minHeight = math.min(200.0, layoutScreen.height);
    if (rect.width < minWidth || rect.height < minHeight) {
      rect = Rect.fromLTWH(
        rect.left,
        rect.top,
        math.max(minWidth, rect.width),
        math.max(minHeight, rect.height),
      );
    }

    final w = ManagedWindow(
      id: id,
      app: app,
      title: app.title,
      rect: rect,
      zIndex: ++_zCounter,
      args: args,
    );
    if (maximize) {
      w.maximized = true;
      w.pinned = true;
      w.restoreRect = floatingRect;
    }
    windows.add(w);
    notifyListeners();
    return w;
  }

  /// Places a new floating window: the first one is centred, later ones
  /// cascade down and to the right from the front-most window (like macOS),
  /// wrapping back to the top-left corner when they would leave the screen.
  Offset _cascadeOrigin(Rect area, Size size) {
    final centred = Offset(
      area.left + (area.width - size.width) / 2,
      area.top + (area.height - size.height) / 2,
    );
    ManagedWindow? front;
    for (final w in windows) {
      if (w.minimized || w.maximized || w.pinned) continue;
      if (front == null || w.zIndex > front.zIndex) front = w;
    }
    if (front == null) return centred;
    const step = 30.0;
    var next = front.rect.topLeft + const Offset(step, step);
    if (next.dx + size.width > area.right || next.dy + size.height > area.bottom) {
      next = Offset(area.left + 12, area.top + 10);
    }
    return next;
  }

  void focus(int id) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null) return;
    // Every pointer-down inside a window calls focus(). When the window is
    // already in front, notifying would rebuild the whole desktop on each tap
    // and keystroke for nothing.
    if (!w.minimized && identical(focused, w)) return;
    if (w.minimized) w.minimized = false;
    w.zIndex = ++_zCounter;
    notifyListeners();
  }

  void close(int id) {
    windows.removeWhere((w) => w.id == id);
    notifyListeners();
  }

  void minimize(int id) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null) return;
    w.minimized = true;
    notifyListeners();
  }

  /// Back to the home screen: every visible window steps aside (and keeps
  /// running), like swiping up on a phone or "Show Desktop" on a Mac.
  void goHome() {
    _shownDesktop = <int>[
      for (final w in ordered)
        if (!w.minimized) w.id,
    ];
    var changed = false;
    for (final w in windows) {
      if (!w.minimized) {
        w.minimized = true;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Windows hidden by the last [goHome], back to front.
  List<int> _shownDesktop = <int>[];

  /// "Show Desktop": hides every window, and brings the same ones back in the
  /// same order when pressed again.
  void toggleShowDesktop() {
    if (windows.any((w) => !w.minimized)) {
      goHome();
      return;
    }
    for (final id in _shownDesktop) {
      for (final w in windows) {
        if (w.id != id) continue;
        w.minimized = false;
        w.zIndex = ++_zCounter;
      }
    }
    _shownDesktop = <int>[];
    notifyListeners();
  }

  /// Alt-Tab: brings the window at the back to the front, so pressing it
  /// again keeps cycling through all of them. [backwards] sends the front one
  /// to the back instead.
  void cycleWindows({bool backwards = false}) {
    final open = ordered.where((w) => !w.minimized).toList();
    if (open.length < 2) return;
    if (backwards) {
      open.last.zIndex = open.first.zIndex - 1;
    } else {
      open.first.zIndex = ++_zCounter;
    }
    notifyListeners();
  }

  /// Keyboard tiling: Left/Right halve the window, Up fills the screen, Down
  /// gives a tiled or zoomed window its own size back.
  void tileFocused(SnapZone? zone, Size screen) {
    final w = focused;
    if (w == null || w.pinned) return;
    if (zone != null) {
      snap(w.id, zone, screen);
      return;
    }
    if (w.maximized) {
      toggleMaximize(w.id, screen);
    } else if (w.restoreRect != null) {
      w.rect = w.restoreRect!;
      w.restoreRect = null;
      notifyListeners();
    } else {
      minimize(w.id);
    }
  }

  /// Mobile: margins around the window, or the whole width for its content.
  void toggleEdgeToEdge(int id) {
    for (final w in windows) {
      if (w.id == id) w.edgeToEdge = !w.edgeToEdge;
    }
    notifyListeners();
  }

  void setTitle(int id, String title) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null) return;
    if (w.title == title) return;
    w.title = title;
    notifyListeners();
  }

  void toggleMaximize(int id, Size screen) {
    // Full-screen windows have no desktop chrome to restore. Switching
    // presentation mode is an explicit user choice in Settings.
    if (resolveMobileShell(shellMode, screen)) return;
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null) return;
    if (w.maximized) {
      w.maximized = false;
      w.pinned = false;
      w.rect = w.restoreRect ?? appDefaultRect(w.app, screen);
      w.restoreRect = null;
    } else {
      w.restoreRect = w.rect;
      w.maximized = true;
      w.pinned = false;
      w.rect = _maxRect(screen);
    }
    focus(id);
  }

  /// Rectangle a window would occupy in [zone].
  Rect snapRect(SnapZone zone, Size screen) {
    final area = _area(screen);
    return switch (zone) {
      SnapZone.maximize => _maxRect(screen),
      SnapZone.left => Rect.fromLTWH(area.left, area.top, area.width / 2, area.height),
      SnapZone.right => Rect.fromLTWH(area.left + area.width / 2, area.top, area.width / 2, area.height),
      SnapZone.topLeft => Rect.fromLTWH(area.left, area.top, area.width / 2, area.height / 2),
      SnapZone.topRight =>
        Rect.fromLTWH(area.left + area.width / 2, area.top, area.width / 2, area.height / 2),
      SnapZone.bottomLeft =>
        Rect.fromLTWH(area.left, area.top + area.height / 2, area.width / 2, area.height / 2),
      SnapZone.bottomRight => Rect.fromLTWH(
          area.left + area.width / 2, area.top + area.height / 2, area.width / 2, area.height / 2),
    };
  }

  void setSnapZone(SnapZone? zone) {
    if (snapZone == zone) return;
    snapZone = zone;
    notifyListeners();
  }

  /// Drops window [id] into [zone] (edge tiling or maximize).
  void snap(int id, SnapZone zone, Size screen) {
    snapZone = null;
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null || w.pinned) {
      notifyListeners();
      return;
    }
    if (zone == SnapZone.maximize) {
      if (!w.maximized) {
        w.restoreRect = w.rect;
        w.maximized = true;
        w.rect = _maxRect(screen);
      }
    } else {
      w.restoreRect ??= w.rect;
      w.maximized = false;
      w.rect = snapRect(zone, screen);
    }
    w.zIndex = ++_zCounter;
    notifyListeners();
  }

  Rect appDefaultRect(AppId app, Size screen) {
    final area = _area(screen);
    final size = _floatingSize(app, area);
    return Rect.fromLTWH(
      area.left + (area.width - size.width) / 2,
      area.top + (area.height - size.height) / 2,
      size.width,
      size.height,
    );
  }

  /// Called when a tiled window starts being dragged: it gets its floating
  /// size back, keeping the grab point under the pointer.
  void unsnap(int id, Offset globalPointer) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null || w.maximized || w.pinned) return;
    final restore = w.restoreRect;
    if (restore == null) return;
    final fraction = w.rect.width <= 0
        ? 0.5
        : ((globalPointer.dx - w.rect.left) / w.rect.width).clamp(0.0, 1.0);
    final left = globalPointer.dx - restore.width * fraction;
    w.rect = Rect.fromLTWH(left, w.rect.top, restore.width, restore.height);
    w.restoreRect = null;
    notifyListeners();
  }

  void move(int id, Offset delta, Size screen) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null || w.maximized || w.pinned) return;
    final area = _area(screen);
    var left = w.rect.left + delta.dx;
    var top = w.rect.top + delta.dy;
    // Keep a little of the title bar visible.
    left = _clampD(left, area.left - w.rect.width + 80, area.right - 80);
    top = _clampD(top, area.top, area.bottom - 40);
    // Only this window's frame follows (see ManagedWindow.geometry).
    w.rect = Rect.fromLTWH(left, top, w.rect.width, w.rect.height);
  }

  void resizeEdges(
    int id,
    Size screen, {
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) {
    final w = windows.cast<ManagedWindow?>().firstWhere(
          (x) => x!.id == id,
          orElse: () => null,
        );
    if (w == null || w.maximized || w.pinned) return;
    final area = _area(screen);
    var l = w.rect.left;
    var t = w.rect.top;
    var r = w.rect.right;
    var b = w.rect.bottom;
    if (left != null) l = left;
    if (top != null) t = top;
    if (right != null) r = right;
    if (bottom != null) b = bottom;
    // Minimum size.
    if (r - l < 280) {
      if (left != null) {
        l = r - 280;
      } else {
        r = l + 280;
      }
    }
    if (b - t < 180) {
      if (top != null) {
        t = b - 180;
      } else {
        b = t + 180;
      }
    }
    // Keep inside the floating area (roughly).
    l = _clampD(l, area.left - 40, area.right - 80);
    t = _clampD(t, area.top, area.bottom - 40);
    r = _clampD(r, l + 280, area.right + 40);
    b = _clampD(b, t + 180, area.bottom + 40);
    w.rect = Rect.fromLTRB(l, t, r, b);
  }

  @override
  void dispose() {
    windows.clear();
    super.dispose();
  }
}
