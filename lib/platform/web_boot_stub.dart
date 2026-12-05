import 'package:flutter/widgets.dart';

import '../services/linux_runtime.dart';

/// Native builds never call this: they run the real Linux runtime.
Future<LinuxRuntime> createWebRuntime() =>
    throw UnsupportedError('createWebRuntime is only available in the browser build');

/// Shows [url] inside the window (browser build only).
Widget webIframe(String url) => const SizedBox.shrink();

/// Opens [url] in a new browser tab (browser build only).
void openInNewTab(String url) {}
