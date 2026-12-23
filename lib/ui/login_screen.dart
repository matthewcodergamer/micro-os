import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../services/settings_store.dart';
import 'glass.dart';

/// Full-screen lock / login surface shown when DesktopState.locked is true.
///
/// Behaviour follows macOS: the account is shown first, then a tap or an upward
/// swipe slides the profile up and fades the password field into view. A wrong
/// password shakes the panel instead of silently doing nothing.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.settings,
    required this.onUnlock,
  });

  final SettingsStore settings;
  final VoidCallback onUnlock;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();
  String? _error;
  bool _obscure = true;
  Timer? _clockTimer;

  late final AnimationController _entrance;
  late final AnimationController _shake;

  /// iOS-style swipe up: 0 = resting, 1 = the lock screen is gone. Follows the
  /// finger while dragging, then finishes or springs back on release.
  late final AnimationController _swipe;
  double _dragHeight = 1;
  bool _swipeHandled = false;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  bool get _needsPassword => widget.settings.hasPassword;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
    _swipe = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
    _fade = CurvedAnimation(parent: _entrance, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.035),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entrance, curve: Curves.easeOutCubic));
    _entrance.forward();

    // Like macOS, the password field is there from the start (no
    // "Enter Password" stage first).

    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _entrance.dispose();
    _shake.dispose();
    _swipe.dispose();
    _passwordFocus.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Swipe up (or tap the field) focuses the password field.
  void _reveal() {
    setState(() => _error = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _passwordFocus.requestFocus();
    });
  }

  bool _showHelp = false;

  void _tryUnlock() {
    if (widget.settings.loginPasswordStorageUnavailable) {
      setState(
        () => _error = 'Secure password storage is unavailable. Restart Misty OS and try again.',
      );
      _shake.forward(from: 0);
      return;
    }
    final stored = widget.settings.loginPassword;
    if (stored == null || stored.isEmpty) {
      HapticFeedback.selectionClick();
      widget.onUnlock();
      return;
    }
    if (_password.text == stored) {
      HapticFeedback.selectionClick();
      widget.onUnlock();
      return;
    }
    setState(() => _error = 'Incorrect password. Try again.');
    _password.clear();
    HapticFeedback.heavyImpact();
    _shake.forward(from: 0);
    _passwordFocus.requestFocus();
  }

  void _swipeUp() {
    if (_needsPassword) {
      _reveal();
    } else {
      _tryUnlock();
    }
  }

  void _dragStart(DragStartDetails details) {
    _swipeHandled = false;
    _swipe.stop();
  }

  void _dragUpdate(DragUpdateDetails details) {
    // A full swipe is a bit under half the screen; the content follows the
    // finger 1:1 for the first part, then resists.
    final delta = -(details.primaryDelta ?? 0) / (_dragHeight * 0.42);
    _swipe.value = (_swipe.value + delta).clamp(0.0, 1.0);
  }

  void _dragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final complete = velocity < -700 || (_swipe.value > 0.35 && velocity < 300);
    if (!complete) {
      _swipe.animateBack(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
      return;
    }
    if (_needsPassword) {
      // The password still has to be typed: settle back and focus the field.
      _swipe.animateBack(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      _swipeUp();
      return;
    }
    HapticFeedback.lightImpact();
    final remaining = (1 - _swipe.value).clamp(0.2, 1.0);
    _swipe
        .animateTo(1, duration: Duration(milliseconds: (300 * remaining).round()), curve: Curves.easeOutCubic)
        .whenComplete(() {
      if (!mounted || _swipeHandled) return;
      _swipeHandled = true;
      _swipeUp();
    });
  }

  Widget _avatar(double size) {
    final name = widget.settings.userName.trim();
    final initial = name.isEmpty ? '' : String.fromCharCode(name.runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF8E8CF8), Color(0xFF4F7CF6)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.45), width: 1.5),
        boxShadow: const [
          BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      alignment: Alignment.center,
      child: initial.isEmpty
          ? Icon(Icons.person_rounded, color: Colors.white, size: size * 0.56)
          : Text(
              initial,
              style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.44,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
    );
  }

  Widget _capsule({required Widget child, VoidCallback? onTap, String? tooltip}) {
    Widget capsule = Glass(
      borderRadius: BorderRadius.circular(17),
      tint: GlassTint.dark,
      child: child,
    );
    if (onTap != null) {
      capsule = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: capsule);
    }
    return tooltip == null ? capsule : Tooltip(message: tooltip, child: capsule);
  }

  Widget _errorText() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: _error == null
          ? const SizedBox(key: ValueKey('no-error'), height: 0)
          : Padding(
              key: ValueKey(_error),
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFFFB4AB),
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  shadows: [Shadow(color: Color(0x99000000), blurRadius: 6)],
                  decoration: TextDecoration.none,
                ),
              ),
            ),
    );
  }

  /// The macOS login field: a small frosted pill ("Enter Password") with
  /// the round arrow inside once something is typed, and a round "?" beside
  /// it. A wrong password shakes the field (see [build]).
  Widget _passwordPanel() {
    final hasText = _password.text.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 34),
            SizedBox(
              width: 196,
              height: 34,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.28), width: 0.8),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 13),
                    Expanded(
                      child: TextField(
                        controller: _password,
                        focusNode: _passwordFocus,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          decoration: TextDecoration.none,
                        ),
                        cursorColor: Colors.white,
                        cursorHeight: 16,
                        decoration: const InputDecoration(
                          hintText: 'Enter Password',
                          hintStyle: TextStyle(
                            color: Color(0xB3FFFFFF),
                            fontSize: 14,
                            decoration: TextDecoration.none,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onSubmitted: (_) => _tryUnlock(),
                      ),
                    ),
                    if (hasText)
                      GestureDetector(
                        onTap: () => setState(() => _obscure = !_obscure),
                        child: Tooltip(
                          message: _obscure ? 'Show password' : 'Hide password',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Icon(
                              _obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                              color: Colors.white70,
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Tooltip(
                        message: 'Unlock Misty OS',
                        child: GestureDetector(
                          onTap: _tryUnlock,
                          child: AnimatedOpacity(
                            opacity: hasText ? 1 : 0.55,
                            duration: const Duration(milliseconds: 150),
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: hasText ? 0.9 : 0.3),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.arrow_forward_rounded,
                                color: hasText ? const Color(0xFF3A3A3C) : Colors.white,
                                size: 17,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: 'Password help',
              child: GestureDetector(
                onTap: () => setState(() => _showHelp = !_showHelp),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.75), width: 1.2),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '?',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _showHelp
              ? 'Use the password you set in System Settings → Users.'
              : 'Your password is required to unlock',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 12,
            fontWeight: FontWeight.w500,
            shadows: const [Shadow(color: Color(0x80000000), blurRadius: 6)],
            decoration: TextDecoration.none,
          ),
        ),
        _errorText(),
      ],
    );
  }

  Widget _continuePanel() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _capsule(
          onTap: _tryUnlock,
          tooltip: 'Unlock Misty OS',
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Unlock',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.9),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.arrow_forward_rounded, size: 17, color: Color(0xFF3A3A3C)),
                  ),
                ],
              ),
            ),
          ),
        ),
        _errorText(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final screen = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final short = screen.height < 560;
    // The big lock-screen clock, iPhone style: as large as the screen allows.
    final clockSize = math.min(
      short ? 78.0 : 116.0,
      math.min(screen.width * 0.28, screen.height * 0.15),
    );
    final avatarSize = short ? 52.0 : 64.0;

    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // Counted from where the finger went down. On a busy phone a quick
        // swipe arrives as one or two big moves, and the default would leave
        // out the one that made it a swipe: all of it.
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (details) {
          _dragHeight = math.max(screen.height, 1.0);
          _dragStart(details);
        },
        onVerticalDragUpdate: _dragUpdate,
        onVerticalDragEnd: _dragEnd,
        onVerticalDragCancel: () =>
            _swipe.animateBack(0, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic),
        child: AnimatedBuilder(
          animation: _swipe,
          builder: (context, child) {
            final t = _swipe.value;
            // The whole lock screen lifts away and fades, revealing the
            // wallpaper and desktop behind it, like iOS.
            return Opacity(
              opacity: (1 - t * 1.15).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, -t * screen.height * 0.55),
                child: Transform.scale(scale: 1 - t * 0.04, child: child!),
              ),
            );
          },
          child: Stack(
          fit: StackFit.expand,
          children: [
            // A light scrim: the wallpaper stays bright, the text readable.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x47000000), Color(0x00000000), Color(0x00000000), Color(0x66000000)],
                  stops: [0.0, 0.38, 0.62, 1.0],
                ),
              ),
            ),
            FadeTransition(
              opacity: _fade,
              child: SlideTransition(
                position: _slide,
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final height = math.max(
                        constraints.maxHeight - keyboard,
                        short ? 300.0 : 480.0,
                      );
                      return SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: SizedBox(
                          height: height,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  children: [
                                    SizedBox(height: short ? 6 : 26),
                                    if (!short)
                                      const Padding(
                                        padding: EdgeInsets.only(bottom: 8),
                                        child: Icon(Icons.lock_rounded, color: Colors.white, size: 17),
                                      ),
                                    Text(
                                      // macOS: "Sun Nov 29" above the clock.
                                      lockDate(now),
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.95),
                                        fontSize: short ? 15 : 19,
                                        fontWeight: FontWeight.w600,
                                        shadows: const [Shadow(color: Color(0x59000000), blurRadius: 12)],
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    _GlassClock(text: lockTime(now), size: clockSize),
                                  ],
                                ),
                                Column(
                                  children: [
                                    _avatar(avatarSize),
                                    const SizedBox(height: 8),
                                    Text(
                                      widget.settings.userName,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        shadows: [Shadow(color: Color(0x80000000), blurRadius: 10)],
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    // The macOS "wrong password" shake: the
                                    // field swings left and right, dying out.
                                    AnimatedBuilder(
                                      animation: _shake,
                                      builder: (context, child) {
                                        final t = _shake.value;
                                        final offset = math.sin(t * math.pi * 8) * (1 - t) * 14;
                                        return Transform.translate(offset: Offset(offset, 0), child: child);
                                      },
                                      child: _needsPassword ? _passwordPanel() : _continuePanel(),
                                    ),
                                    if (!_needsPassword) ...[
                                      SizedBox(height: short ? 10 : 18),
                                      Text(
                                        'Swipe up to unlock',
                                        style: TextStyle(
                                          color: Colors.white.withValues(alpha: 0.75),
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          shadows: const [Shadow(color: Color(0x80000000), blurRadius: 8)],
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ],
                                    SizedBox(height: short ? 10 : 22),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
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

/// The lock-screen clock: big numerals with a frosted, glassy fill.
class _GlassClock extends StatelessWidget {
  const _GlassClock({required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w600,
      height: 1.05,
      letterSpacing: -size * 0.035,
      fontFeatures: const [FontFeature.tabularFigures()],
      decoration: TextDecoration.none,
    );
    return Stack(
      children: [
        Text(
          text,
          style: style.copyWith(
            color: Colors.black.withValues(alpha: 0.08),
            shadows: [
              Shadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: size * 0.28, offset: Offset(0, size * 0.05)),
            ],
          ),
        ),
        Text(
          text,
          style: style.copyWith(
            foreground: Paint()
              ..shader = const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFAFFFFFF), Color(0xC7E6F0FF), Color(0xE6FFFFFF)],
                stops: [0.0, 0.58, 1.0],
              ).createShader(Rect.fromLTWH(0, 0, size * 3, size * 1.1)),
          ),
        ),
      ],
    );
  }
}
