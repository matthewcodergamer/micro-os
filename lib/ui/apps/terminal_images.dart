import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/image_clipboard.dart';
import '../../services/misty_show.dart';

/// The row of screenshot stacks under a terminal, like the floating
/// thumbnails macOS shows after a screenshot. Each `misty-show` call (a
/// browser screenshot from OpenCode, a CI page, `imgcat`) becomes one stack;
/// tap a stack to look through the pictures full screen.
class ScreenshotTray extends StatefulWidget {
  const ScreenshotTray({
    super.key,
    required this.batches,
    required this.light,
    required this.onOpen,
    required this.onClear,
  });

  final List<ShownImages> batches;
  final bool light;
  final ValueChanged<ShownImages> onOpen;
  final VoidCallback onClear;

  static const double height = 98;

  @override
  State<ScreenshotTray> createState() => _ScreenshotTrayState();
}

class _ScreenshotTrayState extends State<ScreenshotTray> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _revealNewest();
  }

  @override
  void didUpdateWidget(covariant ScreenshotTray oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.batches.length != oldWidget.batches.length ||
        (widget.batches.isNotEmpty &&
            oldWidget.batches.isNotEmpty &&
            widget.batches.last.id != oldWidget.batches.last.id)) {
      _revealNewest();
    }
  }

  /// New pictures arrive at the end; slide them into view.
  void _revealNewest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = widget.light;
    final count = widget.batches.fold<int>(0, (sum, b) => sum + b.images.length);
    return Container(
      height: ScreenshotTray.height,
      decoration: BoxDecoration(
        color: light ? const Color(0xFFF2F2F5) : const Color(0xFF17171A),
        border: Border(
          top: BorderSide(
            color: light ? const Color(0x1F000000) : Colors.white.withValues(alpha: 0.08),
            width: 0.7,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(10, 9, 4, 6),
              itemCount: widget.batches.length,
              itemBuilder: (context, i) {
                final batch = widget.batches[i];
                return _BatchStack(
                  key: ValueKey<String>(batch.id),
                  batch: batch,
                  light: light,
                  onTap: () => widget.onOpen(batch),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8, left: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _TrayButton(
                  icon: CupertinoIcons.xmark,
                  tooltip: 'Clear (copies stay in ~/Pictures/Screenshots)',
                  light: light,
                  onTap: widget.onClear,
                ),
                const SizedBox(height: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    color: light ? const Color(0x99000000) : Colors.white54,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TrayButton extends StatelessWidget {
  const _TrayButton({
    required this.icon,
    required this.tooltip,
    required this.light,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool light;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: light ? const Color(0x14000000) : Colors.white.withValues(alpha: 0.1),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          canRequestFocus: false,
          onTap: onTap,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(icon, size: 16, color: light ? const Color(0xB3000000) : Colors.white70),
          ),
        ),
      ),
    );
  }
}

/// One `misty-show` call drawn as a little fanned stack of photos.
class _BatchStack extends StatefulWidget {
  const _BatchStack({
    super.key,
    required this.batch,
    required this.light,
    required this.onTap,
  });

  final ShownImages batch;
  final bool light;
  final VoidCallback onTap;

  @override
  State<_BatchStack> createState() => _BatchStackState();
}

class _BatchStackState extends State<_BatchStack> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final images = widget.batch.images;
    final back = images.length > 1 ? images.sublist(1, math.min(3, images.length)) : const <ShownImage>[];
    // Fresh stacks pop in, like the macOS screenshot thumbnail.
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0).toDouble(),
        child: Transform.scale(scale: 0.7 + 0.3 * t, child: child),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.94 : 1,
          duration: const Duration(milliseconds: 110),
          child: SizedBox(
            width: 96,
            child: Column(
              children: [
                SizedBox(
                  width: 86,
                  height: 60,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      for (var i = back.length - 1; i >= 0; i--)
                        Transform.translate(
                          offset: Offset(i == 0 ? 6 : -6, -3.0 - i),
                          child: Transform.rotate(
                            angle: i == 0 ? 0.07 : -0.08,
                            child: _Thumb(image: back[i], width: 70, height: 50),
                          ),
                        ),
                      _Thumb(image: images.first, width: 76, height: 54),
                      if (images.length > 1)
                        Positioned(
                          top: -4,
                          right: -1,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0A84FF),
                              borderRadius: BorderRadius.circular(10),
                              boxShadow: const [
                                BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 1)),
                              ],
                            ),
                            child: Text(
                              '${images.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.batch.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.light ? const Color(0xCC000000) : Colors.white70,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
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

/// A photo with a white border and a soft shadow, decoded small.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.image, required this.width, required this.height});

  final ShownImage image;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF2C2C2E),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white, width: 1.6),
        boxShadow: const [
          BoxShadow(color: Color(0x59000000), blurRadius: 7, offset: Offset(0, 2)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4.4),
        child: Image.file(
          File(image.hostPath),
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: (width * dpr).round(),
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) => const Center(
            child: Icon(Icons.broken_image_outlined, size: 18, color: Colors.white38),
          ),
        ),
      ),
    );
  }
}

