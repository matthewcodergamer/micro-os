import 'dart:io';

import 'package:flutter/services.dart';

import 'linux_runtime.dart';

/// "Smart Mode" for OpenCode: a pack of agent skills and working rules that
/// make any model (DeepSeek V4.1 Flash, GLM, Qwen, Claude, GPT...) plan,
/// verify, debug and review the way strong coding agents do.
///
/// Installing writes the skills to `~/.config/opencode/skills/misty-*/` and a
/// marked section into `~/.config/opencode/AGENTS.md` (OpenCode's global
/// rules). Removing deletes exactly those, leaving the user's own skills and
/// rules alone. Files are written straight into the rootfs, no guest process.
class OpenCodePack {
  OpenCodePack._();

  static const List<String> skills = <String>[
    'misty-plan-first',
    'misty-verify-loop',
    'misty-debugging',
    'misty-code-review',
    'misty-research',
    'misty-context-economy',
    'misty-git-github',
    'misty-big-changes',
    'misty-environment',
  ];

  static const String _configDir = '/root/.config/opencode';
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

  /// Whether Smart Mode is installed in the Linux system.
  static bool isInstalled(LinuxRuntime runtime) {
    final marker = _host(runtime, '$_configDir/skills/${skills.first}/SKILL.md');
    return marker != null && File(marker).existsSync();
  }

  static Future<void> install(LinuxRuntime runtime) async {
    final config = _host(runtime, _configDir);
    if (config == null) throw StateError('Install Linux first.');
    for (final skill in skills) {
      final text = await rootBundle.loadString('assets/opencode-pack/skills/$skill/SKILL.md');
      final file = File('$config/skills/$skill/SKILL.md');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
    final rules = await rootBundle.loadString('assets/opencode-pack/AGENTS.md');
    final agents = File('$config/AGENTS.md');
    final existing = await agents.exists() ? await agents.readAsString() : '';
    final kept = _strip(existing).trimRight();
    final block = '$_begin\n${rules.trim()}\n$_end\n';
    await agents.writeAsString(kept.isEmpty ? block : '$kept\n\n$block');
  }

  static Future<void> remove(LinuxRuntime runtime) async {
    final config = _host(runtime, _configDir);
    if (config == null) return;
    for (final skill in skills) {
      final dir = Directory('$config/skills/$skill');
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    final agents = File('$config/AGENTS.md');
    if (await agents.exists()) {
      final kept = _strip(await agents.readAsString()).trim();
      if (kept.isEmpty) {
        await agents.delete();
      } else {
        await agents.writeAsString('$kept\n');
      }
    }
  }

  /// [text] without the Smart Mode section.
  static String _strip(String text) {
    final start = text.indexOf(_begin);
    if (start < 0) return text;
    final end = text.indexOf(_end, start);
    if (end < 0) return text.substring(0, start);
    return text.substring(0, start) + text.substring(end + _end.length);
  }
}
