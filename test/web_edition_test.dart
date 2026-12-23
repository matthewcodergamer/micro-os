import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/direct_file_ops.dart';
import 'package:micro_os/web/linux_share.dart';
import 'package:micro_os/web/web_fs.dart';
import 'package:micro_os/web/web_runtime.dart';
import 'package:micro_os/web/web_shell.dart';

/// The browser edition's file system, shell and runtime, run on the VM with
/// the same IOOverrides the web build installs.
void main() {
  late WebFileSystem fs;

  Future<T> inBrowserFs<T>(Future<T> Function() body) =>
      IOOverrides.runWithIOOverrides(body, WebIOOverrides(fs));

  setUp(() => fs = WebFileSystem());

  test('dart:io File and Directory work on the browser file system', () async {
    await inBrowserFs(() async {
      Directory('/home/me/notes').createSync(recursive: true);
      File('/home/me/notes/a.txt').writeAsStringSync('hello');
      await File('/home/me/notes/b.txt').writeAsString('world');
      expect(File('/home/me/notes/a.txt').readAsStringSync(), 'hello');
      expect(Directory('/home/me/notes').listSync().map((e) => e.path).toSet(),
          {'/home/me/notes/a.txt', '/home/me/notes/b.txt'});
      expect(FileSystemEntity.isDirectorySync('/home/me'), isTrue);
      expect(File('/home/me/notes/a.txt').statSync().size, 5);
      Directory('/home/me/notes').renameSync('/home/me/archive');
      expect(File('/home/me/archive/b.txt').readAsStringSync(), 'world');
      expect(Directory('/home/me/notes').existsSync(), isFalse);
      expect(() => Directory('/home/me/archive').deleteSync(), throwsA(isA<FileSystemException>()));
      Directory('/home/me/archive').deleteSync(recursive: true);
      expect(fs.totalBytes, 0);
      expect(() => File('/missing/x').readAsStringSync(), throwsA(isA<PathNotFoundException>()));
    });
  });

  test('files over the browser limit are refused instead of crashing the tab', () async {
    await inBrowserFs(() async {
      expect(() => File('/big.bin').writeAsBytesSync(Uint8List(WebFileSystem.maxFileBytes + 1)),
          throwsA(isA<FileSystemException>()));
      expect(File('/big.bin').existsSync(), isFalse);
    });
  });

  test('saved entries restore the same tree, and changes are reported', () async {
    final changes = <String>[];
    fs.onChange = (path, deep) => changes.add('$path${deep ? ' (deep)' : ''}');
    await inBrowserFs(() async {
      Directory('/r/Docs').createSync(recursive: true);
      File('/r/Docs/x.md').writeAsStringSync('# x');
      File('/r/Docs/x.md').renameSync('/r/y.md');
    });
    expect(changes, containsAll(<String>['/r/Docs/x.md', '/r/Docs/x.md (deep)', '/r/y.md (deep)']));
    final copy = WebFileSystem()..restoreEntries(fs.subtree('/').toList());
    expect(utf8.decode(copy.readFile('/r/y.md')), '# x');
    expect(copy.typeOf('/r/Docs'), FileSystemEntityType.directory);
    expect(copy.totalBytes, 3);
  });

  Future<String> drive(WebShellPty shell, List<String> lines) async {
    final out = StringBuffer();
    final sub = shell.output.listen((b) => out.write(utf8.decode(b)));
    await Future<void>.delayed(Duration.zero);
    for (final line in lines) {
      shell.write(Uint8List.fromList(utf8.encode('$line\r')));
    }
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    return out.toString();
  }

  test('Finder and the browser Linux share one folder', () async {
    await inBrowserFs(() async {
      Directory('/g/root/Documents').createSync(recursive: true);
      Directory('/g/root/.local/share/Trash/files').createSync(recursive: true);
      File('/g/root/Documents/plan.txt').writeAsStringSync('v1');
      final saved = <String>[];
      fs.onChange = (path, _) => saved.add(path);
      final guest = _FakeGuest();
      final share = LinuxShare(fs: fs, root: '/g/root', guest: guest);

      await share.fill();
      expect(guest.files.keys, unorderedEquals(<String>['Documents', 'Documents/plan.txt']));

      // Misty to Linux: an edit, a new folder with a file, a move, a delete.
      File('/g/root/Documents/plan.txt').writeAsStringSync('v2');
      Directory('/g/root/site').createSync();
      File('/g/root/site/index.html').writeAsStringSync('<h1>');
      await share.sync();
      expect(utf8.decode(guest.files['Documents/plan.txt']!), 'v2');
      expect(guest.files, contains('site/index.html'));
      Directory('/g/root/site').renameSync('/g/root/web');
      File('/g/root/Documents/plan.txt').deleteSync();
      await share.sync();
      expect(guest.files.keys, unorderedEquals(<String>['Documents', 'web', 'web/index.html']));

      // Linux to Misty: saved in the browser, and not sent back.
      saved.clear();
      guest.writes = 0;
      guest.changes = <ShareChange>[
        const ShareChange.directory('app'),
        ShareChange.file('app/main.py', Uint8List.fromList(utf8.encode('print(1)'))),
        const ShareChange.gone('web/index.html'),
      ];
      await share.sync();
      await share.sync();
      expect(File('/g/root/app/main.py').readAsStringSync(), 'print(1)');
      expect(File('/g/root/web/index.html').existsSync(), isFalse);
      expect(saved, contains('/g/root/app/main.py'));
      expect(guest.writes, 0);

      // Both sides changed one file: Misty's version stays.
      File('/g/root/app/main.py').writeAsStringSync('print(2)');
      guest.changes = <ShareChange>[ShareChange.file('app/main.py', Uint8List.fromList(utf8.encode('print(3)')))];
      await share.sync();
      expect(File('/g/root/app/main.py').readAsStringSync(), 'print(2)');
      expect(utf8.decode(guest.files['app/main.py']!), 'print(2)');

      // A file this browser cannot hold is reported, not fatal.
      guest.changes = <ShareChange>[ShareChange.file('big.bin', Uint8List(WebFileSystem.maxFileBytes + 1))];
      await share.sync();
      expect(share.problem, contains('at most'));
    });
  });

  test('the browser shell runs file commands on the same files', () async {
    await inBrowserFs(() async {
      Directory('/g/root').createSync(recursive: true);
      final shell = WebShellPty(hostPath: (guest) => '/g$guest');
      final out = await drive(shell, <String>[
        'mkdir -p projects/site',
        'echo "hi there" > projects/site/index.txt',
        'cat projects/site/index.txt',
        'ls projects',
        'cd projects/site && pwd',
        'opencode',
      ]);
      expect(File('/g/root/projects/site/index.txt').readAsStringSync(), 'hi there\n');
      expect(out, contains('hi there'));
      expect(out, contains('site'));
      expect(out, contains('/root/projects/site'));
      // No browser in a unit test, so no in-tab Linux to run it in.
      expect(out, contains('opencode: needs Linux, which did not load in this browser.'));
    });
  });

  test('typing past the edge of a narrow terminal echoes each key once', () async {
    await inBrowserFs(() async {
      Directory('/g/root').createSync(recursive: true);
      final shell = WebShellPty(hostPath: (guest) => '/g$guest')..resize(10, 20);
      final out = StringBuffer();
      final sub = shell.output.listen((b) => out.write(utf8.decode(b)));
      await Future<void>.delayed(Duration.zero);
      final banner = out.length;
      for (final ch in 'mkdir saved-check && echo hello'.split('')) {
        shell.write(Uint8List.fromList(utf8.encode(ch)));
      }
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      final typed = out.toString().substring(banner).replaceAll('\r\n', '');
      expect(typed, 'mkdir saved-check && echo hello');
    });
  });

  test('shell words honour quotes', () {
    expect(WebShellPty.split('echo "a b" \'c d\' e\\ f'), <String>['echo', 'a b', 'c d', 'e f']);
  });

  test('the browser runtime seeds a home, lists it for Finder and runs the Trash in Dart', () async {
    await inBrowserFs(() async {
      final runtime = WebRuntime()..seed();
      expect(runtime.runsGuestScripts, isFalse);
      final welcome = runtime.hostPathForGuest('/root/Documents/Welcome.txt')!;
      expect(File(welcome).existsSync(), isTrue);

      final listing = runtime.startShell(argv: <String>[
        '/bin/bash', '-lc', 'find -- "\$1" -mindepth 1 -maxdepth 1', 'microos-finder', '/root/Documents',
      ]);
      final text = utf8.decode(await listing.output.expand((b) => b).toList());
      expect(text, contains('Welcome.txt'));

      DirectFileOps.moveToTrash(runtime, <String>['/root/Documents/Welcome.txt']);
      expect(File(welcome).existsSync(), isFalse);
      DirectFileOps.restoreFromTrash(runtime, <String>['Welcome.txt']);
      expect(File(welcome).existsSync(), isTrue);
      DirectFileOps.mkdir(runtime, '/root/Documents/New');
      expect(() => DirectFileOps.mkdir(runtime, '/root/Documents/New'), throwsStateError);
    });
  });

  test('the download bar fits the window and fills up', () {
    String plain(String text) => text.replaceAll(RegExp('\x1b\\[[0-9;]*m'), '');
    expect(plain(WebShellPty.linuxProgress('0% of 95 MB', 49)), '${'\u2501' * 30}  0% of 95 MB');
    expect(plain(WebShellPty.linuxProgress('42% of 95 MB', 30)).length, 30);
    expect(plain(WebShellPty.linuxProgress('100% of 95 MB', 10)), '  100% of 95 MB');
    expect(WebShellPty.linuxProgress('50% of 95 MB', 49), contains('\x1b[1;32m${'\u2501' * 15}\x1b[0m'));
  });
}

class _FakeGuest implements ShareGuest {
  final Map<String, Uint8List?> files = <String, Uint8List?>{};
  List<ShareChange> changes = <ShareChange>[];
  int writes = 0;

  @override
  Future<void> write(String path, Uint8List? data) async {
    writes++;
    files[path] = data;
  }

  @override
  void remove(String path) => files.removeWhere((name, _) => name == path || name.startsWith('$path/'));

  @override
  Future<List<ShareChange>> poll() async {
    final result = changes;
    changes = <ShareChange>[];
    return result;
  }
}
