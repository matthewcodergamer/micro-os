import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../glass.dart';
import '../window_frame.dart' show WindowChrome;

/// The pieces iPhone apps share on a phone: round glass buttons at the top
/// and a search capsule under the large title.
const Color kPhoneGroup = Color(0xFF1C1C1E);
const Color _secondary = Color(0x99EBEBF5);

/// One round button of a [BarPill].
class BarButton extends StatelessWidget {
  const BarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 19,
    this.color = Colors.white,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 40,
          child: Icon(icon, size: size, color: onTap == null ? const Color(0x4DEBEBF5) : color),
        ),
      ),
    );
  }
}

/// A round dark-glass button, or several in one capsule.
class BarPill extends StatelessWidget {
  const BarPill({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: kPhoneGroup, borderRadius: BorderRadius.circular(20)),
      child: CustomPaint(
        foregroundPainter: GlassRimPainter(BorderRadius.circular(20), strength: 0.6),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

/// The bar at the top of a phone app: the window's lights, then round
/// buttons on either side of an optional title.
class PhoneBar extends StatelessWidget {
  const PhoneBar({super.key, required this.chrome, this.leading, this.title, this.trailing = const <Widget>[]});

  final WindowChrome chrome;
  final Widget? leading;
  final String? title;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    return SizedBox(
      height: 58,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(child: chrome.handle(const SizedBox.expand())),
          if (title != null)
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 134),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 12),
            child: Row(
              children: [
                chrome.lights,
                const SizedBox(width: 6),
                ?leading,
                const Spacer(),
                for (final item in trailing) ...[const SizedBox(width: 8), item],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The search capsule of an iPhone app.
class PhoneSearchField extends StatelessWidget {
  const PhoneSearchField({super.key, required this.controller, required this.onChanged, this.cursorColor});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final Color? cursorColor;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none);
    return SizedBox(
      height: 44,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: const TextStyle(color: Colors.white, fontSize: 17),
        cursorColor: cursorColor ?? const Color(0xFF0A84FF),
        textAlignVertical: TextAlignVertical.center,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: const TextStyle(color: _secondary, fontSize: 17),
          prefixIcon: const Icon(CupertinoIcons.search, size: 20, color: Color(0xCCEBEBF5)),
          prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 44),
          suffixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 44),
          suffixIcon: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => controller.text.isEmpty
                ? const SizedBox.shrink()
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      controller.clear();
                      onChanged('');
                    },
                    child: const Icon(CupertinoIcons.xmark_circle_fill, size: 17, color: _secondary),
                  ),
          ),
          isDense: true,
          isCollapsed: true,
          contentPadding: EdgeInsets.zero,
          filled: true,
          fillColor: kPhoneGroup,
          border: border,
          enabledBorder: border,
          focusedBorder: border,
        ),
      ),
    );
  }
}
