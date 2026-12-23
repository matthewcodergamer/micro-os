import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/format.dart';
import '../../core/note_markup.dart';
import '../../core/theme.dart';
import '../../services/linux_runtime.dart';
import '../../web/phone_keyboard.dart';
import '../glass.dart';
import '../mac_menu.dart';
import '../window_frame.dart' show WindowChrome;
import 'phone_chrome.dart';

const Color _yellow = Color(0xFFFFD60A);
const Color _secondary = Color(0x99EBEBF5);
const Color _hairline = Color(0x24FFFFFF);

/// A note stored as a Markdown file.
class NoteFile {
  NoteFile(this.file, this.modified);

  File file;
  DateTime modified;

  /// Cached first line and second line, so the list never re-reads every
  /// file on each keystroke.
  String title = 'New Note';
  String preview = '';

  String get id => p.basename(file.path);

  void refreshFrom(String text) {
    final lines = text
        .split('\n')
        .map(
          (l) => l
              .replaceFirst(RegExp(r'^\s*(#+|[-*] \[[ xX]\]|[-*])(\s+|$)'), '')
              .replaceAll(RegExp(r'\*\*|`'), '')
              .trim(),
        )
        .where((l) => l.isNotEmpty)
        .toList();
    title = lines.isEmpty ? 'New Note' : lines.first;
    preview = lines.length > 1 ? lines[1] : 'No additional text';
  }

  void refresh() {
    try {
      refreshFrom(file.readAsStringSync());
    } catch (_) {
      title = p.basenameWithoutExtension(file.path);
    }
  }
}

/// Notes, saved as plain Markdown in the Linux home folder (`~/Notes`), so
/// the terminal, OpenCode and Claude Code can read and edit them too.
class NotesApp extends StatefulWidget {
  const NotesApp({super.key, required this.runtime});

  final LinuxRuntime runtime;

  @override
  State<NotesApp> createState() => _NotesAppState();
}

class _NotesAppState extends State<NotesApp> {
  final NoteEditingController _editor = NoteEditingController(accent: _yellow);
  final TextEditingController _search = TextEditingController();
  final FocusNode _editorFocus = FocusNode(debugLabel: 'notes editor');
  final List<NoteFile> _notes = <NoteFile>[];
  Directory? _folder;
  NoteFile? _current;
  String? _error;
  Timer? _saveTimer;
  bool _loadingNote = false;

  /// On a phone the list and the note are separate screens.
  bool _reading = false;
  bool _phone = false;

  @override
  void initState() {
    super.initState();
    _editor.addListener(_onEdited);
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _saveNow();
    _editor.removeListener(_onEdited);
    _editor.dispose();
    _search.dispose();
    _editorFocus.dispose();
    super.dispose();
  }

  Directory? _resolveFolder() {
    try {
      return Directory(p.join(widget.runtime.rootfsPath, 'root', 'Notes'));
    } catch (_) {
      return null;
    }
  }

  void _load() {
    final folder = _resolveFolder();
    if (folder == null || !widget.runtime.isReady) {
      setState(() => _error = 'Linux is not installed yet, so there is no '
          'home folder to keep notes in.');
      return;
    }
    try {
      folder.createSync(recursive: true);
      final files = folder
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.md') || f.path.endsWith('.txt'))
          .map((f) => NoteFile(f, f.statSync().modified)..refresh())
          .toList()
        ..sort((a, b) => b.modified.compareTo(a.modified));
      setState(() {
        _folder = folder;
        _notes
          ..clear()
          ..addAll(files);
        _error = null;
      });
      if (_notes.isEmpty) {
        _create(
          initial: '# Welcome to Notes\n\n'
              'Notes are saved as Markdown in ~/Notes inside Linux, so the '
              'Terminal, OpenCode and Claude Code can read them too.\n',
        );
      } else {
        _open(_notes.first);
      }
    } catch (error) {
      setState(() => _error = 'Notes could not open ~/Notes: $error');
    }
  }

  void _open(NoteFile note) {
    if (identical(note, _current)) return;
    _leave();
    String text;
    try {
      text = note.file.readAsStringSync();
    } catch (_) {
      text = '';
    }
    _loadingNote = true;
    _editor.text = text;
    _loadingNote = false;
    setState(() => _current = note);
  }

  /// Saves the note on screen, or drops it if nothing was ever written.
  void _leave() {
    final note = _current;
    if (note == null) return;
    _saveNow();
    final blank = RegExp(r'^[#\s]*$');
    if (!blank.hasMatch(_editor.text)) return _nameAfterTitle(note);
    try {
      // Only a file that really is empty goes, never one that did not open.
      if (!blank.hasMatch(note.file.readAsStringSync())) return;
      note.file.deleteSync();
      _notes.remove(note);
      _current = null;
    } catch (_) {}
  }

