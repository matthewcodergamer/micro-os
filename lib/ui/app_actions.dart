import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../core/linux_apps.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../services/linux_runtime.dart';
import '../web/phone_keyboard.dart';

/// Whether [app] is in the Linux system. The browser edition and previews
/// have no Ubuntu to look into, so nothing is called missing there.
bool linuxAppPresent(LinuxRuntime runtime, LinuxApp app) {
  if (kIsWeb || !runtime.isReady) return true;
  try {
    if (!kLinuxApps.any((other) => isLinuxAppInstalled(other, runtime.hostPathForGuest))) return true;
    return isLinuxAppInstalled(app, runtime.hostPathForGuest);
  } catch (_) {
    return true;
  }
}

/// Parts of the desktop itself: the browser and the file manager.
bool canDeleteLinuxApp(LinuxApp app) => app.id != 'chrome' && app.id != 'files';

/// Uninstalls a Linux program after asking, in a Terminal window that shows
/// apt at work. It stays in Launchpad, faded, and installs again on a tap.
Future<void> deleteLinuxApp(BuildContext context, LinuxApp app) async {
  final scope = AppScope.of(context);
  final screen = MediaQuery.sizeOf(context);
  if (!canDeleteLinuxApp(app)) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('${app.title} is part of the Linux desktop and can’t be deleted.')),
    );
    return;
  }
  final package = aptPackageFor(app);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: MicroColors.panelSolid,
      title: Text('Delete “${app.title}”?', style: const TextStyle(color: MicroColors.text)),
      content: Text(
        'This uninstalls the program and frees its space. Your files stay. '
        'Tap it in Launchpad to install it again.',
        style: const TextStyle(color: MicroColors.subtle),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete', style: TextStyle(color: Color(0xFFFF453A))),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await scope.settings.removeFromDesktop('app:linux:${app.id}');
  scope.desktop.open(
    AppId.terminal,
    screen: screen,
    newWindow: true,
    args: <String>[
      '/bin/bash',
      '-lc',
      'echo "Deleting ${app.title}..."; apt-get remove -y $package '
          '&& echo && echo "${app.title} is deleted."; exec bash -l',
    ],
  );
}

/// The text for a new or changed name, or null when cancelled.
Future<String?> askForName(BuildContext context, String title, String initial) async {
  PhoneKeyboard.prepare();
  final controller = TextEditingController(text: initial);
  final dot = initial.lastIndexOf('.');
  // The name without its extension is selected, ready to be typed over.
  controller.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : initial.length);
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: MicroColors.panelSolid,
      title: Text(title, style: const TextStyle(color: MicroColors.text)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: const TextStyle(color: MicroColors.text),
        onSubmitted: (text) => Navigator.pop(context, text),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Save')),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  final name = value?.trim();
  if (name == null || name.isEmpty || name.contains('/') || name == '.' || name == '..') return null;
  return name;
}
