import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../platform/pty.dart';
import 'linux_vm.dart';
import 'web_fs.dart';

/// Maps a guest path (`/root/Notes`) to the file system path that backs it.
typedef GuestPathResolver = String? Function(String guestPath);

const String _esc = '\x1b';
const String _bold = '$_esc[1m';
const String _dim = '$_esc[2m';
const String _reset = '$_esc[0m';
const String _blue = '$_esc[1;34m';
const String _green = '$_esc[1;32m';
const String _red = '$_esc[31m';

/// Commands that need real Linux rather than this small shell.
const Set<String> _linuxOnly = <String>{
  'opencode', 'claude', 'codex', 'gemini', 'apt', 'apt-get', 'sudo', 'python', 'python3', 'pip', 'pip3',
  'node', 'npm', 'npx', 'git', 'gh', 'vim', 'vi', 'nano', 'top', 'htop', 'bash', 'sh', 'make', 'gcc',
  'cargo', 'flutter', 'dart', 'ssh', 'curl', 'wget', 'chromium', 'blender', 'gimp',
};

/// The browser edition's Terminal. It opens the tab's real Linux (see
/// `linux_vm.dart`); where that cannot run, it is a small, honest shell over
/// Misty's browser file system. It speaks the PTY interface, so the real
/// Terminal app drives it unchanged.
class WebShellPty implements Pty {
  WebShellPty({
    required GuestPathResolver hostPath,
    List<String>? argv,
    String home = '/root',
  })  : _hostPath = hostPath,
        _home = home,
        _cwd = home,
        arguments = argv ?? const <String>[] {
    _out = StreamController<Uint8List>(onListen: _start);
  }

  final GuestPathResolver _hostPath;
  final String _home;
  String _cwd;

  @override
  final String executable = 'misty-web-shell';

  @override
  final List<String> arguments;

  late final StreamController<Uint8List> _out;
  final Completer<int> _exit = Completer<int>();

  String _line = '';
  int _cursor = 0;
  final List<String> _history = <String>[];
  int _historyAt = 0;
  String _pendingEscape = '';

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 1;

  int _cols = 80;
  int _rows = 24;

  @override
  void resize(int rows, int cols) {
    if (cols > 0) _cols = cols;
    if (rows > 0) _rows = rows;
    if (_linuxTerminal >= 0) {
      LinuxVm.resize(_linuxTerminal, _rows, _cols);
    } else if (_inLinux) {
      LinuxVm.wants(_rows, _cols);
    }
  }

  // ------------------------------------------------------ real Linux (VM)

  /// True once this Terminal is attached to the tab's real x86-64 Linux:
  /// keys go to the guest's console and its output comes back here.
  bool _inLinux = false;
  final List<void Function()> _linuxOff = <void Function()>[];

  /// The machine's Terminal this window shows, or -1 until Linux is ready.
  int _linuxTerminal = -1;

  /// Coding agents that run in the browser's Linux, started there by its
  /// `misty-agent` command (`web/linux/machine.mjs`).
  static const Set<String> _agents = <String>{'opencode', 'claude'};

  /// Attaches this Terminal to the tab's real Linux, starting it if needed.
  /// [agent] is one of [_agents]: each has a machine of its own, and on
  /// OpenCode's it is already open.
  void _enterLinux({String? agent}) {
    if (!LinuxVm.available) {
      _println('${_red}Real Linux did not load in this browser.$_reset');
      return;
    }
    _inLinux = true;
    final kind = agent ?? 'base';
    if (LinuxVm.status == 'ready' && LinuxVm.covers(kind)) {
      _takeTerminal(agent);
      return;
    }

    if (agent == 'claude') {
      _println('${_dim}Linux is emulated inside this tab, so Claude Code needs minutes for each answer '
          'and about 2 GB of memory. The Android app runs it at full speed.$_reset');
    }
    final name = switch (agent) { 'opencode' => 'OpenCode', 'claude' => 'Claude Code', _ => 'Linux' };
    var waiting = true;
    var downloading = false;
    LinuxVm.wants(_rows, _cols);
    _linuxOff.add(LinuxVm.onStatus((status, detail) {
      switch (status) {
        case 'loading' when detail != null && detail.isNotEmpty:
          if (!downloading) {
            downloading = true;
            _println('$_bold$name$_reset is downloading. This happens\r\nonce; next time it opens from this device.\r\n');
          }
          _emit('\r$_esc[K${linuxProgress(detail, _cols)}');
        case 'booting':
          final waited = detail == null || detail.isEmpty ? '' : ', $detail';
          _emit('\r$_esc[K${_dim}Waking $name$waited$_reset');
        case 'ready' when waiting:
          waiting = false;
          _takeTerminal(agent);
          if (detail == 'offline') _println('\r\n${_red}Linux has no internet: the network proxy did not answer.$_reset');
        case 'failed':
          _leaveLinux();
          _println('\r\n${_red}Linux could not start: ${detail ?? 'unknown error'}$_reset');
          _println('${_dim}This is Misty\'s small built-in shell. Type "linux" to try again.$_reset');
          _emit(_prompt);
      }
    }));
    unawaited(LinuxVm.start(kind: kind).catchError((Object _) {}));
  }

