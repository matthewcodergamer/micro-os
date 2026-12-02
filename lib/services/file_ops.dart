import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'linux_runtime.dart';

/// File operations behind drag and drop: Trash, moving into folders.
///
/// They run as guest commands (one short PRoot process per drop) so paths on
/// every mount behave like they do in Linux, including the phone's shared
/// storage under /mnt/android. The Trash is the freedesktop one, shared with
/// the Linux file manager: files go to `~/.local/share/Trash/files` with a
/// matching `.trashinfo` so "Restore" works there too.
class FileOps {
  FileOps._();

  static const String trashFiles = '/root/.local/share/Trash/files';
  static const String trashInfo = '/root/.local/share/Trash/info';

  /// Bumped after every change, so Finder and the Dock's Trash can refresh.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Bumped when the Finder clipboard changes (copy/cut/paste).
  static final ValueNotifier<int> clipboardRevision = ValueNotifier<int>(0);

  static List<String> _clipboard = const <String>[];
  static bool _clipboardCut = false;

  static List<String> get clipboard => _clipboard;
  static bool get clipboardIsCut => _clipboardCut;
  static bool get clipboardHasFiles => _clipboard.isNotEmpty;

  static void putOnClipboard(List<String> paths, {required bool cut}) {
    _clipboard = List<String>.unmodifiable(paths);
    _clipboardCut = cut;
    clipboardRevision.value++;
  }

  static void clearClipboard() {
    if (_clipboard.isEmpty) return;
    _clipboard = const <String>[];
    _clipboardCut = false;
    clipboardRevision.value++;
  }


  static Future<void> _run(LinuxRuntime runtime, String script, List<String> args) async {
    final pty = runtime.startShell(
      argv: <String>['/bin/bash', '-lc', script, 'microos-files', ...args],
    );
    final output = BytesBuilder(copy: false);
    final subscription = pty.output.listen(output.add);
    try {
      final code = await pty.exitCode.timeout(const Duration(minutes: 10));
      final message = utf8.decode(output.takeBytes(), allowMalformed: true).trim();
      if (code != 0) {
        throw StateError(message.isEmpty ? 'The file operation failed.' : message);
      }
    } finally {
      await subscription.cancel();
      pty.kill();
      revision.value++;
    }
  }

  /// Moves [paths] to the Trash, never overwriting an earlier trashed item.
  static Future<void> moveToTrash(LinuxRuntime runtime, List<String> paths) {
    if (paths.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
set -e
files=/root/.local/share/Trash/files
info=/root/.local/share/Trash/info
mkdir -p "$files" "$info"
for src in "$@"; do
  [ -e "$src" ] || [ -L "$src" ] || continue
  name="$(basename -- "$src")"
  target="$name"
  n=2
  while [ -e "$files/$target" ] || [ -L "$files/$target" ] || [ -e "$info/$target.trashinfo" ]; do
    target="$name $n"; n=$((n + 1))
  done
  printf '[Trash Info]\nPath=%s\nDeletionDate=%s\n' "$(realpath -s -- "$src")" "$(date +%Y-%m-%dT%H:%M:%S)" > "$info/$target.trashinfo"
  mv -- "$src" "$files/$target"
done
''', paths);
  }

  /// Moves [paths] into [folder], renaming ("name 2") instead of replacing.
  static Future<void> moveInto(LinuxRuntime runtime, List<String> paths, String folder) {
    final sources = paths.where((p) => p != folder && !folder.startsWith('$p/')).toList();
    if (sources.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
set -e
dest="$1"; shift
[ -d "$dest" ] || { echo "Not a folder: $dest" >&2; exit 1; }
for src in "$@"; do
  [ -e "$src" ] || [ -L "$src" ] || continue
  [ "$(dirname -- "$src")" = "$dest" ] && continue
  name="$(basename -- "$src")"
  target="$name"
  n=2
  while [ -e "$dest/$target" ] || [ -L "$dest/$target" ]; do
    base="${name%.*}"; ext="${name##*.}"
    if [ "$base" != "$name" ] && [ -n "$base" ]; then target="$base $n.$ext"; else target="$name $n"; fi
    n=$((n + 1))
  done
  mv -- "$src" "$dest/$target"
done
''', <String>[folder, ...sources]);
  }

