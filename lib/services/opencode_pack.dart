import 'dart:io';

import 'package:flutter/services.dart';

import 'linux_runtime.dart';

/// "Smart Mode" for OpenCode: the working method of a strong coding agent,
/// packaged for any model (DeepSeek V4.1 Flash, GLM, Qwen, Claude, GPT...).
///
/// Installing writes into the guest's `~/.config/opencode/`:
/// - skills (`skills/misty-*/SKILL.md`): detailed methods loaded on demand;
/// - a marked section of global rules in `AGENTS.md` (always loaded);
/// - two subagents (`agents/`): a fresh-eyes reviewer and a web researcher;
/// - slash commands (`commands/`): /deep, /research, /fresh-eyes, /ci, /shot,
///   /remember;
/// - a plugin (`plugins/`) that shows Playwright screenshots in the Misty
///   Terminal and keeps the user's asks through context compaction;
/// - MCP tools in `misty-smart-mode.json`: misty-think (step-by-step thinking,
///   a local Node server in `mcp/`) and Context7 (current library docs);
/// and `/etc/profile.d/misty-smart-mode.sh`, which loads that file, raises
/// the output-token cap so long reasoning is not cut off, and turns on
/// OpenCode's websearch tool. The reasoning effort itself stays the user's
/// choice (Ctrl+T in OpenCode). Removing deletes exactly those files and the marked
/// section, leaving the user's own skills, agents and rules alone. Files are
/// written straight into the rootfs; no guest process runs.
class OpenCodePack {
  OpenCodePack._();

  static const List<String> skills = <String>[
    'misty-think',
    'misty-deep-think',
    'misty-plan-first',
    'misty-research',
    'misty-verify-loop',
    'misty-tdd',
    'misty-debugging',
    'misty-unstick',
    'misty-screenshots',
    'misty-ui-polish',
    'misty-code-review',
    'misty-subagents',
    'misty-git-github',
    'misty-memory',
    'misty-context-economy',
    'misty-big-changes',
    'misty-environment',
  ];

  static const List<String> agents = <String>['misty-reviewer', 'misty-researcher'];

  static const List<String> commands = <String>[
    'deep',
    'research',
    'fresh-eyes',
    'ci',
    'shot',
    'remember',
  ];

  static const List<String> plugins = <String>['misty-smart-mode.js'];

  /// Local MCP servers (Node, no dependencies) under `mcp/`.
  static const List<String> mcpServers = <String>['misty-think.mjs'];

  static const String _configDir = '/root/.config/opencode';
  static const String _profileGuest = '/etc/profile.d/misty-smart-mode.sh';
  static const String _begin = '<!-- misty-smart-mode:begin -->';
  static const String _end = '<!-- misty-smart-mode:end -->';

  static String? _host(LinuxRuntime runtime, String guestPath) {
    if (!runtime.isReady) return null;
    try {
      return runtime.hostPathForGuest(guestPath);
    } catch (_) {
      return null;
    }
  }

  /// Every file the pack owns, as (asset path, guest path) pairs.
  static List<(String, String)> get files => <(String, String)>[
        for (final skill in skills)
          ('assets/opencode-pack/skills/$skill/SKILL.md', '$_configDir/skills/$skill/SKILL.md'),
        for (final agent in agents)
          ('assets/opencode-pack/agents/$agent.md', '$_configDir/agents/$agent.md'),
        for (final command in commands)
          ('assets/opencode-pack/commands/$command.md', '$_configDir/commands/$command.md'),
        for (final plugin in plugins)
          ('assets/opencode-pack/plugins/$plugin', '$_configDir/plugins/$plugin'),
        for (final server in mcpServers)
          ('assets/opencode-pack/mcp/$server', '$_configDir/mcp/$server'),
        ('assets/opencode-pack/smart-mode.json', '$_configDir/misty-smart-mode.json'),
        ('assets/opencode-pack/profile.sh', _profileGuest),
      ];

  /// Whether Smart Mode is installed in the Linux system.
  static bool isInstalled(LinuxRuntime runtime) {
    final marker = _host(runtime, '$_configDir/skills/${skills.first}/SKILL.md');
    return marker != null && File(marker).existsSync();
  }

  static bool _refreshed = false;

  /// Installs Smart Mode, or refreshes it with this app version's files,
  /// once per app launch after Linux is ready. Errors are left to the next
  /// launch: Smart Mode is an extra, never a reason to block the desktop.
  static Future<void> refresh(LinuxRuntime runtime) async {
    if (_refreshed || !runtime.isReady) return;
    _refreshed = true;
    try {
      await install(runtime);
    } catch (_) {
      _refreshed = false;
    }
  }

  static Future<void> install(LinuxRuntime runtime) async {
    final config = _host(runtime, _configDir);
    if (config == null) throw StateError('Install Linux first.');
    await installInto((guest) => _host(runtime, guest), rootBundle);
  }

  static Future<void> remove(LinuxRuntime runtime) async {
    if (_host(runtime, _configDir) == null) return;
    await removeFrom((guest) => _host(runtime, guest));
  }

  /// Installs the pack, resolving guest paths with [hostPath]. Split out from
  /// [install] so tests can install into a temporary directory.
  static Future<void> installInto(
    String? Function(String guestPath) hostPath,
    AssetBundle bundle,
  ) async {
    for (final (asset, guest) in files) {
      final host = hostPath(guest);
      if (host == null) continue;
      final file = File(host);
      await file.parent.create(recursive: true);
      await file.writeAsString(await bundle.loadString(asset));
    }
    final agentsHost = hostPath('$_configDir/AGENTS.md');
    if (agentsHost == null) return;
    final rules = await bundle.loadString('assets/opencode-pack/AGENTS.md');
    final agentsFile = File(agentsHost);
    final existing = await agentsFile.exists() ? await agentsFile.readAsString() : '';
    final kept = strip(existing).trimRight();
    final block = '$_begin\n${rules.trim()}\n$_end\n';
    await agentsFile.parent.create(recursive: true);
    await agentsFile.writeAsString(kept.isEmpty ? block : '$kept\n\n$block');
  }

  /// Removes exactly the files and rules section that [installInto] wrote.
  static Future<void> removeFrom(String? Function(String guestPath) hostPath) async {
    for (final (_, guest) in files) {
      final host = hostPath(guest);
      if (host == null) continue;
      final file = File(host);
      if (await file.exists()) await file.delete();
    }
    for (final skill in skills) {
      final dir = hostPath('$_configDir/skills/$skill');
      if (dir == null) continue;
      final directory = Directory(dir);
      if (await directory.exists()) await directory.delete(recursive: true);
    }
    final agentsHost = hostPath('$_configDir/AGENTS.md');
    if (agentsHost == null) return;
    final agentsFile = File(agentsHost);
    if (await agentsFile.exists()) {
      final kept = strip(await agentsFile.readAsString()).trim();
      if (kept.isEmpty) {
        await agentsFile.delete();
      } else {
        await agentsFile.writeAsString('$kept\n');
      }
    }
  }

  /// [text] without the Smart Mode section.
  static String strip(String text) {
    final start = text.indexOf(_begin);
    if (start < 0) return text;
    final end = text.indexOf(_end, start);
    if (end < 0) return text.substring(0, start);
    return text.substring(0, start) + text.substring(end + _end.length);
  }
}
