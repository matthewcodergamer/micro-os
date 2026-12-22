import 'dart:async';
import 'dart:io';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../services/linux_runtime.dart';
import '../web/linux_share.dart';
import '../web/linux_vm.dart';
import '../web/web_fs.dart';
import '../web/web_runtime.dart';

/// Opens Misty's saved files from IndexedDB, routes `dart:io` to the browser
/// file system and returns the browser runtime.
Future<LinuxRuntime> createWebRuntime() async {
  final fs = WebFileSystem();
  final store = _WebStore();
  try {
    await store.open();
    fs.restoreEntries(await store.loadAll());
  } catch (error) {
    // Private browsing or a blocked database: work in memory for this visit.
    web.console.warn('Misty OS: files will not be saved ($error)'.toJS);
  }
  IOOverrides.global = WebIOOverrides(fs);
  store.attach(fs);
  final runtime = WebRuntime()..seed();
  LinuxVm.share((guest) => LinuxShare(fs: fs, root: runtime.hostPathForGuest('/root')!, guest: guest));
  return runtime;
}

/// Saves the browser file system in IndexedDB: one record per file or folder
/// (`meta`: `d:<ms>` or `f:<ms>`, `data`: the file's bytes), written shortly
/// after each change so a large folder is never re-serialised as a whole.
class _WebStore {
  static const String _name = 'misty-os';
  static const String _meta = 'meta';
  static const String _data = 'data';

  web.IDBDatabase? _db;
  final Map<String, bool> _dirty = <String, bool>{};
  Timer? _timer;
  WebFileSystem? _fs;

  Future<JSAny?> _await(web.IDBRequest request) {
    final done = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) => done.complete(request.result)).toJS;
    request.onerror = ((web.Event _) => done.completeError(StateError('IndexedDB: ${request.error?.message}'))).toJS;
    return done.future;
  }

  Future<void> open() async {
    final request = web.window.indexedDB.open(_name, 1);
    request.onupgradeneeded = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      if (!db.objectStoreNames.contains(_meta)) db.createObjectStore(_meta);
      if (!db.objectStoreNames.contains(_data)) db.createObjectStore(_data);
    }).toJS;
    _db = (await _await(request))! as web.IDBDatabase;
  }

  Future<List<WebEntry>> loadAll() async {
    final db = _db;
    if (db == null) return const <WebEntry>[];
    final tx = db.transaction(<JSString>[_meta.toJS, _data.toJS].toJS, 'readonly');
    final metaStore = tx.objectStore(_meta);
    final dataStore = tx.objectStore(_data);
    final keys = ((await _await(metaStore.getAllKeys()))! as JSArray<JSAny?>).toDart;
    final values = ((await _await(metaStore.getAll()))! as JSArray<JSAny?>).toDart;
    final dataKeys = ((await _await(dataStore.getAllKeys()))! as JSArray<JSAny?>).toDart;
    final dataValues = ((await _await(dataStore.getAll()))! as JSArray<JSAny?>).toDart;
    final bytes = <String, Uint8List>{};
    for (var i = 0; i < dataKeys.length && i < dataValues.length; i++) {
      final value = dataValues[i];
      if (value == null) continue;
      bytes[(dataKeys[i]! as JSString).toDart] = (value as JSUint8Array).toDart;
    }
    final entries = <WebEntry>[];
    for (var i = 0; i < keys.length && i < values.length; i++) {
      final path = (keys[i]! as JSString).toDart;
      final meta = (values[i]! as JSString).toDart;
      final isDir = meta.startsWith('d:');
      final ms = int.tryParse(meta.substring(2)) ?? 0;
      entries.add(WebEntry(path, isDir, DateTime.fromMillisecondsSinceEpoch(ms), isDir ? null : (bytes[path] ?? Uint8List(0))));
    }
    return entries;
  }

  void attach(WebFileSystem fs) {
    _fs = fs;
    fs.onChange = (path, deep) {
      _dirty[path] = (_dirty[path] ?? false) || deep;
      _timer?.cancel();
      _timer = Timer(const Duration(milliseconds: 600), () => unawaited(_flush()));
    };
    // Save straight away when the tab is hidden: iOS may discard it next.
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.visibilityState == 'hidden') unawaited(_flush());
      }).toJS,
    );
  }

  Future<void> _flush() async {
    final db = _db;
    final fs = _fs;
    if (db == null || fs == null || _dirty.isEmpty) return;
    final dirty = Map<String, bool>.of(_dirty);
    _dirty.clear();
    _timer?.cancel();
    try {
      final tx = db.transaction(<JSString>[_meta.toJS, _data.toJS].toJS, 'readwrite');
      final meta = tx.objectStore(_meta);
      final data = tx.objectStore(_data);
      void remove(String path) {
        meta.delete(path.toJS);
        data.delete(path.toJS);
        final below = web.IDBKeyRange.bound('$path/'.toJS, '$path/￿'.toJS);
        meta.delete(below);
        data.delete(below);
      }

      void put(WebEntry e) {
        meta.put('${e.isDirectory ? 'd' : 'f'}:${e.modified.millisecondsSinceEpoch}'.toJS, e.path.toJS);
        if (e.isDirectory) {
          data.delete(e.path.toJS);
        } else {
          data.put((e.bytes ?? Uint8List(0)).toJS, e.path.toJS);
        }
      }

      // Deletions first, so a move (delete + put) ends with the new copy.
      for (final entry in dirty.entries) {
        if (fs.entryAt(entry.key) == null || entry.value) remove(entry.key);
      }
      for (final entry in dirty.entries) {
        final current = fs.entryAt(entry.key);
        if (current == null) continue;
        for (final folder in fs.ancestors(entry.key)) {
          final saved = fs.entryAt(folder);
          if (saved != null) put(saved);
        }
        if (entry.value) {
          fs.subtree(entry.key).forEach(put);
        } else {
          put(current);
        }
      }
      final done = Completer<void>();
      tx.oncomplete = ((web.Event _) => done.complete()).toJS;
      tx.onerror = ((web.Event _) => done.completeError(StateError('save failed'))).toJS;
      await done.future;
    } catch (error) {
      web.console.warn('Misty OS: could not save files ($error)'.toJS);
    }
  }
}

final Set<String> _frames = <String>{};

/// Shows [url] inside the window. Sites that forbid being framed stay blank;
/// the Browser app offers to open them in a tab.
Widget webIframe(String url) {
  final type = 'misty-frame-${url.hashCode}';
  if (_frames.add(type)) {
    ui_web.platformViewRegistry.registerViewFactory(type, (int viewId) {
      final frame = web.HTMLIFrameElement()
        ..src = url
        ..allow = 'fullscreen; clipboard-write; autoplay'
        ..referrerPolicy = 'no-referrer';
      frame.style
        ..border = '0'
        ..width = '100%'
        ..height = '100%'
        ..backgroundColor = 'white';
      return frame;
    });
  }
  return HtmlElementView(key: ValueKey<String>(type), viewType: type);
}

/// Opens [url] in a new browser tab.
void openInNewTab(String url) {
  web.window.open(url, '_blank');
}

/// In-page deep links: setting the hash to `#open=<app>` opens that app
/// without reloading, so a bookmark, a script or the soak test can switch
/// apps in one long session.
void onOpenLink(void Function(String app) open) {
  web.window.addEventListener(
    'hashchange',
    ((web.Event _) {
      final hash = web.window.location.hash;
      final match = RegExp(r'open=([A-Za-z]+)').firstMatch(hash);
      if (match != null) open(match.group(1)!);
    }).toJS,
  );
}
