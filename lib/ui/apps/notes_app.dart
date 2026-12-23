import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/macos_design.dart';
import '../../core/theme.dart';
import '../../services/linux_runtime.dart';

/// A note stored as a Markdown file.
class NoteFile {
  NoteFile(this.file, this.modified);

  final File file;
  DateTime modified;

  /// Cached first line and second line, so the list never re-reads every
  /// file on each keystroke.
  String title = 'New Note';
  String preview = '';

  String get id => p.basename(file.path);

  void refreshFrom(String text) {
    final lines = text
        .split('\n')
        .map((l) => l.replaceFirst(RegExp(r'^#+\s*'), '').trim())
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
  final TextEditingController _editor = TextEditingController();
  final FocusNode _editorFocus = FocusNode(debugLabel: 'notes editor');
  final List<NoteFile> _notes = <NoteFile>[];
  Directory? _folder;
  NoteFile? _current;
  String? _error;
  Timer? _saveTimer;
  bool _loadingNote = false;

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

  String _preview(NoteFile note) => note.preview;

  String _noteTitle(NoteFile note) => note.title;

  void _open(NoteFile note) {
    _saveNow();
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

  void _create({String initial = '# New Note\n\n'}) {
    final folder = _folder;
    if (folder == null) return;
    _saveNow();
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
      if (_notes.isEmpty) {
        _create();
      } else {
        _open(_notes.first);
      }
    }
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

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return ColoredBox(
        color: MicroColors.panelSolid,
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
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // A short, tiled window keeps the list beside the text instead of
        // stacking a strip that leaves no room to write.
        final wide = constraints.maxWidth >= 560 ||
            (constraints.maxHeight < 360 && constraints.maxWidth >= 380);
        final list = _NoteList(
          notes: _notes,
          current: _current,
          titleOf: _noteTitle,
          previewOf: _preview,
          dateOf: (note) => _dateLabel(note.modified),
          onOpen: _open,
          onDelete: _delete,
          onCreate: _create,
        );
        final editor = _NoteEditor(controller: _editor, focusNode: _editorFocus);
        if (wide) {
          return Row(
            children: [
              SizedBox(width: math.min(230.0, constraints.maxWidth * 0.38), child: list),
              Container(width: 0.8, color: MicroColors.hairline),
              Expanded(child: editor),
            ],
          );
        }
        // Phones: the list collapses into a header strip above the editor.
        return Column(
          children: [
            SizedBox(height: 152, child: list),
            Container(height: 0.8, color: MicroColors.hairline),
            Expanded(child: editor),
          ],
        );
      },
    );
  }
}

class _NoteList extends StatelessWidget {
  const _NoteList({
    required this.notes,
    required this.current,
    required this.titleOf,
    required this.previewOf,
    required this.dateOf,
    required this.onOpen,
    required this.onDelete,
    required this.onCreate,
  });

  final List<NoteFile> notes;
  final NoteFile? current;
  final String Function(NoteFile) titleOf;
  final String Function(NoteFile) previewOf;
  final String Function(NoteFile) dateOf;
  final ValueChanged<NoteFile> onOpen;
  final ValueChanged<NoteFile> onDelete;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Sequoia.sidebarTint,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 4),
            child: Row(
              children: [
                Text(
                  '${notes.length} ${notes.length == 1 ? 'note' : 'notes'}',
                  style: const TextStyle(
                    color: MicroColors.subtle,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'New note',
                  visualDensity: VisualDensity.compact,
                  onPressed: onCreate,
                  icon: const Icon(Icons.edit_square, size: 18, color: Sequoia.yellow),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              itemCount: notes.length,
              itemBuilder: (context, index) {
                final note = notes[index];
                final selected = identical(note, current);
                return GestureDetector(
                  onTap: () => onOpen(note),
                  onSecondaryTap: () => onDelete(note),
                  onLongPress: () => onDelete(note),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xFFB8860B).withValues(alpha: 0.55)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          titleOf(note),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: MicroColors.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${dateOf(note)}  ${previewOf(note)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: MicroColors.subtle, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteEditor extends StatelessWidget {
  const _NoteEditor({required this.controller, required this.focusNode});

  final TextEditingController controller;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF1E1E21),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        maxLines: null,
        expands: true,
        keyboardType: TextInputType.multiline,
        textAlignVertical: TextAlignVertical.top,
        cursorColor: Sequoia.yellow,
        style: const TextStyle(color: MicroColors.text, fontSize: 15, height: 1.45),
        decoration: const InputDecoration(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.fromLTRB(22, 18, 22, 18),
          hintText: 'Start writing…',
          hintStyle: TextStyle(color: MicroColors.subtle),
        ),
      ),
    );
  }
}
