import 'dart:async';
import 'dart:math' as math;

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
  bool _revealed = false;
  Timer? _clockTimer;

  late final AnimationController _entrance;
  late final AnimationController _shake;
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
    _fade = CurvedAnimation(parent: _entrance, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.035),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entrance, curve: Curves.easeOutCubic));
    _entrance.forward();

    // A password-less system skips the second stage entirely.
    _revealed = !_needsPassword;

    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _entrance.dispose();
    _shake.dispose();
    _passwordFocus.dispose();
    _password.dispose();
    super.dispose();
  }

  void _reveal() {
    if (_revealed) return;
    setState(() {
      _revealed = true;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _passwordFocus.requestFocus();
    });
  }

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
      borderRadius: BorderRadius.circular(24),
      tint: GlassTint.dark,
      child: child,
    );
    if (onTap != null) {
      capsule = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: capsule);
    }
    return tooltip == null ? capsule : Tooltip(message: tooltip, child: capsule);
  }

  Widget _revealHint() {
    return _capsule(
      onTap: _reveal,
      tooltip: 'Enter password',
      child: const SizedBox(
        height: 44,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_open_rounded, size: 17, color: Colors.white),
              SizedBox(width: 8),
              Text(
                'Enter Password',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );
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

  Widget _passwordPanel() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 290),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _capsule(
            child: SizedBox(
              height: 46,
              child: Row(
                children: [
                  const SizedBox(width: 18),
                  Expanded(
                    child: TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: _obscure,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        decoration: TextDecoration.none,
                      ),
                      cursorColor: Colors.white,
                      decoration: const InputDecoration(
                        hintText: 'Password',
                        hintStyle: TextStyle(color: Colors.white60, decoration: TextDecoration.none),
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
                  IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                      color: Colors.white70,
                      size: 19,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: Tooltip(
                      message: 'Unlock Misty OS',
                      child: GestureDetector(
                        onTap: _tryUnlock,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _errorText(),
        ],
      ),
    );
  }

  Widget _continuePanel() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _capsule(
          onTap: _tryUnlock,
          tooltip: 'Unlock Misty OS',
          child: const SizedBox(
            height: 46,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 26),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Unlock',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white),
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
    final avatarSize = short ? 58.0 : 72.0;

    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -300) _swipeUp();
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
                                      longDate(now),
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
                                    AnimatedBuilder(
                                      animation: _shake,
                                      builder: (context, child) {
                                        final progress = _shake.value;
                                        final offset = math.sin(progress * math.pi * 10) * (1 - progress) * 8;
                                        return Transform.translate(offset: Offset(offset, 0), child: child);
                                      },
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _avatar(avatarSize),
                                          const SizedBox(height: 10),
                                          Text(
                                            widget.settings.userName,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 17,
                                              fontWeight: FontWeight.w600,
                                              shadows: [Shadow(color: Color(0x80000000), blurRadius: 10)],
                                              decoration: TextDecoration.none,
                                            ),
                                          ),
                                          const SizedBox(height: 16),
                                          if (!_needsPassword)
                                            _continuePanel()
                                          else
                                            AnimatedSize(
                                              duration: const Duration(milliseconds: 300),
                                              curve: Curves.easeOutCubic,
                                              alignment: Alignment.topCenter,
                                              child: AnimatedSwitcher(
                                                duration: const Duration(milliseconds: 200),
                                                child: _revealed ? _passwordPanel() : _revealHint(),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(height: short ? 12 : 26),
                                    Text(
                                      _needsPassword && _revealed ? 'Misty OS' : 'Swipe up to unlock',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.75),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        shadows: const [Shadow(color: Color(0x80000000), blurRadius: 8)],
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    SizedBox(height: short ? 8 : 14),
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