  /// Copies [paths] into [folder], renaming ("name (2)") instead of replacing.
  static Future<void> copyInto(LinuxRuntime runtime, List<String> paths, String folder) {
    final sources = paths.where((p) => p != folder && !folder.startsWith('$p/')).toList();
    if (sources.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
set -e
dest="$1"; shift
[ -d "$dest" ] || { echo "Not a folder: $dest" >&2; exit 1; }
for src in "$@"; do
  [ -e "$src" ] || [ -L "$src" ] || continue
  name="$(basename -- "$src")"
  target="$name"
  n=2
  while [ -e "$dest/$target" ] || [ -L "$dest/$target" ]; do
    base="${name%.*}"; ext="${name##*.}"
    if [ "$base" != "$name" ] && [ -n "$base" ]; then target="$base ($n).$ext"; else target="$name ($n)"; fi
    n=$((n + 1))
  done
  cp -a -- "$src" "$dest/$target"
done
''', <String>[folder, ...sources]);
  }

  /// Duplicates files or folders next to themselves, Finder-style.
  static Future<void> duplicate(LinuxRuntime runtime, List<String> paths) {
    if (paths.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
set -e
for src in "$@"; do
  [ -e "$src" ] || [ -L "$src" ] || continue
  dir="$(dirname -- "$src")"
  name="$(basename -- "$src")"
  base="${name%.*}"; ext="${name##*.}"
  if [ "$base" != "$name" ] && [ -n "$base" ]; then stem="$base copy"; suffix=".$ext"; else stem="$name copy"; suffix=""; fi
  target="$dir/$stem$suffix"
  n=2
  while [ -e "$target" ] || [ -L "$target" ]; do target="$dir/$stem $n$suffix"; n=$((n + 1)); done
  cp -a -- "$src" "$target"
done
''', paths);
  }

  /// Creates an empty file, refusing to replace one that exists.
  static Future<void> createFile(LinuxRuntime runtime, String path) {
    return _run(runtime, r'''
if [ -e "$1" ] || [ -L "$1" ]; then
  echo "A file with that name already exists." >&2
  exit 1
fi
: > "$1"
''', <String>[path]);
  }

  /// Puts trashed items (names inside the Trash) back where they were
  /// deleted from, as recorded in their `.trashinfo`, never overwriting.
  static Future<void> restoreFromTrash(LinuxRuntime runtime, List<String> names) {
    if (names.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
set -e
files=/root/.local/share/Trash/files
info=/root/.local/share/Trash/info
for name in "$@"; do
  case "$name" in */*|''|.|..) continue ;; esac
  src="$files/$name"
  [ -e "$src" ] || [ -L "$src" ] || continue
  raw="$(sed -n 's/^Path=//p' "$info/$name.trashinfo" 2>/dev/null | head -n 1)"
  # Paths in .trashinfo may be URL-encoded (%20 for a space).
  dest="$(printf '%b' "$(printf '%s' "$raw" | sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')")"
  [ -n "$dest" ] || dest="/root/$name"
  mkdir -p -- "$(dirname -- "$dest")"
  target="$dest"
  n=2
  while [ -e "$target" ] || [ -L "$target" ]; do target="$dest $n"; n=$((n + 1)); done
  mv -- "$src" "$target"
  rm -f -- "$info/$name.trashinfo"
done
''', names);
  }

  /// Deletes single items from the Trash for good.
  static Future<void> deleteFromTrash(LinuxRuntime runtime, List<String> names) {
    if (names.isEmpty) return Future<void>.value();
    return _run(runtime, r'''
files=/root/.local/share/Trash/files
info=/root/.local/share/Trash/info
for name in "$@"; do
  case "$name" in */*|''|.|..) continue ;; esac
  rm -rf -- "$files/$name"
  rm -f -- "$info/$name.trashinfo"
done
''', names);
  }

  /// Where a trashed item came from and when it was deleted, read from its
  /// `.trashinfo` on the Android side (no guest process).
  static ({String? path, DateTime? deleted}) trashInfoFor(LinuxRuntime runtime, String name) {
    try {
      final host = runtime.hostPathForGuest('$trashInfo/$name.trashinfo');
      if (host == null) return (path: null, deleted: null);
      final file = File(host);
      if (!file.existsSync()) return (path: null, deleted: null);
      String? path;
      DateTime? deleted;
      for (final line in file.readAsLinesSync()) {
        if (line.startsWith('Path=')) {
          final raw = line.substring(5);
          try {
            path = Uri.decodeComponent(raw);
          } catch (_) {
            path = raw;
          }
        } else if (line.startsWith('DeletionDate=')) {
          deleted = DateTime.tryParse(line.substring(13));
        }
      }
      return (path: path, deleted: deleted);
    } catch (_) {
      return (path: null, deleted: null);
    }
  }

  /// Makes sure the Trash folders exist, so opening an empty Trash shows an
  /// empty Trash rather than "folder not found".
  static void ensureTrash(LinuxRuntime runtime) {
    for (final guest in <String>[trashFiles, trashInfo]) {
      try {
        final host = runtime.hostPathForGuest(guest);
        if (host != null) Directory(host).createSync(recursive: true);
      } catch (_) {}
    }
  }

  /// Deletes everything in the Trash for good.
  static Future<void> emptyTrash(LinuxRuntime runtime) {
    return _run(runtime, r'''
rm -rf -- /root/.local/share/Trash/files /root/.local/share/Trash/info
mkdir -p /root/.local/share/Trash/files /root/.local/share/Trash/info
''', const <String>[]);
  }

  /// Whether the Trash holds anything, read straight from the rootfs (no
  /// guest process), for the Dock's empty/full Trash icon.
  static bool trashHasItems(LinuxRuntime runtime) {
    if (!runtime.isReady) return false;
    try {
      final host = runtime.hostPathForGuest(trashFiles);
      if (host == null) return false;
      final dir = Directory(host);
      if (!dir.existsSync()) return false;
      return dir.listSync(followLinks: false).isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}
