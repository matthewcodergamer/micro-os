/// Misty's own scripts inside Linux, taken from the setup script the image is
/// built with (`tool/setup.sh`, bundled in the app).
///
/// An app update keeps the Linux system that is already on the phone, with
/// everything the user installed and saved in it. Without this it would also
/// keep the launchers of the version it was unpacked with, so a fixed Chrome
/// launcher never arrived. These files are Misty's, not the user's: they are
/// brought up to date in place whenever the app starts.
class GuestScripts {
  const GuestScripts._();

  /// Guest path -> whether it is a program.
  static const Map<String, bool> owned = <String, bool>{
    '/usr/local/bin/microos-run': true,
    '/usr/local/bin/microos-app': true,
    '/usr/local/bin/start-browser.sh': true,
    '/usr/local/bin/start-firefox.sh': true,
    '/usr/local/bin/microos-browse': true,
    '/usr/local/bin/microos-browser-control': true,
    '/usr/local/bin/chrome': true,
    '/usr/local/bin/microos-chrome-headless': true,
    '/usr/local/bin/microos-youtube': true,
    '/usr/local/bin/microos-mem': true,
    '/usr/local/bin/microos-jar': true,
    '/usr/local/bin/microos-resize': true,
    '/root/.microos/start-gui.sh': true,
    '/root/.microos/stop-gui.sh': true,
    '/etc/pulse/microos.pa': false,
    '/etc/pulse/client.conf': false,
    '/etc/profile.d/microos.sh': false,
    '/usr/local/share/misty/prompt.sh': false,
  };

  /// The files [setup] writes with `cat > PATH <<'TAG'`, exactly as bash
  /// would write them. Only quoted here-documents count: nothing in them is
  /// expanded.
  static Map<String, String> parse(String setup) {
    final files = <String, String>{};
    final open = RegExp(r"^cat > (/\S+) <<'(\w+)'$");
    final lines = setup.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final match = open.firstMatch(lines[i]);
      if (match == null) continue;
      final end = lines.indexOf(match.group(2)!, i + 1);
      if (end < 0) break;
      files[match.group(1)!] = lines.sublist(i + 1, end).map((line) => '$line\n').join();
      i = end;
    }
    return files;
  }

  static const String _source = '. /usr/local/share/misty/prompt.sh';

  /// Swaps the prompt and banner older versions put in ~/.bashrc for the
  /// current ones. Anything else in the file, and a prompt the user changed,
  /// stays as it is.
  static String updateBashrc(String bashrc) {
    if (bashrc.contains(_source)) return bashrc;
    const oldPrompt = r"export PS1='\[\e[38;5;39m\]\u@microos\[\e[0m\]:\[\e[38;5;114m\]\w\[\e[0m\]\$ '";
    if (!bashrc.contains(oldPrompt)) return bashrc;
    var text = bashrc.replaceFirst(oldPrompt, _source);
    final start = text.indexOf(r'[ -z "$MICROOS_BANNER_SHOWN" ]');
    if (start >= 0) {
      final end = text.indexOf('\n}\n', start);
      if (end >= 0) text = text.replaceRange(start, end + 3, '');
    }
    return text;
  }
}
