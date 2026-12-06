import 'package:flutter/widgets.dart';

import '../services/linux_runtime.dart';

/// Native builds never call this: they run the real Linux runtime.
Future<LinuxRuntime> createWebRuntime() =>
    throw UnsupportedError('createWebRuntime is only available in the browser build');

/// Shows [url] inside the window (browser build only).
Widget webIframe(String url) => const SizedBox.shrink();

/// Opens [url] in a new browser tab (browser build only).
void openInNewTab(String url) {}

/// Calls [open] with the app named in `#open=<app>` whenever the page's hash
/// changes (browser build only).
void onOpenLink(void Function(String app) open) {}
