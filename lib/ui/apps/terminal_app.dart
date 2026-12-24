import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../core/macos_design.dart';
import '../../core/opencode_themes.dart';
import '../../core/terminal_profiles.dart';
import '../../core/terminal_paste.dart';
import '../../core/theme.dart';
import '../../platform/pty.dart';
import '../../services/image_clipboard.dart';
import '../../services/linux_runtime.dart';
import '../../services/misty_show.dart';
import '../../services/reference_images.dart';
import '../../services/settings_store.dart';
import '../../web/linux_vm.dart';
import '../drag_payload.dart';
import 'agent_composer.dart';
import 'terminal_images.dart';
import 'terminal_touch.dart';

/// Opens tabs in a [TerminalTabsApp] from outside (a command with its own
/// title).
class TerminalTabsController extends ChangeNotifier {
  final List<({String title, List<String>? argv})> _pending =
      <({String title, List<String>? argv})>[];
  int _tabCount = 0;

  /// Number of open tabs (updated by the attached [TerminalTabsApp]).
  int get tabCount => _tabCount;

  void openTab({required String title, List<String>? argv}) {
    _pending.add((title: title, argv: argv));
    notifyListeners();
  }

  List<({String title, List<String>? argv})> _take() {
    final taken = List<({String title, List<String>? argv})>.of(_pending);
    _pending.clear();
    return taken;
  }

  void _setTabCount(int count) {
    if (_tabCount == count) return;
    _tabCount = count;
    // Deferred: the count changes while the tab strip is building.
    WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
  }
}

/// Multi-terminal workspace with a Terminal.app style tab strip.
class TerminalTabsApp extends StatefulWidget {
  const TerminalTabsApp({
    super.key,
    required this.runtime,
    this.argv,
    required this.settings,
    this.onTitle,
    this.controller,
    this.keepOneTab = true,
    this.emptyBuilder,
    this.tabTitle = 'bash',
    this.hideSingleTab = false,
    this.keysOnlyWithKeyboard = false,
    this.openCodeCanvas = false,
    this.composer,
  });

  final LinuxRuntime runtime;
  final List<String>? argv;
  final SettingsStore settings;
  final ValueChanged<String>? onTitle;

  /// Lets the host open tabs with their own command and title.
  final TerminalTabsController? controller;

  /// When true the last tab is replaced by a fresh shell instead of closing.
  final bool keepOneTab;

  /// Shown when [keepOneTab] is false and every tab has been closed.
  final WidgetBuilder? emptyBuilder;

  /// Title of tabs opened without an explicit title.
  final String tabTitle;

  /// Hide the tab bar while only one tab is open, like Terminal.app. A
  /// "New Tab" key in the accessory row still opens more.
  final bool hideSingleTab;

  /// Desktop experience: show the accessory key row only while the on-screen
  /// keyboard is up, so the window is plain Terminal.app otherwise. Right-
  /// click still offers New Tab, Copy and Paste.
  final bool keysOnlyWithKeyboard;

  /// The agent's name, to write to it in the phone's own text field under the
  /// Terminal (see [AgentComposer]) and not letter by letter in the Terminal.
  final String? composer;

  /// OpenCode's own window: the canvas around the TUI takes the OpenCode
  /// theme's background (and reports it to OpenCode), so the app fills the
  /// window edge to edge instead of sitting in a differently coloured frame.
  final bool openCodeCanvas;

  @override
  State<TerminalTabsApp> createState() => _TerminalTabsAppState();
}

class _TerminalTabsAppState extends State<TerminalTabsApp> {
  final List<_Tab> _tabs = [];
  int _active = 0;
  final Set<int> _activePointers = <int>{};
  Timer? _selectionMenuTimer;
  late final MistyShowService _show = MistyShowService.forRuntime(widget.runtime);
  StreamSubscription<ShownImages>? _showSub;
  static int _serial = 0;

  @override
  void initState() {
    super.initState();
    _show.attach();
    _showSub = _show.batches.listen(_onShown);
    widget.controller?.addListener(_openRequestedTabs);
    if (widget.keepOneTab) _addTab();
    _openRequestedTabs();
  }