  /// "42% of 95 MB" as a bar that fits a window [cols] wide.
  static String linuxProgress(String detail, int cols) {
    final percent = (int.tryParse(detail.split('%').first) ?? 0).clamp(0, 100);
    final width = (cols - detail.length - 2).clamp(0, 30);
    final done = (width * percent / 100).round();
    return '$_green${'\u2501' * done}$_reset$_dim${'\u2501' * (width - done)}$_reset  $detail';
  }

  /// Shows one of the running machine's Terminals in this window: the one
  /// [agent] is open in, or a free one it is started in.
  void _takeTerminal(String? agent) {
    final terminal = _linuxTerminal = LinuxVm.attach(program: agent);
    _linuxOff.add(() => LinuxVm.detach(terminal));
    final screen = LinuxVm.screen(terminal);
    _emit('\r$_esc[K');
    if (screen.isNotEmpty) _out.add(Uint8List.fromList(screen.codeUnits));
    _linuxOff.add(LinuxVm.onData(terminal, (text) {
      if (!_out.isClosed) _out.add(Uint8List.fromList(text.codeUnits));
    }));
    LinuxVm.resize(terminal, _rows, _cols);
    if (agent != null && LinuxVm.program(terminal) != agent) LinuxVm.run(terminal, 'misty-agent $agent');
  }

  void _leaveLinux() {
    _inLinux = false;
    _linuxTerminal = -1;
    for (final off in _linuxOff) {
      off();
    }
    _linuxOff.clear();
  }

