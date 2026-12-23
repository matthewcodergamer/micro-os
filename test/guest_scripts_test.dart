import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/guest_scripts.dart';

void main() {
  final setup = File('tool/setup.sh').readAsStringSync();

  test('every script Misty owns is written by setup.sh, in full', () {
    final files = GuestScripts.parse(setup);
    for (final path in GuestScripts.owned.keys) {
      expect(files, contains(path), reason: path);
    }
    // The browser launcher holds a here-document of its own.
    expect(files['/usr/local/bin/start-browser.sh'], contains('BOOKMARKS'));
    expect(files['/usr/local/bin/start-browser.sh'], endsWith('\n'));
    expect(files['/usr/local/bin/microos-app'], startsWith('#!'));
  });

  test('programs are valid bash', () {
    final files = GuestScripts.parse(setup);
    for (final path in <String>[
      '/usr/local/bin/start-browser.sh',
      '/usr/local/bin/microos-app',
      '/root/.microos/start-gui.sh',
      '/usr/local/share/misty/prompt.sh',
    ]) {
      final file = File('${Directory.systemTemp.createTempSync('misty').path}/script')
        ..writeAsStringSync(files[path]!);
      final result = Process.runSync('bash', <String>['-n', file.path]);
      expect(result.exitCode, 0, reason: '$path: ${result.stderr}');
    }
  });

  test('an old .bashrc gets the new prompt, and only that', () {
    const old = r'''
alias mine='echo hi'
export PS1='\[\e[38;5;39m\]\u@microos\[\e[0m\]:\[\e[38;5;114m\]\w\[\e[0m\]\$ '
command -v microos-mem >/dev/null && :
[ -z "$MICROOS_BANNER_SHOWN" ] && [ -n "$PS1" ] && {
  export MICROOS_BANNER_SHOWN=1
  printf '\n  MicroOS\n'
}
export AFTER=1
''';
    final updated = GuestScripts.updateBashrc(old);
    expect(updated, contains("alias mine='echo hi'"));
    expect(updated, contains('. /usr/local/share/misty/prompt.sh'));
    expect(updated, contains('export AFTER=1'));
    expect(updated, isNot(contains('MICROOS_BANNER_SHOWN')));
    expect(GuestScripts.updateBashrc(updated), updated);
    // A prompt the user set is left alone.
    const own = "export PS1='mine> '\n";
    expect(GuestScripts.updateBashrc(own), own);
  });
}
