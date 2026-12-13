import 'package:flutter/material.dart';

import '../core/linux_apps.dart';
import '../core/theme.dart';
import '../models/window_state.dart';
import '../platform/web_boot.dart';
import '../ui/mac_icons.dart';

/// Shown in the browser edition for apps that need Misty's Ubuntu (the coding
/// agents, the Linux desktop and Linux programs). Honest, not a fake launch.
class LinuxOnlyApp extends StatelessWidget {
  const LinuxOnlyApp({super.key, this.app, this.linuxApp});

  final AppId? app;
  final LinuxApp? linuxApp;

  @override
  Widget build(BuildContext context) {
    // OpenCode and Claude Code need a real Linux process, not the browser
    // edition's simulated WebShellPty. The browser edition therefore opens
    // the x86-64 guest VM (CPU + Linux kernel + userspace execute locally in
    // the browser) instead of rendering a fake agent terminal.
    if (app == AppId.opencode || app == AppId.claude) {
      final isOpenCode = app == AppId.opencode;
      final agent = isOpenCode ? 'OpenCode' : 'Claude Code';
      final commands = isOpenCode
          ? 'apk update && apk add bash curl tar git\n'
              'curl -fsSL https://opencode.ai/v2/install | bash\n'
              'export PATH="\$HOME/.opencode/bin:\$HOME/.local/bin:\$PATH"\n'
              'opencode'
          : 'apk update && apk add bash curl libgcc libstdc++ ripgrep git\n'
              'curl -fsSL https://claude.ai/install.sh | bash\n'
              'mkdir -p ~/.claude\n'
              'printf \'{"env":{"USE_BUILTIN_RIPGREP":"0"}}\n\' > ~/.claude/settings.json\n'
              'export PATH="\$HOME/.local/bin:\$PATH"\n'
              'claude';
      return Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: MicroColors.windowBody,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$agent · browser-local x86-64 Linux',
                  style: const TextStyle(color: MicroColors.text, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'This opens a real Alpine Linux guest. Sign in to Alpine as root (no password), '
                  'then paste the commands below into its terminal. The guest runs on this device; '
                  'its files are separate from Misty Files and your phone storage.',
                  style: TextStyle(color: MicroColors.subtle, fontSize: 12, height: 1.35),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  commands,
                  style: const TextStyle(color: MicroColors.text, fontSize: 11, fontFamily: 'monospace'),
                ),
                const SizedBox(height: 4),
                const Text(
                  'The guest has outbound internet through a public WebSocket Ethernet relay. '
                  'Its 1 GB RAM setting is experimental on phones; close other tabs if the browser reloads.',
                  style: TextStyle(color: MicroColors.subtle, fontSize: 11, height: 1.3),
                ),
              ],
            ),
          ),
          // The VM reserves a large block of memory as soon as it loads, so
          // it starts only when asked: opening the app must never be what
          // makes Safari reload the tab.
          const Expanded(child: _StartOnTap()),
        ],
      );
    }
    final title = linuxApp?.title ?? app?.title ?? 'This app';
    final Widget icon = linuxApp != null
        ? LinuxAppIcon(app: linuxApp!, size: 72)
        : (app != null ? MacAppIcon(app: app!, size: 72) : const Icon(Icons.terminal_rounded, size: 64));
    return ColoredBox(
      color: MicroColors.windowBody,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(height: 18),
                Text(
                  '$title runs in the Android app',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: MicroColors.text, fontSize: 17, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'It needs Misty\'s Ubuntu, which a browser tab cannot run. '
                  'Finder, Notes, Terminal, Calculator, Settings and Browser work here, '
                  'and your files are saved in this browser.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: MicroColors.subtle, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The browser edition's Browser: pages open inside the window when the site
/// allows it, and any page can be opened in a new tab (many sites, such as
/// banks and most social networks, refuse to be shown inside another page).
class WebBrowserApp extends StatefulWidget {
  const WebBrowserApp({super.key, this.initialUrl});

  final String? initialUrl;

  /// Turns what was typed into a URL: a web address, or a search.
  static String urlFor(String input) {
    final text = input.trim();
    if (text.isEmpty) return '';
    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(text);
    if (hasScheme) return text;
    final looksLikeHost = !text.contains(' ') && RegExp(r'^[^/\s]+\.[a-zA-Z]{2,}(/.*)?$').hasMatch(text);
    if (looksLikeHost || text.startsWith('localhost')) return 'https://$text';
    // igu=1 is Google's embeddable search page.
    return 'https://www.google.com/search?igu=1&q=${Uri.encodeQueryComponent(text)}';
  }

  @override
  State<WebBrowserApp> createState() => _WebBrowserAppState();
}

class _Bookmark {
  const _Bookmark(this.title, this.url, this.color, this.letter);
  final String title;
  final String url;
  final Color color;
  final String letter;
}

const List<_Bookmark> _bookmarks = <_Bookmark>[
  _Bookmark('Google', 'https://www.google.com/webhp?igu=1', Color(0xFF4285F4), 'G'),
  _Bookmark('Wikipedia', 'https://en.m.wikipedia.org/', Color(0xFF3A3A3C), 'W'),
  _Bookmark('GitHub', 'https://github.com/matthewcodergamer/micro-os', Color(0xFF24292F), 'GH'),
  _Bookmark('OpenStreetMap', 'https://www.openstreetmap.org/export/embed.html', Color(0xFF7EBC6F), 'M'),
  _Bookmark('YouTube', 'https://www.youtube.com/', Color(0xFFFF0033), 'Y'),
  _Bookmark('Hacker News', 'https://news.ycombinator.com/', Color(0xFFFF6600), 'Y'),
];

class _WebBrowserAppState extends State<WebBrowserApp> {
  final TextEditingController _address = TextEditingController();
  final FocusNode _focus = FocusNode();
  final List<String> _history = <String>[];
  int _at = -1;

  String? get _current => _at >= 0 ? _history[_at] : null;

  @override
  void initState() {
    super.initState();
    final start = widget.initialUrl;
    if (start != null && start.isNotEmpty) _go(start);
  }

  @override
  void dispose() {
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go(String input) {
    final url = WebBrowserApp.urlFor(input);
    if (url.isEmpty) return;
    setState(() {
      if (_at < _history.length - 1) _history.removeRange(_at + 1, _history.length);
      _history.add(url);
      _at = _history.length - 1;
      _address.text = url;
    });
    _focus.unfocus();
  }

  void _step(int delta) {
    final next = _at + delta;
    if (next < -1 || next >= _history.length) return;
    setState(() {
      _at = next;
      _address.text = _current ?? '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return ColoredBox(
      color: const Color(0xFFF5F5F7),
      child: Column(
        children: [
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: const BoxDecoration(
              color: Color(0xFFF7F7F7),
              border: Border(bottom: BorderSide(color: LightChrome.hairline, width: 0.5)),
            ),
            child: Row(
              children: [
                _ToolbarButton(icon: Icons.chevron_left_rounded, enabled: _at >= 0, onTap: () => _step(-1)),
                _ToolbarButton(
                  icon: Icons.chevron_right_rounded,
                  enabled: _at < _history.length - 1,
                  onTap: () => _step(1),
                ),
                Expanded(
                  child: Container(
                    height: 34,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0x14000000),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.search_rounded, size: 16, color: LightChrome.secondaryLabel),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _address,
                            focusNode: _focus,
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.go,
                            autocorrect: false,
                            onSubmitted: _go,
                            style: const TextStyle(color: LightChrome.label, fontSize: 15),
                            decoration: const InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              hintText: 'Search or enter website',
                              hintStyle: TextStyle(color: LightChrome.secondaryLabel, fontSize: 15),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _ToolbarButton(
                  icon: Icons.open_in_new_rounded,
                  enabled: current != null,
                  tooltip: 'Open in a new tab',
                  onTap: () => openInNewTab(current!),
                ),
              ],
            ),
          ),
          Expanded(child: current == null ? _startPage() : webIframe(current)),
          if (current != null)
            Container(
              width: double.infinity,
              color: const Color(0xFFF7F7F7),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: const Text(
                'Blank page? That site does not allow being shown inside another page: tap ↗ to open it in a new tab.',
                style: TextStyle(color: LightChrome.secondaryLabel, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _startPage() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      children: [
        const Text('Favourites',
            style: TextStyle(color: LightChrome.label, fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 18,
          runSpacing: 18,
          children: [
            for (final b in _bookmarks)
              GestureDetector(
                onTap: () => _go(b.url),
                child: SizedBox(
                  width: 72,
                  child: Column(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: b.color, borderRadius: BorderRadius.circular(14)),
                        child: Text(b.letter,
                            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 6),
                      Text(b.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: LightChrome.label, fontSize: 11)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({required this.icon, required this.enabled, required this.onTap, this.tooltip});

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 24),
      color: LightChrome.tint,
      disabledColor: const Color(0x55007AFF),
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      padding: EdgeInsets.zero,
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _StartOnTap extends StatefulWidget {
  const _StartOnTap();

  @override
  State<_StartOnTap> createState() => _StartOnTapState();
}

class _StartOnTapState extends State<_StartOnTap> {
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    if (_started) {
      return webIframe(
        'https://portlandhodl.github.io/v86_64/?profile=alpine-virt&m=1024&relay_url=wss%3A%2F%2Frelay.widgetry.org%2F',
      );
    }
    return ColoredBox(
      color: MicroColors.windowBody,
      child: Center(
        child: FilledButton.icon(
          onPressed: () => setState(() => _started = true),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start Linux x86-64'),
        ),
      ),
    );
  }
}