  @override
  void ackRead() {}

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    _leaveLinux();
    _finish(0);
    return true;
  }

  void _emit(String text) {
    if (!_out.isClosed) _out.add(Uint8List.fromList(utf8.encode(text)));
  }

  void _println([String text = '']) => _emit('${text.replaceAll('\n', '\r\n')}\r\n');

  void _finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
    if (!_out.isClosed) _out.close();
  }

  String get _prompt {
    final shown = _cwd == _home ? '~' : (_cwd.startsWith('$_home/') ? '~${_cwd.substring(_home.length)}' : _cwd);
    return '${_green}root@misty$_reset:$_blue$shown$_reset\$ ';
  }

  void _start() {
    final agentAt = arguments.indexOf('misty-agent');
    if (agentAt >= 0 && arguments.length > agentAt + 2) {
      final command = arguments[agentAt + 2];
      if (command == 'claude' && LinuxVm.available && LinuxVm.smallMemory) {
        _println('${_bold}Claude Code in a browser needs 2 to 3 GB of memory.$_reset');
        _println('A phone usually closes the tab before that, so it may reload. Your files are saved.');
        _println('The Android app runs it properly.');
        _println();
        _println('${_dim}Type "$command" to try anyway, or "linux" for Linux with git, Python and Node.$_reset');
        _emit(_prompt);
        return;
      }
      if (_agents.contains(command) && LinuxVm.available) {
        _enterLinux(agent: command);
        return;
      }
      _println('$_bold$command$_reset needs Misty\'s Ubuntu, which runs in the Android app.');
      _println('${_dim}This is Misty\'s small built-in shell instead. Type "help".$_reset');
      _println();
    } else if (LinuxVm.available && !LinuxVm.crashedBefore) {
      _enterLinux();
      return;
    } else {
      _println('${_bold}Misty OS$_reset browser shell. Your files are saved in this browser.');
      _println(LinuxVm.available
          ? '${_dim}Linux did not finish starting last time (the browser may have run out of memory). '
              'Close other tabs and type "linux" to try again.$_reset'
          : '${_dim}Type "help" for commands.$_reset');
    }
    _emit(_prompt);
  }

  // ---------------------------------------------------------------- input

  @override
  void write(Uint8List data) {
    if (_inLinux) {
      // Raw bytes, one char each: the serial line carries UTF-8 untouched.
      if (_linuxTerminal >= 0) LinuxVm.send(_linuxTerminal, String.fromCharCodes(data));
      return;
    }
    var text = _pendingEscape + utf8.decode(data, allowMalformed: true);
    _pendingEscape = '';
    // Bracketed paste markers: the text between them is plain input.
    text = text.replaceAll('$_esc[200~', '').replaceAll('$_esc[201~', '');
    var i = 0;
    while (i < text.length) {
      final ch = text[i];
      if (ch == _esc) {
        final rest = text.substring(i);
        final match = RegExp(r'^\x1b(\[[0-9;?]*[A-Za-z~]|O[A-Za-z])').firstMatch(rest);
        if (match == null) {
          if (rest.length < 6) {
            _pendingEscape = rest;
            return;
          }
          i++;
          continue;
        }
        _handleEscape(match.group(1)!);
        i += match.group(0)!.length;
        continue;
      }
      _handleChar(ch);
      i++;
    }
  }

  void _handleEscape(String seq) {
    switch (seq) {
      case '[A':
      case 'OA':
        _recall(-1);
      case '[B':
      case 'OB':
        _recall(1);
      case '[C':
      case 'OC':
        if (_cursor < _line.length) {
          _emit(_move(_cursor, _cursor + 1));
          _cursor++;
        }
      case '[D':
      case 'OD':
        if (_cursor > 0) {
          _emit(_move(_cursor, _cursor - 1));
          _cursor--;
        }
      case '[H':
      case 'OH':
        _setLine(_line, cursor: 0);
      case '[F':
      case 'OF':
        _setLine(_line);
      case '[3~':
        if (_cursor < _line.length) {
          _setLine(_line.substring(0, _cursor) + _line.substring(_cursor + 1), cursor: _cursor);
        }
    }
  }

  void _handleChar(String ch) {
    final code = ch.codeUnitAt(0);
    if (ch == '\r' || ch == '\n') {
      _emit('\r\n');
      final line = _line;
      _line = '';
      _cursor = 0;
      if (line.trim().isNotEmpty) {
        _history.add(line);
        if (_history.length > 200) _history.removeAt(0);
      }
      _historyAt = _history.length;
      _run(line);
      if (!_exit.isCompleted && !_inLinux) _emit(_prompt);
      return;
    }
    if (code == 127 || code == 8) {
      if (_cursor > 0) _setLine(_line.substring(0, _cursor - 1) + _line.substring(_cursor), cursor: _cursor - 1);
      return;
    }
    if (code == 3) {
      _emit('^C\r\n');
      _line = '';
      _cursor = 0;
      _emit(_prompt);
      return;
    }
    if (code == 4) {
      if (_line.isEmpty) {
        _println('exit');
        _finish(0);
      }
      return;
    }
    if (code == 12) {
      _emit('$_esc[H$_esc[2J$_prompt$_line');
      _cursor = _line.length;
      return;
    }
    if (code == 21) {
      _setLine('', cursor: 0);
      return;
    }
    if (code == 9) {
      _complete();
      return;
    }
    if (code < 32) return;
    _setLine(_line.substring(0, _cursor) + ch + _line.substring(_cursor), cursor: _cursor + 1);
  }

  static final RegExp _ansi = RegExp(r'\x1b\[[0-9;?]*[A-Za-z]');

  int get _promptWidth => _prompt.replaceAll(_ansi, '').length;

  /// Moves the terminal cursor from input offset [from] to [to], following
  /// line wraps.
  String _move(int from, int to) {
    final p = _promptWidth;
    final rowFrom = (p + from) ~/ _cols;
    final rowTo = (p + to) ~/ _cols;
    final up = rowFrom - rowTo;
    final col = (p + to) % _cols;
    return '\r${up > 0 ? '$_esc[${up}A' : (up < 0 ? '$_esc[${-up}B' : '')}${col > 0 ? '$_esc[${col}C' : ''}';
  }

  /// Redraws the input line with [line], cursor at [cursor] (end by default).
  void _setLine(String line, {int? cursor}) {
    final at = (cursor ?? line.length).clamp(0, line.length);
    final old = _cursor;
    final oldLine = _line;
    _line = line;
    _cursor = at;
    // Typing at the end is the common case: just echo the new characters.
    if (old == oldLine.length && at == line.length && line.startsWith(oldLine)) {
      final added = line.substring(oldLine.length);
      _emit(added);
      if ((_promptWidth + line.length) % _cols == 0 && added.isNotEmpty) _emit('\r\n');
      return;
    }
    final out = StringBuffer(_move(old, 0))
      ..write('$_esc[J')
      ..write(line);
    final end = line.length;
    if ((_promptWidth + end) % _cols == 0 && end > 0) out.write('\r\n');
    if (at != end) out.write(_move(end, at));
    _emit(out.toString());
  }

  void _recall(int delta) {
    if (_history.isEmpty) return;
    _historyAt = (_historyAt + delta).clamp(0, _history.length);
    _setLine(_historyAt == _history.length ? '' : _history[_historyAt]);
  }

  void _complete() {
    final before = _line.substring(0, _cursor);
    final start = before.lastIndexOf(' ') + 1;
    final word = before.substring(start);
    final dirPart = word.contains('/') ? word.substring(0, word.lastIndexOf('/') + 1) : '';
    final prefix = word.substring(dirPart.length);
    final host = _hostPath(_resolve(dirPart.isEmpty ? '.' : dirPart));
    if (host == null) return;
    final dir = Directory(host);
    if (!dir.existsSync()) return;
    final matches = <String>[
      for (final e in dir.listSync())
        if (p.posix.basename(e.path).startsWith(prefix)) p.posix.basename(e.path) + (e is Directory ? '/' : ' '),
    ];
    if (matches.isEmpty) return;
    var common = matches.first;
    for (final m in matches.skip(1)) {
      var n = 0;
      while (n < common.length && n < m.length && common[n] == m[n]) {
        n++;
      }
      common = common.substring(0, n);
    }
    if (common.length > prefix.length) {
      final insert = common.substring(prefix.length);
      _setLine(before + insert + _line.substring(_cursor), cursor: _cursor + insert.length);
    } else if (matches.length > 1) {
      _emit('\r\n${matches.map((m) => m.trim()).join('  ')}\r\n$_prompt$_line');
      _cursor = _line.length;
    }
  }

  // -------------------------------------------------------------- commands

  String _resolve(String path) {
    var target = path;
    if (target == '~' || target.startsWith('~/')) target = _home + target.substring(1);
    final abs = p.posix.isAbsolute(target) ? target : p.posix.join(_cwd, target);
    final normal = p.posix.normalize(abs);
    return normal.isEmpty ? '/' : normal;
  }

  String? _host(String path) => _hostPath(_resolve(path));

  /// Splits [line] into words, honouring single and double quotes.
  static List<String> split(String line) {
    final words = <String>[];
    final current = StringBuffer();
    String? quote;
    var inWord = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (quote != null) {
        if (ch == quote) {
          quote = null;
        } else if (ch == '\\' && quote == '"' && i + 1 < line.length) {
          current.write(line[++i]);
        } else {
          current.write(ch);
        }
      } else if (ch == '"' || ch == "'") {
        quote = ch;
        inWord = true;
      } else if (ch == '\\' && i + 1 < line.length) {
        current.write(line[++i]);
        inWord = true;
      } else if (ch == ' ' || ch == '\t') {
        if (inWord) {
          words.add(current.toString());
          current.clear();
          inWord = false;
        }
      } else {
        current.write(ch);
        inWord = true;
      }
    }
    if (inWord) words.add(current.toString());
    return words;
  }

  void _run(String line) {
    for (final part in line.split(RegExp(r'\s*(?:;|&&)\s*'))) {
      if (part.trim().isEmpty) continue;
      try {
        if (!_runOne(part)) break;
      } on FileSystemException catch (e) {
        _println('$_red${e.message}${e.path == null || e.path!.isEmpty ? '' : ': ${_guestOf(e.path!)}'}$_reset');
        break;
      } catch (e) {
        _println('$_red$e$_reset');
        break;
      }
    }
  }

  String _guestOf(String host) {
    final root = _hostPath('/') ?? '';
    if (root.isNotEmpty && host.startsWith(root)) {
      final rest = host.substring(root.length);
      return rest.isEmpty ? '/' : rest;
    }
    return host;
  }

  /// Runs one command. Returns false when it failed (stops `&&` chains).
  bool _runOne(String raw) {
    var words = split(raw);
    if (words.isEmpty) return true;
    String? redirect;
    var append = false;
    final at = words.indexWhere((w) => w == '>' || w == '>>');
    if (at >= 0) {
      if (at + 1 >= words.length) {
        _println('syntax error: missing file after ${words[at]}');
        return false;
      }
      append = words[at] == '>>';
      redirect = words[at + 1];
      words = <String>[...words.take(at), ...words.skip(at + 2)];
    }
    final out = StringBuffer();
    final ok = _command(words.first, words.skip(1).toList(), out);
    final text = out.toString();
    if (redirect != null) {
      final host = _host(redirect);
      if (host == null) {
        _println('cannot write to $redirect');
        return false;
      }
      File(host).writeAsStringSync(text, mode: append ? FileMode.append : FileMode.write);
    } else if (text.isNotEmpty) {
      _emit(text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'));
    }
    return ok;
  }

  bool _command(String name, List<String> args, StringBuffer out) {
    final flags = args.where((a) => a.startsWith('-') && a.length > 1).join();
    final paths = args.where((a) => !a.startsWith('-') || a == '-').toList();
    switch (name) {
      case 'linux':
        _enterLinux();
        return true;
      case 'opencode':
      case 'claude':
        if (LinuxVm.available) {
          _enterLinux(agent: name);
          return true;
        }
        out.writeln('$name: needs Linux, which did not load in this browser.');
        return false;
      case 'help':
        out.writeln('${_bold}Misty browser shell$_reset — commands:');
        out.writeln('  ls [-la] [dir]   cd [dir]      pwd           cat FILE...');
        out.writeln('  echo TEXT        mkdir [-p] D  touch FILE    rm [-r] PATH');
        out.writeln('  mv FROM TO       cp FROM TO    head/tail F   wc FILE');
        out.writeln('  clear  date  whoami  uname  history  df  exit');
        out.writeln('  > and >> redirect output; ; and && chain commands; Tab completes.');
        out.writeln('  linux            real 64-bit Linux (Alpine) in this tab: apk, git, python, node...');
        out.writeln('  opencode, claude start Linux and run the real agent in it');
        return true;
      case 'pwd':
        out.writeln(_cwd);
        return true;
      case 'cd':
        final target = _resolve(paths.isEmpty ? '~' : paths.first);
        final host = _hostPath(target);
        if (host == null || !Directory(host).existsSync()) {
          out.writeln('cd: ${paths.isEmpty ? '~' : paths.first}: No such directory');
          return false;
        }
        _cwd = target;
        return true;
      case 'ls':
        return _ls(paths.isEmpty ? <String>['.'] : paths, all: flags.contains('a'), long: flags.contains('l'), out: out);
      case 'cat':
        if (paths.isEmpty) return true;
        for (final path in paths) {
          final host = _host(path);
          if (host == null || !File(host).existsSync()) {
            out.writeln('cat: $path: No such file');
            return false;
          }
          out.write(File(host).readAsStringSync());
        }
        return true;
      case 'head':
      case 'tail':
        if (paths.isEmpty) return true;
        final host = _host(paths.first);
        if (host == null || !File(host).existsSync()) {
          out.writeln('$name: ${paths.first}: No such file');
          return false;
        }
        final lines = File(host).readAsLinesSync();
        final count = int.tryParse(RegExp(r'-n?(\d+)').firstMatch(flags)?.group(1) ?? '') ?? 10;
        final pick = name == 'head' ? lines.take(count) : lines.skip(lines.length > count ? lines.length - count : 0);
        for (final l in pick) {
          out.writeln(l);
        }
        return true;
      case 'wc':
        if (paths.isEmpty) return true;
        final host = _host(paths.first);
        if (host == null || !File(host).existsSync()) {
          out.writeln('wc: ${paths.first}: No such file');
          return false;
        }
        final text = File(host).readAsStringSync();
        final lines = '\n'.allMatches(text).length;
        final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
        out.writeln('  $lines  $words  ${utf8.encode(text).length} ${paths.first}');
        return true;
      case 'echo':
        out.writeln(args.join(' '));
        return true;
      case 'mkdir':
        for (final path in paths) {
          Directory(_host(path)!).createSync(recursive: flags.contains('p'));
        }
        return true;
      case 'touch':
        for (final path in paths) {
          final file = File(_host(path)!);
          if (file.existsSync()) {
            file.setLastModifiedSync(DateTime.now());
          } else {
            file.createSync();
          }
        }
        return true;
      case 'rm':
      case 'rmdir':
        for (final path in paths) {
          final host = _host(path)!;
          final type = FileSystemEntity.typeSync(host);
          if (type == FileSystemEntityType.notFound) {
            if (!flags.contains('f')) {
              out.writeln('$name: $path: No such file or directory');
              return false;
            }
          } else if (type == FileSystemEntityType.directory) {
            if (name == 'rm' && !flags.contains('r') && !flags.contains('R')) {
              out.writeln('rm: $path: is a directory (use rm -r)');
              return false;
            }
            Directory(host).deleteSync(recursive: name == 'rm');
          } else {
            File(host).deleteSync();
          }
        }
        return true;
      case 'mv':
      case 'cp':
        if (paths.length < 2) {
          out.writeln('usage: $name FROM TO');
          return false;
        }
        final to = _host(paths.last)!;
        for (final from in paths.take(paths.length - 1)) {
          final source = _host(from)!;
          var target = to;
          if (FileSystemEntity.isDirectorySync(to)) target = p.posix.join(to, p.posix.basename(source));
          if (name == 'mv') {
            if (FileSystemEntity.isDirectorySync(source)) {
              Directory(source).renameSync(target);
            } else {
              File(source).renameSync(target);
            }
          } else {
            if (FileSystemEntity.isDirectorySync(source)) {
              out.writeln('cp: $from is a directory (copy folders in Finder)');
              return false;
            }
            File(source).copySync(target);
          }
        }
        return true;
      case 'clear':
        _emit('$_esc[H$_esc[2J');
        return true;
      case 'date':
        out.writeln(DateTime.now().toString());
        return true;
      case 'whoami':
        out.writeln('root');
        return true;
      case 'hostname':
        out.writeln('misty');
        return true;
      case 'uname':
        out.writeln(flags.contains('a') ? 'Misty OS browser edition (web shell)' : 'Misty');
        return true;
      case 'history':
        for (var i = 0; i < _history.length; i++) {
          out.writeln('${(i + 1).toString().padLeft(4)}  ${_history[i]}');
        }
        return true;
      case 'df':
        out.writeln('Browser storage: files are kept in this browser (IndexedDB), up to ${WebFileSystem.maxTotalBytes >> 20} MB.');
        return true;
      case 'exit':
      case 'logout':
        _finish(0);
        return true;
      default:
        if (_linuxOnly.contains(name)) {
          out.writeln('$name: runs in real Linux. Type "linux" to start it in this tab, then run $name there.');
        } else {
          out.writeln('$name: command not found (type "help")');
        }
        return false;
    }
  }

  bool _ls(List<String> paths, {required bool all, required bool long, required StringBuffer out}) {
    var ok = true;
    for (final path in paths) {
      final host = _host(path);
      final type = host == null ? FileSystemEntityType.notFound : FileSystemEntity.typeSync(host);
      if (type == FileSystemEntityType.notFound) {
        out.writeln('ls: $path: No such file or directory');
        ok = false;
        continue;
      }
      if (paths.length > 1) out.writeln('$path:');
      final entries = type == FileSystemEntityType.directory
          ? (Directory(host!).listSync()..sort((a, b) => a.path.compareTo(b.path)))
          : <FileSystemEntity>[File(host!)];
      final shown = entries.where((e) => all || !p.posix.basename(e.path).startsWith('.')).toList();
      if (long) {
        for (final e in shown) {
          final stat = e.statSync();
          final isDir = e is Directory;
          final when = stat.modified;
          final date = '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')} '
              '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
          final name = p.posix.basename(e.path);
          out.writeln('${isDir ? 'd' : '-'}${stat.modeString()}  ${(isDir ? 4096 : stat.size).toString().padLeft(9)}  $date  '
              '${isDir ? '$_blue$name$_reset' : name}');
        }
      } else if (shown.isNotEmpty) {
        out.writeln(shown.map((e) {
          final name = p.posix.basename(e.path);
          return e is Directory ? '$_blue$name$_reset' : name;
        }).join('  '));
      }
    }
    return ok;
  }
}

/// A finished program that prints [text] and exits: what Finder's
/// `microos-finder` helper returns in the browser edition.
class ScriptPty implements Pty {
  ScriptPty(this.text, {this.arguments = const <String>[]}) {
    _out = StreamController<Uint8List>(onListen: () {
      if (text.isNotEmpty) _out.add(Uint8List.fromList(utf8.encode(text)));
      scheduleMicrotask(() {
        _out.close();
        if (!_exit.isCompleted) _exit.complete(0);
      });
    });
  }

  final String text;
  late final StreamController<Uint8List> _out;
  final Completer<int> _exit = Completer<int>();

  @override
  final String executable = 'misty-web';

  @override
  final List<String> arguments;

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 2;

  @override
  void write(Uint8List data) {}

  @override
  void resize(int rows, int cols) {}

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }

  @override
  void ackRead() {}
}
