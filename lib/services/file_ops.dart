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

  static Future<void> _run(LinuxRuntime runtime, String script, List<String> args) async {
    final pty = runtime.startShell(
      argv: <String>['/bin/bash', '-lc', script, 'microos-files', ...args],
    );
    final output = BytesBuilder(copy: false);
    final subscription = pty.output.listen(output.add);
    try {
      final code = await pty.exitCode.timeout(const Duration(seconds: 60));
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
