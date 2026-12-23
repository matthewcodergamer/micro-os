import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

/// A command-line coding agent that Misty can install and run in the Linux
/// workstation. Each one is an app (Dock, Launchpad, home screen) that opens
/// a Terminal window running the agent.
class AiAgent {
  const AiAgent({
    required this.id,
    required this.name,
    required this.vendor,
    required this.blurb,
    required this.command,
    required this.installScript,
    required this.binaries,
    required this.badge,
    required this.colors,
    this.updateScript,
    this.signInHint,
  });

  final String id;
  final String name;
  final String vendor;
  final String blurb;

  /// Executable started for a session (looked up on PATH in the guest).
  final String command;

  /// Bash commands that install the agent. They run in a visible terminal.
  final String installScript;

  /// Optional bash commands that update an installed agent.
  final String? updateScript;

  /// Guest paths (relative to `/`) where the executable can appear.
  final List<String> binaries;

  /// Two-letter monogram for the agent tile.
  final String badge;
  final List<Color> colors;

  /// One line printed before the first session explaining how to sign in.
  final String? signInHint;

  /// True when one of [binaries] exists in the extracted guest at
  /// [rootfsPath]. Symlinks are accepted without following them: absolute
  /// targets inside the guest do not resolve from the Android side.
  bool isInstalledIn(String rootfsPath) {
    for (final binary in binaries) {
      final path = p.join(rootfsPath, binary);
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return true;
      }
    }
    return false;
  }

  /// argv for an interactive session in [folder].
  List<String> sessionArgv(String folder) => <String>[
        '/bin/bash',
        '-lc',
        _sessionScript,
        'misty-agent',
        folder,
        command,
      ];

  /// argv that installs (or updates) the agent and then starts it.
  List<String> installArgv(String folder, {bool update = false}) {
    final script = update ? (updateScript ?? installScript) : installScript;
    return <String>[
      '/bin/bash',
      '-lc',
      '$_installPrelude\n$script\n$_installEpilogue',
      'misty-agent',
      folder,
      command,
      name,
    ];
  }
}

const String _pathSetup =
    r'export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$HOME/.npm-global/bin:/usr/local/bin:$PATH"';

/// Runs the agent ($2), after the newest version is in place. OpenCode's own
/// start options come from misty-agent-update, which knows its version.
const String _startAgent = r'''command -v misty-agent-update >/dev/null 2>&1 && misty-agent-update "$2"
if [ "$2" = opencode ]; then opencode $(cat ~/.cache/misty-opencode-flags 2>/dev/null); else "$2"; fi''';

/// $1 = folder, $2 = command. Opens straight into the agent, like an app:
/// no banner, no tips, no "starting" line. When the agent quits, the tab
/// quietly becomes a shell in the same folder.
const String _sessionScript = '''
$_pathSetup
cd -- "\$1" 2>/dev/null || cd "\$HOME"
if ! command -v "\$2" >/dev/null 2>&1; then
  printf '\\n\\033[1m%s is not installed yet.\\033[0m Open it again from Launchpad to install it.\\n\\n' "\$2"
  exec bash -l
fi
$_startAgent
exec bash -l
''';

/// $1 = folder, $2 = command, $3 = display name.
const String _installPrelude = '''
$_pathSetup
cd -- "\$1" 2>/dev/null || cd "\$HOME"
printf '\\033[1mInstalling %s…\\033[0m\\n\\n' "\$3"
misty_install() {
''';

const String _installEpilogue = '''
}
if misty_install; then
  $_pathSetup
  hash -r
  if command -v "\$2" >/dev/null 2>&1; then
    printf '\\n\\033[1;32m%s is ready.\\033[0m Starting it…\\n\\n' "\$3"
    $_startAgent
    exec bash -l
  fi
fi
printf '\\n\\033[1;31m%s could not be installed.\\033[0m Check your connection and try again.\\n' "\$3"
exec bash -l
''';

/// The coding agents Misty offers, OpenCode first (it is pre-installed).
const List<AiAgent> kAiAgents = <AiAgent>[
  AiAgent(
    id: 'opencode',
    name: 'OpenCode',
    vendor: 'sst/opencode',
    blurb: 'Open-source coding agent. Bring any model with /connect.',
    command: 'opencode',
    installScript: 'curl -fsSL https://opencode.ai/install | bash',
    updateScript: 'if command -v opencode >/dev/null 2>&1; then opencode upgrade; '
        'else curl -fsSL https://opencode.ai/install | bash; fi',
    binaries: <String>[
      'root/.opencode/bin/opencode',
      'usr/local/bin/opencode',
      'usr/bin/opencode',
    ],
    badge: 'OC',
    colors: <Color>[Color(0xFF4A4A52), Color(0xFF1B1B1F)],
    signInHint: 'Tip: type /connect to choose a model provider, /sessions to switch sessions.',
  ),
  AiAgent(
    id: 'claude',
    name: 'Claude Code',
    vendor: 'Anthropic',
    blurb: 'Anthropic’s agentic coding tool. Sign in with a Claude plan or API key.',
    command: 'claude',
    installScript: 'curl -fsSL https://claude.ai/install.sh | bash',
    updateScript: 'if command -v claude >/dev/null 2>&1; then claude update; '
        'else curl -fsSL https://claude.ai/install.sh | bash; fi',
    binaries: <String>[
      'root/.local/bin/claude',
      'usr/local/bin/claude',
      'usr/bin/claude',
    ],
    badge: 'CC',
    colors: <Color>[Color(0xFFE3906B), Color(0xFFB4532A)],
    signInHint: 'First run: follow the sign-in link (copy it with long-press), '
        'or set ANTHROPIC_API_KEY.',
  ),
  AiAgent(
    id: 'codex',
    name: 'Codex CLI',
    vendor: 'OpenAI',
    blurb: 'OpenAI’s terminal coding agent, installed with npm.',
    command: 'codex',
    installScript: 'npm install -g @openai/codex',
    updateScript: 'npm install -g @openai/codex@latest',
    binaries: <String>['usr/bin/codex', 'usr/local/bin/codex', 'root/.npm-global/bin/codex'],
    badge: 'CX',
    colors: <Color>[Color(0xFF34C77B), Color(0xFF117A5A)],
  ),
  AiAgent(
    id: 'gemini',
    name: 'Gemini CLI',
    vendor: 'Google',
    blurb: 'Google’s open-source agent for the terminal, installed with npm.',
    command: 'gemini',
    installScript: 'npm install -g @google/gemini-cli',
    updateScript: 'npm install -g @google/gemini-cli@latest',
    binaries: <String>['usr/bin/gemini', 'usr/local/bin/gemini', 'root/.npm-global/bin/gemini'],
    badge: 'GM',
    colors: <Color>[Color(0xFF6E8BFF), Color(0xFF7B4CE0)],
  ),
];

AiAgent? aiAgentById(String id) {
  for (final agent in kAiAgents) {
    if (agent.id == id) return agent;
  }
  return null;
}