  @override
  void didUpdateWidget(covariant TerminalTabsApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_openRequestedTabs);
      widget.controller?.addListener(_openRequestedTabs);
    }
  }

  void _openRequestedTabs() {
    final controller = widget.controller;
    if (controller == null) return;
    for (final request in controller._take()) {
      _addTab(argv: request.argv, title: request.title);
    }
  }

  void _addTab({List<String>? argv, String? title}) {
    final terminal = Terminal(maxLines: 3000);
    final controller = TerminalController();
    final profile = profileById(widget.settings.terminalProfile);
    final openCode = resolveOpenCodeTheme(
      widget.settings.openCodeTheme,
      profile,
    );
    final id = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${++_serial}';
    final tuiConfig = _writeOpenCodeTuiConfig(openCode.name);
    Pty? pty;
    late final _Tab tab;

    if (widget.runtime.isReady) {
      try {
        pty = widget.runtime.startShell(
          argv: argv ?? widget.argv,
          extraEnv: <String, String>{
            // misty-show (and OpenCode's screenshot plugin) tag pictures with
            // this, so they appear under the tab that asked for them.
            'MISTY_TERM_ID': id,
            // OpenCode 1.19 reads its theme and scrolling from tui.json; this
            // file overrides the global one with the theme chosen in Settings.
            if (tuiConfig != null) 'OPENCODE_TUI_CONFIG': tuiConfig,
            // Older OpenCode builds read this inline config instead.
            'OPENCODE_CLI_CONFIG_CONTENT': jsonEncode(<String, Object>{
              'theme': <String, String>{
                'name': openCode.name,
                'mode': openCode.mode,
              },
              'highlights': false,
            }),
          },
        );
        // Decode byte chunks incrementally, retaining partial UTF-8 sequences.
        pty.output
            .map<List<int>>((chunk) => chunk)
            .transform(utf8.decoder)
            .listen((text) => terminal.write(text));
        terminal.onOutput = (data) => _sendTerminalInput(tab, data);
        // The shell should see one stable window size after the keyboard and
        // window animation settle, not a SIGWINCH storm on every layout frame.
        terminal.onResize = (w, h, pw, ph) {
          tab.scheduleResize(h, w);
          tab.columns = w;
          tab.rows = h;
          _announceTitle();
        };
      } catch (_) {}
    }

    tab = _Tab(
      id: id,
      terminal: terminal,
      controller: controller,
      pty: pty,
      title: title ?? widget.tabTitle,
    );
    // TUIs ask the terminal for its colours (OSC 10/11) to pick their light
    // or dark palette; answer with what this window really shows.
    terminal.onPrivateOSC = (code, args) {
      if (code == '52') {
        _copyFromApp(args);
      } else {
        _answerColorQuery(tab, code, args);
      }
    };
    // Taps and keys belong to the message field then.
    if (widget.composer != null) tab.focusNode.canRequestFocus = false;
    tab.focusNode.addListener(() {
      if (tab.focusNode.hasFocus) _show.focusedTerminalId = tab.id;
    });
    _show.focusedTerminalId = id;
    setState(() {
      _tabs.add(tab);
      _active = _tabs.length - 1;
    });
    widget.controller?._setTabCount(_tabs.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || tab.disposed) return;
      tab.focusNode.requestFocus();
    });
    _announceTitle();
  }

  bool _titleScheduled = false;

  /// Publishes the Terminal.app-style window title ("root — bash — 80×24").
  ///
  /// The window manager is a ChangeNotifier that the whole desktop listens
  /// to; updating it while this widget builds (initState, layout-driven
  /// resizes) is a "markNeedsBuild during build" error. Defer to after the
  /// frame and coalesce bursts of resizes into one update.
  void _announceTitle() {
    if (widget.onTitle == null || _titleScheduled) return;
    _titleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleScheduled = false;
      if (!mounted || _tabs.isEmpty) return;
      final tab = _tabs[_active.clamp(0, _tabs.length - 1).toInt()];
      widget.onTitle?.call(
        'root \u2014 ${tab.title} \u2014 ${tab.columns}\u00d7${tab.rows}',
      );
    });
  }

  /// OpenCode 1.19 reads TUI settings from tui.json files; the one named by
  /// OPENCODE_TUI_CONFIG is applied over the global one. Returns its Linux
  /// path, or null when it couldn't be written.
  String? _writeOpenCodeTuiConfig(String theme) {
    const guest = '/root/.config/opencode/misty-tui.json';
    try {
      final host = widget.runtime.hostPathForGuest(guest);
      if (host == null) return null;
      final content = const JsonEncoder.withIndent('  ').convert(<String, Object>{
        r'$schema': 'https://opencode.ai/tui.json',
        if (theme.isNotEmpty) 'theme': theme,
        // One line per wheel report, so a swipe moves the conversation
        // with the finger instead of three lines at a time.
        'scroll_speed': 1,
        'scroll_acceleration': <String, bool>{'enabled': false},
      });
      final file = File(host);
      if (!file.existsSync() || file.readAsStringSync() != content) {
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(content, flush: true);
      }
      return guest;
    } catch (_) {
      return null;
    }
  }

  /// The colours behind the text. OpenCode's own window takes the OpenCode
  /// theme's background so the TUI fills it edge to edge.
  ({Color background, Color foreground}) _canvas(TerminalProfile profile) {
    if (widget.openCodeCanvas) {
      final choice = openCodeThemeChoice(widget.settings.openCodeTheme);
      if (!choice.followsTerminal) {
        return (background: choice.background, foreground: choice.foreground);
      }
    }
    return (background: profile.background, foreground: profile.foreground);
  }

  TerminalTheme _themeFor(
    TerminalProfile profile,
    ({Color background, Color foreground}) canvas,
  ) {
    final base = profile.toXterm();
    if (canvas.background == profile.background) return base;
    return TerminalTheme(
      cursor: canvas.foreground.withValues(alpha: 0.8),
      selection: base.selection,
      foreground: canvas.foreground,
      background: canvas.background,
      black: base.black,
      red: base.red,
      green: base.green,
      yellow: base.yellow,
      blue: base.blue,
      magenta: base.magenta,
      cyan: base.cyan,
      white: base.white,
      brightBlack: base.brightBlack,
      brightRed: base.brightRed,
      brightGreen: base.brightGreen,
      brightYellow: base.brightYellow,
      brightBlue: base.brightBlue,
      brightMagenta: base.brightMagenta,
      brightCyan: base.brightCyan,
      brightWhite: base.brightWhite,
      searchHitBackground: base.searchHitBackground,
      searchHitBackgroundCurrent: base.searchHitBackgroundCurrent,
      searchHitForeground: base.searchHitForeground,
    );
  }

  /// OSC 52 (`ESC ] 52 ; c ; <base64> ST`): a terminal app copying to the
  /// clipboard, such as OpenCode's "copy response" (c) or a selection in
  /// Claude Code. Without this the app says "copied" and nothing is.
  void _copyFromApp(List<String> args) {
    if (args.length < 2) return;
    final data = args.sublist(1).join(';');
    if (data == '?') return; // A clipboard read request: never answered.
    try {
      final text = utf8.decode(base64.decode(base64.normalize(data)), allowMalformed: true);
      if (text.isEmpty) return;
      unawaited(Clipboard.setData(ClipboardData(text: text)));
      _notify(text.length > 40 ? 'Copied ${text.length} characters.' : 'Copied.');
    } catch (_) {
      // Not base64: ignore it, as other terminals do.
    }
  }

  /// Answers OSC 10/11/12 colour queries (`ESC ] 11 ; ? ST`), which OpenCode,
  /// Neovim and others use to choose a light or dark palette.
  void _answerColorQuery(_Tab tab, String code, List<String> args) {
    if (args.isEmpty || args.first != '?') return;
    final profile = profileById(widget.settings.terminalProfile);
    final canvas = _canvas(profile);
    final Color color;
    switch (code) {
      case '10':
        color = canvas.foreground;
      case '11':
        color = canvas.background;
      case '12':
        color = _themeFor(profile, canvas).cursor;
      default:
        return;
    }
    _sendTerminalInput(tab, '\x1b]$code;${_xColor(color)}\x1b\\');
  }

  static String _xColor(Color color) {
    final argb = color.toARGB32();
    String channel(int shift) =>
        (((argb >> shift) & 0xFF) * 257).toRadixString(16).padLeft(4, '0');
    return 'rgb:${channel(16)}/${channel(8)}/${channel(0)}';
  }

  /// A `misty-show` request arrived: put it under the tab that asked.
  void _onShown(ShownImages batch) {
    if (!mounted) return;
    _Tab? target;
    for (final tab in _tabs) {
      if (tab.id == batch.terminalId) target = tab;
    }
    if (target == null && batch.terminalId.isEmpty) {
      final focused = _show.focusedTerminalId;
      for (final tab in _tabs) {
        if (tab.id == focused) target = tab;
      }
    }
    final tab = target;
    if (tab == null) return;
    setState(() {
      tab.shown.add(batch);
      // The tray stays light; every picture is kept in ~/Pictures/Screenshots.
      while (tab.shown.length > 30) {
        tab.shown.removeAt(0);
      }
    });
    HapticFeedback.lightImpact();
  }

  void _openShots(_Tab tab, ShownImages batch) {
    final images = <ShownImage>[for (final b in tab.shown) ...b.images];
    var start = 0;
    for (final b in tab.shown) {
      if (identical(b, batch)) break;
      start += b.images.length;
    }
    unawaited(showScreenshotViewer(
      context,
      images: images,
      service: _show,
      initialIndex: start,
    ));
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs.removeAt(index);
    widget.controller?._setTabCount(_tabs.length);
    if (_tabs.isEmpty) {
      setState(() => _active = 0);
      if (widget.keepOneTab) _addTab();
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
      return;
    }
    setState(() {
      if (_active > index) _active--;
      if (_active >= _tabs.length) _active = _tabs.length - 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tab.dispose();
      if (!mounted || _tabs.isEmpty) return;
      _tabs[_active.clamp(0, _tabs.length - 1).toInt()].focusNode
          .requestFocus();
    });
  }

  void _onTerminalPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    _selectionMenuTimer?.cancel();
    _tapStart = _activePointers.length == 1 && event.kind == PointerDeviceKind.touch ? event : null;
    if (_activePointers.length != 1) return;

    final position = event.position;
    _selectionMenuTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || _tabs.isEmpty) return;
      final tab = _tabs[_active];
      if (tab.controller.selection == null) return;
      _showTerminalSelectionMenu(position, tab);
    });
  }

  /// The finger that came down last, while it may still become a tap.
  PointerDownEvent? _tapStart;

  void _onTerminalPointerUp(PointerEvent event) {
    _activePointers.remove(event.pointer);
    final start = _tapStart;
    _tapStart = null;
    // With a message field, a tap on the agent's screen opens the keyboard for
    // it. The Terminal itself does not tell: the agent takes the taps.
    if (widget.composer != null &&
        event is PointerUpEvent &&
        start?.pointer == event.pointer &&
        (event.position - start!.position).distance < 12 &&
        event.timeStamp - start.timeStamp < const Duration(milliseconds: 500)) {
      _composerFocus.requestFocus();
    }
    _selectionMenuTimer?.cancel();
    // Copy on select, like many Linux terminals: finishing a selection
    // (drag, or long-press then drag on a phone) puts it on the clipboard.
    if (_activePointers.isEmpty) {
      Timer(const Duration(milliseconds: 60), _autoCopySelection);
    }
  }

  String? _lastAutoCopied;

  Future<void> _autoCopySelection() async {
    if (!mounted || _tabs.isEmpty) return;
    final tab = _activeTab;
    if (tab == null) return;
    final selection = tab.controller.selection;
    if (selection == null) {
      _lastAutoCopied = null;
      return;
    }
    final text = tab.terminal.buffer.getText(selection);
    if (text.trim().isEmpty || text == _lastAutoCopied) return;
    _lastAutoCopied = text;
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    _notify('Copied ${text.length} characters');
  }

  /// Files dropped on the terminal type their paths at the prompt, quoted,
  /// as macOS Terminal does.
  Future<void> _dropFiles(FileDrag drag) async {
    final tab = _activeTab;
    if (tab == null) return;
    dropFeedback();
    final text = '${drag.paths.map(shellQuote).join(' ')} ';
    await _enqueuePaste(tab, text);
    tab.focusNode.requestFocus();
  }

  Future<void> _showTerminalSelectionMenu(
    Offset globalPosition,
    _Tab tab, {
    bool contextMenu = false,
  }) async {
    final selection = tab.controller.selection;
    if ((selection == null && !contextMenu) || !mounted) return;

    final screen = MediaQuery.sizeOf(context);
    final action = await showMenu<_TerminalMenuAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        screen.width - globalPosition.dx,
        screen.height - globalPosition.dy,
      ),
      items: [
        if (contextMenu)
          const PopupMenuItem(
            value: _TerminalMenuAction.newTab,
            child: Row(
              children: [
                Icon(CupertinoIcons.plus, size: 18),
                SizedBox(width: 10),
                Text('New Tab'),
              ],
            ),
          ),
        const PopupMenuItem(
          value: _TerminalMenuAction.copy,
          child: Row(
            children: [
              Icon(CupertinoIcons.doc_on_doc, size: 18),
              SizedBox(width: 10),
              Text('Copy'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: _TerminalMenuAction.paste,
          child: Row(
            children: [
              Icon(CupertinoIcons.doc_on_clipboard, size: 18),
              SizedBox(width: 10),
              Text('Paste'),
            ],
          ),
        ),
      ],
    );

    if (!mounted || action == null) return;
    if (action == _TerminalMenuAction.newTab) {
      _addTab();
    } else if (action == _TerminalMenuAction.copy) {
      await _copyTab(tab);
    } else if (action == _TerminalMenuAction.paste) {
      await _pasteTab(tab);
    }
  }

  _Tab? get _activeTab {
    if (_tabs.isEmpty) return null;
    return _tabs[_active.clamp(0, _tabs.length - 1).toInt()];
  }

  Future<void> _copyTab(_Tab tab) async {
    final selection = tab.controller.selection;
    final selected = selection == null ? '' : tab.terminal.buffer.getText(selection);
    // iOS and Android users expect Copy to work with no selection too: copy
    // what is on screen (the conversation in OpenCode, the last output in a
    // shell) instead of asking for a long-press first.
    final text = selected.isNotEmpty ? selected : _visibleText(tab.terminal);
    if (text.trim().isEmpty) {
      _notify('Nothing to copy yet.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (selection != null) tab.controller.clearSelection();
    _notify(selected.isNotEmpty
        ? 'Copied ${text.length} characters.'
        : 'Copied the visible screen (${text.length} characters).');
  }

  /// Plain text of the screen the user is looking at: every row in a
  /// full-screen app, the last screenful of output in a shell.
  String _visibleText(Terminal terminal) {
    final buffer = terminal.buffer;
    final height = buffer.height;
    if (height <= 0) return '';
    final rows = terminal.viewHeight.clamp(1, height);
    final first = height - rows;
    final raw = buffer.getText(BufferRangeLine(
      CellOffset(0, first),
      CellOffset(terminal.viewWidth - 1, height - 1),
    ));
    final lines = raw.split('\n').map((line) => line.trimRight()).toList();
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines.join('\n');
  }

  Future<void> _pasteTab(_Tab tab) async {
    // Android puts copied pictures on the clipboard as a content:// URI, not
    // text. Save the picture into the guest and type its path, which is what
    // OpenCode and `/reference` need to read it.
    if (await ImageClipboard.hasImage()) {
      final name = ImageClipboard.fileName();
      final guest = await ImageClipboard.uniqueGuestPath(
        widget.runtime.hostPathForGuest,
        '/root/Pictures/Pasted',
        name,
      );
      final host = widget.runtime.hostPathForGuest(guest);
      if (host != null && await ImageClipboard.saveTo(host)) {
        // As a real paste, so OpenCode attaches it as [Image 1] instead of
        // receiving typed characters.
        await _enqueuePaste(tab, terminalPastePayload('${shellQuote(guest)} ', bracketed: tab.terminal.bracketedPasteMode));
        tab.focusNode.requestFocus();
        _notify('Pasted image $guest');
        return;
      }
    }
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clipboard?.text;
    if (text == null || text.isEmpty) {
      _notify('Clipboard is empty.');
      return;
    }
    await _enqueuePaste(tab, terminalPastePayload(text, bracketed: tab.terminal.bracketedPasteMode));
  }

  /// Photo key: picks pictures on the phone, copies them into Linux and
  /// pastes their paths. OpenCode and Claude Code turn a pasted image path
  /// into an attached image, so references go along with the next prompt.
  Future<void> _attachPhotos() async {
    final tab = _activeTab;
    if (tab == null) return;
    final List<String> paths;
    try {
      paths = await ReferenceImages.pick(widget.runtime);
    } catch (error) {
      _notify('Could not open your photos: $error');
      return;
    }
    if (paths.isEmpty || !mounted || tab.disposed) return;
    final bracketed = tab.terminal.bracketedPasteMode;
    for (final path in paths) {
      // One paste per image: OpenCode trims a paste and attaches it when it is
      // exactly one image path. A shell gets the paths, space-separated.
      await _enqueuePaste(tab, terminalPastePayload('${shellQuote(path)} ', bracketed: bracketed));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    _notify(paths.length == 1 ? 'Added 1 picture.' : 'Added ${paths.length} pictures.');
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1400),
      ));
  }

  void _copyActive() {
    final tab = _activeTab;
    if (tab != null) unawaited(_copyTab(tab));
  }

  void _pasteActive() {
    final tab = _activeTab;
    if (tab != null) unawaited(_pasteTab(tab));
  }

  void _sendKey(TerminalKey key, {bool ctrl = false}) {
    _activeTab?.terminal.keyInput(key, ctrl: ctrl);
  }

  final FocusNode _composerFocus = FocusNode(debugLabel: 'Message to the agent');

  /// Waits for the browser's Linux machine, if it is still on its way.
  Future<void> _linuxReady() async {
    if (LinuxVm.status == 'ready') return;
    final done = Completer<void>();
    final off = LinuxVm.onStatus((status, _) {
      if ((status == 'ready' || status == 'failed') && !done.isCompleted) done.complete();
    });
    await done.future;
    off();
    // This window takes its Terminal in the same moment.
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }

  /// Completes when the agent shows what it was sent. In the browser that can
  /// take seconds, in which nothing on its screen changes.
  Future<void> _agentReacts() {
    final port = <int>[0, 1].indexWhere((terminal) => LinuxVm.program(terminal).isNotEmpty);
    if (port < 0) return Future<void>.value();
    final done = Completer<void>();
    var printed = 0;
    // The typed text alone is a few hundred characters; the conversation
    // that opens is thousands.
    final off = LinuxVm.onData(port, (text) {
      printed += text.length;
      if (printed > 1500 && !done.isCompleted) done.complete();
    });
    return done.future.timeout(const Duration(seconds: 90), onTimeout: () {}).whenComplete(off);
  }

  Future<void> _sendMessage(String message) async {
    final terminal = _activeTab?.terminal;
    if (terminal == null) return;
    final reacts = message.isEmpty ? null : _agentReacts();
    if (message.contains('\n')) {
      terminal.paste(message);
    } else if (message.isNotEmpty) {
      terminal.textInput(message);
    }
    // A paste arrives as one event; Return must not overtake it.
    Timer(Duration(milliseconds: message.isEmpty ? 0 : 120), () => terminal.keyInput(TerminalKey.enter));
    await reacts;
  }

  void _sendText(String text) {
    _activeTab?.terminal.textInput(text);
  }

  /// Scrolls the scrollback buffer, or sends wheel/arrow input when the
  /// full-screen alternate buffer (OpenCode, vim, less) owns the screen.
  void _scrollActive(int lines) {
    final tab = _activeTab;
    if (tab == null || lines == 0) return;

    if (tab.terminal.isUsingAltBuffer) {
      // Full-screen apps have their own paging: OpenCode, vim, less and man
      // all scroll a page with the Page Up / Page Down keys.
      tab.terminal.keyInput(lines < 0 ? TerminalKey.pageUp : TerminalKey.pageDown);
      return;
    }

    if (!tab.scrollController.hasClients) return;
    final position = tab.scrollController.position;
    final target = (position.pixels + lines * 48)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    position.jumpTo(target);
  }


  // Clipboard and platform keyboard pastes share the same bounded input path.
  // flutter_pty exposes synchronous writes rather than a drain acknowledgement,
  // so short paced writes are used as conservative flow control.
  static const int _pasteChunkSize = 500;
  static const int _maxQueuedPasteCodeUnits = 2 * 1024 * 1024;
  static const Duration _pasteChunkDelay = Duration(milliseconds: 4);

  void _sendTerminalInput(_Tab tab, String text) {
    if (text.isEmpty || tab.disposed || tab.pty == null) return;
    if (text.length > _pasteChunkSize) {
      unawaited(_enqueuePaste(tab, text));
      return;
    }
    try {
      tab.pty!.write(utf8.encode(text));
    } catch (error) {
      if (mounted && !tab.disposed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Terminal input failed: $error')),
        );
      }
    }
  }

  Future<void> _enqueuePaste(_Tab tab, String text) async {
    if (tab.disposed || tab.pty == null) return;
    if (tab.pendingPasteCodeUnits + text.length > _maxQueuedPasteCodeUnits) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paste queue is full. Wait for the current paste to finish.')),
        );
      }
      return;
    }

    tab.pendingPasteCodeUnits += text.length;
    final paste = tab.pasteQueue.then((_) async {
      try {
        for (final chunk in splitTerminalPaste(
          text,
          maxCodeUnits: _pasteChunkSize,
        )) {
          if (!mounted || tab.disposed || tab.pty == null) break;
          tab.pty!.write(utf8.encode(chunk));
          await Future<void>.delayed(_pasteChunkDelay);
        }
      } catch (error) {
        if (mounted && !tab.disposed) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Paste stopped: $error')),
          );
        }
      } finally {
        tab.pendingPasteCodeUnits =
            (tab.pendingPasteCodeUnits - text.length).clamp(0, _maxQueuedPasteCodeUnits).toInt();
      }
    });
    tab.pasteQueue = paste;
    await paste;
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_openRequestedTabs);
    _showSub?.cancel();
    _show.detach();
    _selectionMenuTimer?.cancel();
    _composerFocus.dispose();
    for (final t in _tabs) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        if (!widget.runtime.isReady) {
          return const Center(
            child: Text(
              'Install Linux first to use the Terminal.',
              style: TextStyle(color: MicroColors.subtle),
            ),
          );
        }

        final profile = profileById(widget.settings.terminalProfile);
        final empty = widget.emptyBuilder;
        if (_tabs.isEmpty && empty != null) return empty(context);

        final canvas = _canvas(profile);
        final theme = _themeFor(profile, canvas);
        final light = canvas.background.computeLuminance() > 0.5;
        final activeTab = _activeTab;
        final showTabs = !widget.hideSingleTab || _tabs.length > 1;

        return Column(
          children: [
            // Terminal.app's tab bar: equal tabs across the whole width.
            if (showTabs)
              _TerminalTabBar(
                titles: <String>[for (final tab in _tabs) tab.title],
                active: _active,
                light: light,
                onSelect: (i) {
                  setState(() => _active = i);
                  _tabs[i].focusNode.requestFocus();
                  _announceTitle();
                },
                onClose: _closeTab,
                onNew: _addTab,
              ),
            // Terminal body. Padding inside the black canvas gives the same
            // breathing room as Terminal.app without changing the PTY grid.
            Expanded(
              child: DragTarget<MistyDrag>(
                onWillAcceptWithDetails: (details) => details.data is FileDrag,
                onAcceptWithDetails: (details) => _dropFiles(details.data as FileDrag),
                builder: (context, candidates, _) => ColoredBox(
                color: canvas.background,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  // A blue ring while files hover over the terminal.
                  foregroundDecoration: candidates.isEmpty
                      ? null
                      : BoxDecoration(
                          border: Border.all(color: const Color(0xFF0A84FF), width: 2),
                        ),
                  child: IndexedStack(
                    index: _active,
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        Builder(builder: (context) {
                          final tab = _tabs[i];
                          return Listener(
                            key: ObjectKey(tab),
                            behavior: HitTestBehavior.translucent,
                            onPointerDown: _onTerminalPointerDown,
                            onPointerUp: _onTerminalPointerUp,
                            onPointerCancel: _onTerminalPointerUp,
                            child: TerminalTouchScroll(
                              terminal: tab.terminal,
                              scrollController: tab.scrollController,
                              viewKey: tab.viewKey,
                              onScrollStart: () => _selectionMenuTimer?.cancel(),
                              // xterm pads itself by the system insets; the
                              // window already sits below the status bar.
                              child: MediaQuery.removePadding(
                                context: context,
                                removeTop: true,
                                removeBottom: true,
                                removeLeft: true,
                                removeRight: true,
                                child: TerminalView(
                              tab.terminal,
                              key: tab.viewKey,
                              controller: tab.controller,
                              focusNode: tab.focusNode,
                              scrollController: tab.scrollController,
                              theme: theme,
                              // Right-click (mouse, trackpad two-finger tap
                              // or the desktop cursor) opens the context menu.
                              onSecondaryTapUp: (details, _) =>
                                  _showTerminalSelectionMenu(
                                    details.globalPosition,
                                    tab,
                                    contextMenu: true,
                                  ),
                              cursorType: TerminalCursorType.block,
                              alwaysShowCursor: true,
                              textStyle: TerminalStyle(
                                fontSize: widget.settings.terminalFontSize,
                                fontFamily: 'JetBrains Mono',
                              ),
                              // Only the first tab autofocuses. Every hidden
                              // tab must not compete for the phone keyboard.
                              autofocus: i == 0 && widget.composer == null,
                              // With a message field, that is what is typed
                              // into (_onTerminalPointerUp).
                              hardwareKeyboardOnly: widget.composer != null,
                            ),
                            ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
              ),
            ),
            // Pictures shown by this tab (screenshots from OpenCode, misty-show,
            // imgcat): a stack per request; tap to look through them.
            if (activeTab != null && activeTab.shown.isNotEmpty)
              ScreenshotTray(
                batches: List<ShownImages>.unmodifiable(activeTab.shown),
                light: light,
                onOpen: (batch) => _openShots(activeTab, batch),
                onClear: () => setState(activeTab.shown.clear),
              ),
            if (!widget.keysOnlyWithKeyboard ||
                MediaQuery.viewInsetsOf(context).bottom > 0)
            _TerminalKeyBar(
              light: light,
              onNewTab: showTabs ? null : _addTab,
              onCopy: _copyActive,
              onPaste: _pasteActive,
              onPhoto: () => unawaited(_attachPhotos()),
              onScrollUp: () => _scrollActive(-4),
              onScrollDown: () => _scrollActive(4),
              onKey: (key, ctrl) => _sendKey(key, ctrl: ctrl),
              onText: _sendText,
            ),
            if (widget.composer case final String agent)
              AgentComposer(
                agent: agent,
                focusNode: _composerFocus,
                ready: LinuxVm.status == 'ready' ? null : _linuxReady,
                onSend: _sendMessage,
                onWriting: LinuxVm.stir,
              ),
          ],
        );
      },
    );
  }
}

enum _TerminalMenuAction { newTab, copy, paste }

/// Terminal.app's tab bar: tabs share the width equally, the front one is a
/// step lighter, its close button sits on the left.
class _TerminalTabBar extends StatelessWidget {
  const _TerminalTabBar({
    required this.titles,
    required this.active,
    required this.light,
    required this.onSelect,
    required this.onClose,
    required this.onNew,
  });

  final List<String> titles;
  final int active;
  final bool light;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onClose;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) {
    final line = light ? LightChrome.hairline : Colors.black.withValues(alpha: 0.6);
    final idle = light ? LightChrome.tabBar : const Color(0xFF29282C);
    final front = light ? LightChrome.tabSelected : Sequoia.titleBar;
    final ink = light ? LightChrome.label : const Color(0xFFE2E1E6);
    final dim = light ? LightChrome.secondaryLabel : const Color(0xFF8D8C92);
    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: idle,
        border: Border(bottom: BorderSide(color: line, width: 0.8)),
      ),
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(112.0, constraints.maxWidth / titles.length);
                return ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: titles.length,
                  itemExtent: width,
                  itemBuilder: (context, i) {
                    final selected = i == active;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onSelect(i),
                      child: Container(
                        decoration: BoxDecoration(
                          color: selected ? front : null,
                          border: Border(right: BorderSide(color: line, width: 0.8)),
                        ),
                        child: Row(
                          children: [
                            Tooltip(
                              message: 'Close Tab',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => onClose(i),
                                child: SizedBox(
                                  width: 30,
                                  height: 32,
                                  child: Icon(CupertinoIcons.xmark, size: 11.7, color: selected ? dim : dim.withValues(alpha: 0.5)),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                titles[i],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: selected ? ink : dim,
                                  fontSize: 12,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 30),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          Tooltip(
            message: 'New Tab',
            child: InkWell(
              onTap: onNew,
              child: SizedBox(width: 34, height: 32, child: Icon(CupertinoIcons.plus, size: 18, color: dim)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The keys a phone keyboard does not have, in the order a shell needs them.
/// xterm's gestures handle long-press and drag selection, but copy, paste and
/// scrollback stay reachable without a hidden menu or a mouse wheel.
class _TerminalKeyBar extends StatelessWidget {
  const _TerminalKeyBar({
    this.light = false,
    this.onNewTab,
    required this.onCopy,
    required this.onPaste,
    required this.onPhoto,
    required this.onScrollUp,
    required this.onScrollDown,
    required this.onKey,
    required this.onText,
  });

  final bool light;

  /// Shown as a "+" key while the tab bar is hidden.
  final VoidCallback? onNewTab;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPhoto;
  final VoidCallback onScrollUp;
  final VoidCallback onScrollDown;
  final void Function(TerminalKey key, bool ctrl) onKey;
  final ValueChanged<String> onText;

  @override
  Widget build(BuildContext context) {
    final newTab = onNewTab;
    Widget key(String label, VoidCallback onTap, {IconData? icon, String? hint}) =>
        _KeyCap(label: label, icon: icon, hint: hint, light: light, onTap: onTap);
    Widget gap() => const SizedBox(width: 10);
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: light ? LightChrome.accessory : const Color(0xFF29282C),
        border: Border(
          top: BorderSide(
            color: light ? LightChrome.hairline : Colors.black.withValues(alpha: 0.6),
            width: 0.8,
          ),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        children: [
          key('esc', () => onKey(TerminalKey.escape, false)),
          key('tab', () => onKey(TerminalKey.tab, false)),
          key('^C', () => onKey(TerminalKey.keyC, true), hint: 'Stop the running command'),
          gap(),
          key('Left', () => onKey(TerminalKey.arrowLeft, false), icon: CupertinoIcons.arrow_left),
          key('Up', () => onKey(TerminalKey.arrowUp, false), icon: CupertinoIcons.arrow_up),
          key('Down', () => onKey(TerminalKey.arrowDown, false), icon: CupertinoIcons.arrow_down),
          key('Right', () => onKey(TerminalKey.arrowRight, false), icon: CupertinoIcons.arrow_right),
          gap(),
          key('Copy', onCopy, icon: CupertinoIcons.doc_on_doc),
          key('Paste', onPaste, icon: CupertinoIcons.doc_on_clipboard),
          // The browser edition has no Android photo picker behind it.
          if (!kIsWeb) key('Photo', onPhoto, icon: CupertinoIcons.photo),
          if (newTab != null) key('New Tab', newTab, icon: CupertinoIcons.plus),
          gap(),
          key('/', () => onText('/')),
          key('-', () => onText('-')),
          key('|', () => onText('|')),
          key('~', () => onText('~')),
          key('^D', () => onKey(TerminalKey.keyD, true), hint: 'End of input'),
          gap(),
          key('Page Up', onScrollUp, icon: Icons.keyboard_double_arrow_up_rounded),
          key('Page Down', onScrollDown, icon: Icons.keyboard_double_arrow_down_rounded),
        ],
      ),
    );
  }
}

/// One key: a flat Mac keycap with its label or symbol.
class _KeyCap extends StatelessWidget {
  const _KeyCap({
    required this.label,
    this.icon,
    this.hint,
    this.light = false,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final String? hint;
  final bool light;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = light ? LightChrome.label : const Color(0xFFE6E5EA);
    final icon = this.icon;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Tooltip(
        message: hint ?? label,
        child: Material(
          color: light ? Colors.white : const Color(0xFF454449),
          elevation: 0.8,
          shadowColor: Colors.black,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            canRequestFocus: false,
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 40),
              child: Center(
                widthFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: icon != null
                      ? Icon(icon, size: 17, color: ink)
                      : Text(
                          label,
                          style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab {
  _Tab({
    required this.id,
    required this.terminal,
    required this.controller,
    this.pty,
    required this.title,
  });

  /// MISTY_TERM_ID of this tab's shell.
  final String id;
  final Terminal terminal;
  final GlobalKey<TerminalViewState> viewKey = GlobalKey<TerminalViewState>();

  /// Picture requests (misty-show) from this tab, oldest first.
  final List<ShownImages> shown = <ShownImages>[];
  final TerminalController controller;
  final Pty? pty;
  final ScrollController scrollController = ScrollController();
  final FocusNode focusNode = FocusNode(debugLabel: 'Misty terminal');
  String title;
  int columns = 80;
  int rows = 24;
  Future<void> pasteQueue = Future<void>.value();
  int pendingPasteCodeUnits = 0;
  bool disposed = false;
  Timer? _resizeTimer;
  int? _pendingRows;
  int? _pendingCols;

  void scheduleResize(int rows, int cols) {
    if (disposed) return;
    _pendingRows = rows;
    _pendingCols = cols;
    _resizeTimer?.cancel();
    _resizeTimer = Timer(const Duration(milliseconds: 260), () {
      final targetRows = _pendingRows;
      final targetCols = _pendingCols;
      if (disposed || targetRows == null || targetCols == null) return;
      try {
        pty?.resize(targetRows, targetCols);
      } catch (_) {
        // The PTY may already have exited.
      }
    });
  }

  void dispose() {
    if (disposed) return;
    disposed = true;
    pendingPasteCodeUnits = 0;
    _resizeTimer?.cancel();
    scrollController.dispose();
    focusNode.dispose();
    try {
      pty?.kill();
    } catch (_) {
      // The PTY may already have exited.
    }
  }
}
