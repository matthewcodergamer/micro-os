import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../app_scope.dart';

/// One row of a [showMacMenu] menu.
class MacMenuItem<T> {
  const MacMenuItem(
    this.label,
    this.value, {
    this.icon,
    this.enabled = true,
    this.destructive = false,
    this.checked,
  }) : divider = false;

  const MacMenuItem.divider()
      : label = '',
        value = null,
        icon = null,
        enabled = false,
        destructive = false,
        checked = null,
        divider = true;

  final String label;
  final T? value;
  final IconData? icon;
  final bool enabled;
  final bool destructive;

  /// Non-null shows a check mark column, as macOS menus with a choice do.
  final bool? checked;
  final bool divider;
}

/// A macOS context menu at [position] (global). Rows are compact under a
/// mouse pointer and finger-sized under a finger.
Future<T?> showMacMenu<T>(
  BuildContext context,
  Offset position,
  List<MacMenuItem<T>> items, {
  String? title,
}) {
  final mouse = AppScope.of(context).settings.cursorMode;
  final height = mouse ? 28.0 : 42.0;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final hasIcons = items.any((item) => item.icon != null);
  final hasChecks = items.any((item) => item.checked != null);
  return showMenu<T>(
    context: context,
    constraints: BoxConstraints(minWidth: mouse ? 190 : 230, maxWidth: 320),
    menuPadding: const EdgeInsets.symmetric(vertical: 5),
    position: RelativeRect.fromRect(
      Rect.fromCenter(center: overlay.globalToLocal(position), width: 1, height: 1),
      Offset.zero & overlay.size,
    ),
    items: <PopupMenuEntry<T>>[
      if (title != null)
        PopupMenuItem<T>(
          enabled: false,
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0x8CEBEBF5), fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
      for (final item in items)
        if (item.divider)
          const PopupMenuDivider(height: 9)
        else
          PopupMenuItem<T>(
            value: item.value,
            enabled: item.enabled,
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Builder(
              builder: (context) {
                final ink = !item.enabled
                    ? const Color(0x4DEBEBF5)
                    : item.destructive
                        ? const Color(0xFFFF6961)
                        : Colors.white;
                return Row(
                  children: [
                    if (hasChecks)
                      SizedBox(
                        width: 20,
                        child: item.checked == true ? Icon(CupertinoIcons.checkmark_alt, size: 14, color: ink) : null,
                      ),
                    if (hasIcons)
                      SizedBox(
                        width: 26,
                        child: item.icon == null
                            ? null
                            : Align(alignment: Alignment.centerLeft, child: Icon(item.icon, size: 16, color: ink)),
                      ),
                    Expanded(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: ink, fontSize: mouse ? 13 : 14.5),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
    ],
  );
}