/// Full-screen viewer: swipe between pictures, pinch or double-tap to zoom,
/// swipe down to close. Save to Phone puts a copy in Photos.
Future<void> showScreenshotViewer(
  BuildContext context, {
  required List<ShownImage> images,
  required MistyShowService service,
  int initialIndex = 0,
}) {
  if (images.isEmpty) return Future<void>.value();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Screenshots',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => _ScreenshotViewer(
      images: images,
      service: service,
      initialIndex: initialIndex.clamp(0, images.length - 1).toInt(),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _ScreenshotViewer extends StatefulWidget {
  const _ScreenshotViewer({
    required this.images,
    required this.service,
    required this.initialIndex,
  });

  final List<ShownImage> images;
  final MistyShowService service;
  final int initialIndex;

  @override
  State<_ScreenshotViewer> createState() => _ScreenshotViewerState();
}

class _ScreenshotViewerState extends State<_ScreenshotViewer> {
  late final PageController _pages = PageController(initialPage: widget.initialIndex);
  late final ScrollController _strip = ScrollController();
  late int _index = widget.initialIndex;
  bool _zoomed = false;
  bool _chrome = true;
  double _dragY = 0;
  bool _saving = false;
  String? _toast;
  Timer? _toastTimer;

  static const double _stripThumb = 44;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerStrip(animate: false));
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _pages.dispose();
    _strip.dispose();
    super.dispose();
  }

  /// Feedback inside the viewer (a SnackBar would sit underneath it).
  void _say(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  ShownImage get _current => widget.images[_index];

  void _centerStrip({bool animate = true}) {
    if (!_strip.hasClients) return;
    final viewport = _strip.position.viewportDimension;
    final target = (_index * (_stripThumb + 6) - viewport / 2 + _stripThumb / 2)
        .clamp(0.0, _strip.position.maxScrollExtent)
        .toDouble();
    if (animate) {
      _strip.animateTo(target, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    } else {
      _strip.jumpTo(target);
    }
  }

  void _close() => Navigator.of(context).maybePop();

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final path = await widget.service.saveToPhone(_current);
      HapticFeedback.mediumImpact();
      if (mounted) _say('Saved to ${path.replaceFirst('/storage/emulated/0/', '')}');
    } catch (error) {
      if (mounted) _say('Couldn\'t save. Allow Misty OS to manage all files in Android Settings.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copyPath() async {
    await Clipboard.setData(ClipboardData(text: _current.guestPath));
    HapticFeedback.selectionClick();
    if (mounted) _say('Copied ${_current.guestPath}');
  }

  Future<void> _copyImage() async {
    HapticFeedback.selectionClick();
    final copied = await ImageClipboard.copyFile(_current.hostPath);
    if (mounted) {
      _say(copied
          ? 'Image copied — paste it into any app'
          : 'Couldn’t copy the image');
    }
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.images;
    final fade = (1 - (_dragY.abs() / 420)).clamp(0.0, 1.0).toDouble();
    return Material(
      color: Colors.black.withValues(alpha: fade),
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onVerticalDragUpdate: _zoomed
                  ? null
                  : (details) => setState(() => _dragY += details.delta.dy),
              onVerticalDragEnd: _zoomed
                  ? null
                  : (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (_dragY.abs() > 130 || velocity.abs() > 900) {
                        _close();
                      } else {
                        setState(() => _dragY = 0);
                      }
                    },
              child: Transform.translate(
                offset: Offset(0, _dragY),
                child: PageView.builder(
                  controller: _pages,
                  physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                  itemCount: images.length,
                  onPageChanged: (i) {
                    setState(() {
                      _index = i;
                      _zoomed = false;
                    });
                    _centerStrip();
                  },
                  itemBuilder: (context, i) => _ZoomablePicture(
                    key: ValueKey<String>(images[i].hostPath),
                    image: images[i],
                    onZoomChanged: (zoomed) {
                      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                    },
                    onTap: () => setState(() => _chrome = !_chrome),
                  ),
                ),
              ),
            ),
          ),
          // Top bar: close, position, name.
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            left: 0,
            right: 0,
            top: _chrome && _dragY == 0 ? 0 : -120,
            child: _Bar(
              top: true,
              child: Row(
                children: [
                  _RoundIcon(icon: CupertinoIcons.xmark, label: 'Close', onTap: _close),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          images.length == 1 ? 'Screenshot' : '${_index + 1} of ${images.length}',
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          _current.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white60, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Bottom bar: film strip and actions.
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            left: 0,
            right: 0,
            bottom: _chrome && _dragY == 0 ? 0 : -200,
            child: _Bar(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (images.length > 1)
                    SizedBox(
                      height: _stripThumb + 8,
                      child: ListView.separated(
                        controller: _strip,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: images.length,
                        separatorBuilder: (context, i) => const SizedBox(width: 6),
                        itemBuilder: (context, i) {
                          final selected = i == _index;
                          return GestureDetector(
                            onTap: () => _pages.animateToPage(
                              i,
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                            ),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: _stripThumb,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: selected ? Colors.white : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: Opacity(
                                  opacity: selected ? 1 : 0.6,
                                  child: Image.file(
                                    File(images[i].hostPath),
                                    fit: BoxFit.cover,
                                    alignment: Alignment.topCenter,
                                    cacheWidth: (_stripThumb * MediaQuery.devicePixelRatioOf(context)).round(),
                                    errorBuilder: (context, error, stack) => const ColoredBox(color: Color(0xFF2C2C2E)),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  if (images.length > 1) const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _Action(
                        icon: _saving ? CupertinoIcons.hourglass : CupertinoIcons.arrow_down_to_line,
                        label: 'Save to Phone',
                        onTap: _save,
                      ),
                      _Action(icon: CupertinoIcons.doc_on_doc, label: 'Copy Image', onTap: _copyImage),
                      _Action(icon: CupertinoIcons.link, label: 'Copy Path', onTap: _copyPath),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 170,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _toast == null ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xE62C2C2E),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
                    ),
                    child: Text(
                      _toast ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A frosted strip at the top or bottom of the viewer.
class _Bar extends StatelessWidget {
  const _Bar({required this.top, required this.child});

  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: const [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        top: top,
        bottom: !top,
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, top ? 8 : 18, 14, top ? 22 : 10),
          child: child,
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.white.withValues(alpha: 0.16),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 38, height: 38, child: Icon(icon, color: Colors.white, size: 20)),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 24),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

/// One picture: pinch to zoom, double-tap to zoom in at that spot and back.
class _ZoomablePicture extends StatefulWidget {
  const _ZoomablePicture({
    super.key,
    required this.image,
    required this.onZoomChanged,
    required this.onTap,
  });

  final ShownImage image;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback onTap;

  @override
  State<_ZoomablePicture> createState() => _ZoomablePictureState();
}

class _ZoomablePictureState extends State<_ZoomablePicture> with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _zoomAnimation;
  Offset _doubleTapAt = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
    _animation.addListener(() {
      final value = _zoomAnimation?.value;
      if (value != null) _transform.value = value;
    });
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransform);
    _transform.dispose();
    _animation.dispose();
    super.dispose();
  }

  void _onTransform() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    widget.onZoomChanged(zoomed);
  }

  void _toggleZoom() {
    final Matrix4 target;
    if (_zoomed) {
      target = Matrix4.identity();
    } else {
      // Scale about the tapped point: x' = s·x + (1 - s)·tap.
      const scale = 2.6;
      final at = _doubleTapAt;
      target = Matrix4.identity()
        ..setEntry(0, 0, scale)
        ..setEntry(1, 1, scale)
        ..setEntry(0, 3, -at.dx * (scale - 1))
        ..setEntry(1, 3, -at.dy * (scale - 1));
    }
    _zoomAnimation = Matrix4Tween(begin: _transform.value, end: target)
        .animate(CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic));
    _animation.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 6,
        panEnabled: _zoomed,
        clipBehavior: Clip.none,
        child: SizedBox.expand(
          child: Image.file(
            File(widget.image.hostPath),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            // Big enough to stay sharp when zoomed, small enough for 4 GB phones.
            cacheWidth: math.min(4096, (size.width * dpr * 2.2).round()),
            errorBuilder: (context, error, stack) => const Center(
              child: Text("This picture can't be opened.", style: TextStyle(color: Colors.white54)),
            ),
          ),
        ),
      ),
    );
  }
}
