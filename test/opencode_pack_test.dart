import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/opencode_pack.dart';

/// Serves assets straight from the repository, like the APK's bundle would.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final bytes = await File(key).readAsBytes();
    return ByteData.sublistView(bytes);
  }
}

void main() {
  test('every Smart Mode file exists and its folder is bundled', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final (asset, _) in OpenCodePack.files) {
      expect(File(asset).existsSync(), isTrue, reason: '$asset is missing');
      final folder = asset.substring(0, asset.lastIndexOf('/') + 1);
      // Flutter bundles only the folders listed in pubspec.yaml (not their
      // subfolders), so a new skill or folder must be listed there.
      expect(pubspec.contains('    - $folder\n'), isTrue, reason: '$folder is not listed in pubspec.yaml');
    }
    expect(File('assets/opencode-pack/AGENTS.md').existsSync(), isTrue);
  });

  test('every shipped skill, agent and command is installed', () {
    final skills = Directory('assets/opencode-pack/skills')
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split('/').last)
        .toSet();
    expect(OpenCodePack.skills.toSet(), skills);
    final agents = Directory('assets/opencode-pack/agents')
        .listSync()
        .map((f) => f.path.split('/').last.replaceAll('.md', ''))
        .toSet();
    expect(OpenCodePack.agents.toSet(), agents);
    final commands = Directory('assets/opencode-pack/commands')
        .listSync()
        .map((f) => f.path.split('/').last.replaceAll('.md', ''))
        .toSet();
    expect(OpenCodePack.commands.toSet(), commands);
    final tools = Directory('assets/opencode-pack/tools')
        .listSync()
        .map((f) => f.path.split('/').last)
        .toSet();
    expect(OpenCodePack.tools.toSet(), tools);
  });

  test('install writes the pack, replaces the old MCP server and keeps user rules', () async {
    final root = await Directory.systemTemp.createTemp('misty-pack-');
    addTearDown(() => root.delete(recursive: true));
    String host(String guest) => '${root.path}$guest';

    final legacy = File(host('/root/.config/opencode/mcp/misty-think.mjs'));
    await legacy.create(recursive: true);
    final rules = File(host('/root/.config/opencode/AGENTS.md'));
    await rules.writeAsString('# My own rules\n');

    await OpenCodePack.installInto(host, _DiskBundle());

    for (final (_, guest) in OpenCodePack.files) {
      expect(File(host(guest)).existsSync(), isTrue, reason: '$guest not installed');
    }
    expect(legacy.existsSync(), isFalse);
    final smart = File(host('/root/.config/opencode/misty-smart-mode.json')).readAsStringSync();
    expect(smart, contains('/root/.config/opencode/mcp/misty-mind.mjs'));
    final agentsText = rules.readAsStringSync();
    expect(agentsText, startsWith('# My own rules'));
    expect(agentsText, contains('misty_recall'));

    await OpenCodePack.removeFrom(host);
    for (final (_, guest) in OpenCodePack.files) {
      expect(File(host(guest)).existsSync(), isFalse, reason: '$guest not removed');
    }
    expect(rules.readAsStringSync(), '# My own rules\n');
  });
}