  /// A new note starts as "note-1798….md"; its title makes a better name in
  /// Finder and the Terminal. A file someone named themselves keeps its name.
  void _nameAfterTitle(NoteFile note) {
    if (!RegExp(r'^note-\d+\.md$').hasMatch(note.id)) return;
    var name = note.title.replaceAll(RegExp(r'[^\p{L}\p{N} ._-]+', unicode: true), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.length > 60) name = name.substring(0, 60).trim();
    if (name.isEmpty || name.startsWith('.') || name == 'New Note') return;
    try {
      var target = File(p.join(note.file.parent.path, '$name.md'));
      for (var i = 2; target.existsSync(); i++) {
        target = File(p.join(note.file.parent.path, '$name $i.md'));
      }
      note.file = note.file.renameSync(target.path);
    } catch (_) {}
  }

  void _create({String initial = '# '}) {
    final folder = _folder;
    if (folder == null) return;
    if (initial.length <= 2) PhoneKeyboard.prepare();
    _leave();
    final stamp = DateTime.now();
    final name = 'note-${stamp.millisecondsSinceEpoch}.md';
    final file = File(p.join(folder.path, name));
    try {
      file.writeAsStringSync(initial);
    } catch (error) {
      setState(() => _error = 'Could not create a note: $error');
      return;
    }
    final note = NoteFile(file, stamp)..refreshFrom(initial);
    setState(() => _notes.insert(0, note));
    _open(note);
    if (initial.length > 2) return;
    _editor.selection = TextSelection.collapsed(offset: initial.length);
    setState(() => _reading = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editorFocus.requestFocus();
    });
  }

  void _delete(NoteFile note) {
    try {
      note.file.deleteSync();
    } catch (_) {}
    setState(() {
      _notes.remove(note);
      if (identical(_current, note)) _current = null;
    });
    if (_current == null) {
      _loadingNote = true;
      _editor.clear();
      _loadingNote = false;
      setState(() => _reading = false);
      if (_notes.isNotEmpty && !_phone) _open(_notes.first);
    }
  }

  Future<void> _noteMenu(NoteFile note, Offset position) async {
    final action = await showMacMenu<String>(context, position, title: note.title, const <MacMenuItem<String>>[
      MacMenuItem('Copy Text', 'copy', icon: CupertinoIcons.doc_on_doc),
      MacMenuItem.divider(),
      MacMenuItem('Delete', 'delete', icon: CupertinoIcons.trash, destructive: true),
    ]);
    if (!mounted) return;
    switch (action) {
      case 'copy':
        final text = identical(note, _current) ? _editor.text : note.file.readAsStringSync();
        await Clipboard.setData(ClipboardData(text: text));
      case 'delete':
        _delete(note);
    }
  }

  /// A tap on a checkbox checks it.
  void _tappedText() {
    final at = _editor.selection;
    if (at.isValid && at.isCollapsed && _editor.toggleBoxAt(at.baseOffset)) HapticFeedback.selectionClick();
  }

  void _onEdited() {
    final note = _current;
    if (_loadingNote || note == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _saveNow);
    final title = note.title;
    final preview = note.preview;
    note.refreshFrom(_editor.text);
    if (note.title != title || note.preview != preview) {
      setState(() {}); // the list shows the new title
    }
  }

  void _saveNow() {
    _saveTimer?.cancel();
    final note = _current;
    if (note == null) return;
    try {
      final existing = note.file.existsSync() ? note.file.readAsStringSync() : null;
      if (existing == _editor.text) return;
      note.file.writeAsStringSync(_editor.text);
      note.modified = DateTime.now();
    } catch (_) {
      // The next edit retries; never lose the text in the editor.
    }
  }

  String _dateLabel(DateTime time) {
    final now = DateTime.now();
    final sameDay = now.year == time.year && now.month == time.month && now.day == time.day;
    if (sameDay) {
      final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
      final minute = time.minute.toString().padLeft(2, '0');
      return '$hour:$minute ${time.hour < 12 ? 'AM' : 'PM'}';
    }
    return '${time.month}/${time.day}/${time.year % 100}';
  }

  List<NoteFile> get _found {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _notes;
    return _notes.where((note) {
      if (note.title.toLowerCase().contains(query) || note.preview.toLowerCase().contains(query)) return true;
      try {
        return note.file.readAsStringSync().toLowerCase().contains(query);
      } catch (_) {
        return false;
      }
    }).toList();
  }

  String get _count => '${_notes.length} ${_notes.length == 1 ? 'Note' : 'Notes'}';

  @override
  Widget build(BuildContext context) {
    final chrome = WindowChrome.maybeOf(context);
    final error = _error;
    return LayoutBuilder(
      builder: (context, constraints) {
        // By the screen's height: the keyboard makes the window shorter.
        _phone = constraints.maxWidth < 560 && MediaQuery.sizeOf(context).height >= 460;
        final Widget body;
        if (error != null) {
          body = Column(
            children: [
              _Toolbar(chrome: chrome, title: 'Notes'),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: MicroColors.subtle, fontSize: 13),
                    ),
                  ),
                ),
              ),
            ],
          );
        } else if (_phone) {
          body = _phoneLayout(chrome);
        } else {
          body = _wideLayout(chrome, constraints.maxWidth);
        }
        return ColoredBox(color: _phone ? Colors.black : const Color(0xFF1E1E20), child: body);
      },
    );
  }

  Widget _wideLayout(WindowChrome? chrome, double width) {
    final current = _current;
    return Row(
      children: [
        SizedBox(
          width: math.min(240.0, width * 0.4),
          child: Glass(
            tint: const Color(0xB81C1B20),
            rim: false,
            sheen: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Toolbar(chrome: chrome, lights: true),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 14, 8),
                  child: Text(_count, style: const TextStyle(color: _secondary, fontSize: 11.5)),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(9, 0, 9, 9),
                    itemCount: _notes.length,
                    itemBuilder: (context, i) => _sidebarRow(_notes[i]),
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(width: 0.8, color: Colors.black.withValues(alpha: 0.7)),
        Expanded(
          child: Column(
            children: [
              _Toolbar(
                chrome: chrome,
                actions: [
                  _ToolbarIcon(
                    icon: CupertinoIcons.trash,
                    tooltip: 'Delete',
                    onTap: current == null ? null : () => _delete(current),
                  ),
                  _ToolbarIcon(
                    icon: CupertinoIcons.checkmark_circle,
                    tooltip: 'Checklist',
                    onTap: current == null ? null : _checklist,
                  ),
                  _ToolbarIcon(icon: CupertinoIcons.square_pencil, tooltip: 'New Note', onTap: _create),
                ],
              ),
              Expanded(child: current == null ? const _NoNote() : _editorPane(current)),
            ],
          ),
        ),
      ],
    );
  }

  void _checklist() {
    _editor.toggleChecklist();
    _editorFocus.requestFocus();
  }

  Widget _sidebarRow(NoteFile note) {
    final selected = identical(note, _current);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(note),
      onSecondaryTapUp: (details) => _noteMenu(note, details.globalPosition),
      onLongPressStart: (details) => _noteMenu(note, details.globalPosition),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? const Color(0x29FFFFFF) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: _noteLabel(note, title: 13, detail: 11.5),
      ),
    );
  }

  Widget _noteLabel(NoteFile note, {required double title, required double detail}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          note.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontSize: title, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: _dateLabel(note.modified),
                style: const TextStyle(color: Color(0xE6EBEBF5)),
              ),
              TextSpan(text: '  ${note.preview}'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _secondary, fontSize: detail),
        ),
      ],
    );
  }

  // ----------------------------------------------------------------- phone

  Widget _phoneLayout(WindowChrome? chrome) {
    final note = _current;
    final reading = _reading && note != null;
    return PopScope(
      canPop: !reading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _toList();
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => SlideTransition(
          position: Tween<Offset>(
            begin: Offset(child.key == const ValueKey<String>('list') ? -0.3 : 1, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
        child: reading ? _phoneNote(chrome, note) : _phoneList(chrome),
      ),
    );
  }

  void _toList() {
    _editorFocus.unfocus();
    _leave();
    _notes.sort((a, b) => b.modified.compareTo(a.modified));
    setState(() => _reading = false);
  }

  Widget _phoneNote(WindowChrome? chrome, NoteFile note) {
    return ColoredBox(
      key: const ValueKey<String>('note'),
      color: Colors.black,
      child: Column(
        children: [
          if (chrome != null)
            PhoneBar(
              chrome: chrome,
              leading: BarPill(
                children: [BarButton(icon: CupertinoIcons.chevron_left, tooltip: 'Notes', color: _yellow, onTap: _toList)],
              ),
              trailing: [
                BarPill(
                  children: [
                    BarButton(
                      icon: CupertinoIcons.checkmark_circle,
                      tooltip: 'Checklist',
                      color: _yellow,
                      size: 21,
                      onTap: _checklist,
                    ),
                    Builder(
                      builder: (context) => BarButton(
                        icon: CupertinoIcons.ellipsis,
                        tooltip: 'More',
                        color: _yellow,
                        size: 21,
                        onTap: () {
                          final box = context.findRenderObject()! as RenderBox;
                          _noteMenu(note, box.localToGlobal(Offset(box.size.width, box.size.height + 4)));
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          Expanded(child: _editorPane(note)),
        ],
      ),
    );
  }

  Widget _phoneList(WindowChrome? chrome) {
    final found = _found;
    return ColoredBox(
      key: const ValueKey<String>('list'),
      color: Colors.black,
      child: Stack(
        children: [
          Column(
            children: [
              if (chrome != null) PhoneBar(chrome: chrome),
              Expanded(
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 96),
                  children: [
                    const Text(
                      'Notes',
                      style: TextStyle(color: Colors.white, fontSize: 33, fontWeight: FontWeight.w700, letterSpacing: -0.4),
                    ),
                    Text(_count, style: const TextStyle(color: _secondary, fontSize: 14)),
                    const SizedBox(height: 12),
                    PhoneSearchField(controller: _search, cursorColor: _yellow, onChanged: (_) => setState(() {})),
                    const SizedBox(height: 18),
                    if (found.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 60),
                        child: Text(
                          _search.text.trim().isEmpty ? 'No Notes' : 'No Results',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _secondary, fontSize: 17),
                        ),
                      )
                    else
                      Material(
                        color: kPhoneGroup,
                        borderRadius: BorderRadius.circular(22),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final note in found) ...[
                              if (note != found.first)
                                const Padding(
                                  padding: EdgeInsets.only(left: 18),
                                  child: Divider(height: 1, thickness: 0.5, color: _hairline),
                                ),
                              Dismissible(
                                key: ValueKey<String>(note.id),
                                direction: DismissDirection.endToStart,
                                onDismissed: (_) => _delete(note),
                                background: const ColoredBox(
                                  color: Color(0xFFFF3B30),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Padding(
                                      padding: EdgeInsets.only(right: 22),
                                      child: Icon(CupertinoIcons.trash, color: Colors.white, size: 22),
                                    ),
                                  ),
                                ),
                                child: GestureDetector(
                                  onSecondaryTapUp: (details) => _noteMenu(note, details.globalPosition),
                                  onLongPressStart: (details) => _noteMenu(note, details.globalPosition),
                                  child: InkWell(
                                    onTap: () {
                                      _open(note);
                                      setState(() => _reading = true);
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: _noteLabel(note, title: 17, detail: 14.5),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            right: 18,
            bottom: 18,
            child: Semantics(
              button: true,
              label: 'New Note',
              child: GestureDetector(
                onTap: _create,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0xF21B1B1E),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8))],
                  ),
                  child: CustomPaint(
                    foregroundPainter: GlassRimPainter(BorderRadius.circular(28), strength: 0.7),
                    child: const SizedBox.square(
                      dimension: 56,
                      child: Icon(CupertinoIcons.square_pencil, color: _yellow, size: 25),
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

  Widget _editorPane(NoteFile note) {
    final time = note.modified;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            '${monthLong(time)} ${time.day}, ${time.year} at ${lockTime(time)} ${meridiem(time)}',
            style: const TextStyle(color: Color(0x66EBEBF5), fontSize: 12.5),
          ),
        ),
        Expanded(
          child: TextField(
            controller: _editor,
            focusNode: _editorFocus,
            onTap: _tappedText,
            maxLines: null,
            expands: true,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [NoteListFormatter()],
            textAlignVertical: TextAlignVertical.top,
            cursorColor: _yellow,
            style: TextStyle(color: const Color(0xFFF5F5F7), fontSize: _phone ? 17 : 15, height: 1.42),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.fromLTRB(_phone ? 20 : 26, 6, _phone ? 20 : 26, 18),
            ),
          ),
        ),
      ],
    );
  }
}

/// A Mac toolbar: empty space moves the window.
class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.chrome, this.lights = false, this.title, this.actions = const <Widget>[]});

  final WindowChrome? chrome;
  final bool lights;
  final String? title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final chrome = this.chrome;
    final title = this.title;
    if (chrome == null && actions.isEmpty) return const SizedBox(height: 12);
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (chrome != null) Positioned.fill(child: chrome.handle(const SizedBox.expand())),
          if (title != null)
            IgnorePointer(
              child: Text(
                title,
                style: const TextStyle(color: Color(0xFFF2F2F4), fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                if (chrome != null && (lights || title != null)) chrome.lights,
                const Spacer(),
                ...actions,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolbarIcon extends StatelessWidget {
  const _ToolbarIcon({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          width: 38,
          height: 34,
          child: Icon(icon, size: 19, color: onTap == null ? const Color(0x40DCDCE0) : const Color(0xFFDCDCE0)),
        ),
      ),
    );
  }
}

class _NoNote extends StatelessWidget {
  const _NoNote();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Text('No Note Selected', style: TextStyle(color: _secondary, fontSize: 15)),
    );
  }
}
