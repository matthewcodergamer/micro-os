import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/ai_agents.dart';
import '../../core/macos_design.dart';
import '../../core/theme.dart';
import '../../services/linux_runtime.dart';
import '../../services/settings_store.dart';
import 'terminal_app.dart';

/// AI Hub: one place to install, update and run coding agents (OpenCode,
/// Claude Code, Codex, Gemini) inside the Linux workstation. Every agent run
/// is its own session tab, so several conversations can run side by side.
class AiHubApp extends StatefulWidget {
  const AiHubApp({super.key, required this.runtime, required this.settings});

  final LinuxRuntime runtime;
  final SettingsStore settings;

  @override
  State<AiHubApp> createState() => _AiHubAppState();
}

class _AiHubAppState extends State<AiHubApp> {
  final TerminalTabsController _sessions = TerminalTabsController();
  final Map<String, int> _sessionCounts = <String, int>{};
  String _folder = '/root';
  List<String> _folders = const <String>['/root'];
  Map<String, bool> _installed = const <String, bool>{};
  DateTime _lastScan = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _sessions.addListener(_onSessionsChanged);
    _scan(force: true);
  }

  @override
  void dispose() {
    _sessions.removeListener(_onSessionsChanged);
    _sessions.dispose();
    super.dispose();
  }

  void _onSessionsChanged() {
    if (!mounted) return;
    // A finished install changes what is installed; rescan cheaply.
    _scan();
    setState(() {});
  }

  String? get _rootfs {
    if (!widget.runtime.isReady) return null;
    try {
      return widget.runtime.rootfsPath;
    } catch (_) {
      return null;
    }
  }

  /// Checks installed agents and lists project folders straight from the
  /// extracted guest filesystem: a few stat calls, no Linux process.
  void _scan({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastScan) < const Duration(seconds: 2)) return;
    _lastScan = now;
    final rootfs = _rootfs;
    if (rootfs == null) {
      _installed = const <String, bool>{};
      return;
    }
    _installed = <String, bool>{
      for (final agent in kAiAgents) agent.id: agent.isInstalledIn(rootfs),
    };
    final folders = <String>['/root'];
    for (final parent in const <String>['Projects', 'projects', 'code', 'src']) {
      final dir = Directory(p.join(rootfs, 'root', parent));
      if (!dir.existsSync()) continue;
      folders.add('/root/$parent');
      try {
        final children = dir
            .listSync(followLinks: false)
            .whereType<Directory>()
            .map((d) => '/root/$parent/${p.basename(d.path)}')
            .where((path) => !p.basename(path).startsWith('.'))
            .toList()
          ..sort();
        folders.addAll(children.take(40));
      } catch (_) {}
    }
    _folders = folders;
    if (!_folders.contains(_folder)) {
      _folder = _folders.contains('/root/Projects') ? '/root/Projects' : '/root';
    }
  }

  void _start(AiAgent agent, {bool install = false, bool update = false}) {
    final count = (_sessionCounts[agent.id] ?? 0) + 1;
    _sessionCounts[agent.id] = count;
    final folderName = _folder == '/root' ? '~' : p.basename(_folder);
    final title = install
        ? 'Installing ${agent.name}'
        : update
            ? 'Updating ${agent.name}'
            : count == 1
                ? '${agent.name} · $folderName'
                : '${agent.name} $count · $folderName';
    _sessions.openTab(
      title: title,
      argv: install || update
          ? agent.installArgv(_folder, update: update)
          : agent.sessionArgv(_folder),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _scan();
    final hasSessions = _sessions.tabCount > 0;
    return ColoredBox(
      color: const Color(0xFF0D0F14),
      child: Column(
        children: [
          _AgentBar(
            installed: _installed,
            folder: _folder,
            folders: _folders,
            compact: hasSessions,
            onFolder: (folder) => setState(() => _folder = folder),
            onOpen: (agent) => _start(agent),
            onInstall: (agent) => _start(agent, install: true),
          ),
          Expanded(
            child: TerminalTabsApp(
              runtime: widget.runtime,
              settings: widget.settings,
              controller: _sessions,
              keepOneTab: false,
              emptyBuilder: (context) => _Welcome(
                installed: _installed,
                folder: _folder,
                linuxReady: widget.runtime.isReady,
                onOpen: (agent) => _start(agent),
                onInstall: (agent) => _start(agent, install: true),
                onUpdate: (agent) => _start(agent, update: true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Toolbar with one chip per agent and the working-folder picker.
class _AgentBar extends StatelessWidget {
  const _AgentBar({
    required this.installed,
    required this.folder,
    required this.folders,
    required this.compact,
    required this.onFolder,
    required this.onOpen,
    required this.onInstall,
  });

  final Map<String, bool> installed;
  final String folder;
  final List<String> folders;
  final bool compact;
  final ValueChanged<String> onFolder;
  final ValueChanged<AiAgent> onOpen;
  final ValueChanged<AiAgent> onInstall;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF23232A), Color(0xFF1A1A1F)],
        ),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.07), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          _FolderPicker(folder: folder, folders: folders, onChanged: onFolder),
          const SizedBox(width: 6),
          Container(width: 0.8, height: 22, color: Colors.white12),
          const SizedBox(width: 6),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final agent in kAiAgents)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _AgentChip(
                      agent: agent,
                      installed: installed[agent.id] ?? false,
                      onTap: () => (installed[agent.id] ?? false)
                          ? onOpen(agent)
                          : onInstall(agent),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderPicker extends StatelessWidget {
  const _FolderPicker({
    required this.folder,
    required this.folders,
    required this.onChanged,
  });

  final String folder;
  final List<String> folders;
  final ValueChanged<String> onChanged;

  String _label(String path) => path == '/root' ? '~ Home' : path.replaceFirst('/root', '~');

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Working folder for new sessions',
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final path in folders)
          CheckedPopupMenuItem<String>(
            value: path,
            checked: path == folder,
            child: Text(_label(path), overflow: TextOverflow.ellipsis),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder_open_rounded, size: 15, color: Sequoia.blue),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                _label(folder),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: MicroColors.text, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.expand_more_rounded, size: 16, color: MicroColors.subtle),
          ],
        ),
      ),
    );
  }
}

class _AgentChip extends StatelessWidget {
  const _AgentChip({required this.agent, required this.installed, required this.onTap});

  final AiAgent agent;
  final bool installed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: installed ? 'New ${agent.name} session' : 'Install ${agent.name}',
      child: Material(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 5, 10, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AgentBadge(agent: agent, size: 22),
                const SizedBox(width: 7),
                Text(
                  agent.name,
                  style: const TextStyle(color: MicroColors.text, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 5),
                Icon(
                  installed ? Icons.add_rounded : Icons.download_rounded,
                  size: 15,
                  color: installed ? MicroColors.subtle : Sequoia.blue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Monogram tile for an agent (deliberately not any company's logo).
/// An agent's real logo (OpenCode, Claude, Gemini) on the same squircle as
/// every other icon; see tool/design/brand for the sources.
class AgentBadge extends StatelessWidget {
  const AgentBadge({super.key, required this.agent, required this.size});

  final AiAgent agent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decode = (size * dpr).ceil().clamp(16, 256).toInt();
    return SizedBox.square(
      dimension: size,
      child: Image.asset(
        'assets/icons/agents/${agent.id}.png',
        width: size,
        height: size,
        cacheWidth: decode,
        cacheHeight: decode,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        // A monogram if the logo cannot be decoded.
        errorBuilder: (context, error, stackTrace) => Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.225),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: agent.colors,
            ),
          ),
          child: Text(
            agent.badge,
            style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.40,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when no session is open: the agent catalogue.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.installed,
    required this.folder,
    required this.linuxReady,
    required this.onOpen,
    required this.onInstall,
    required this.onUpdate,
  });

  final Map<String, bool> installed;
  final String folder;
  final bool linuxReady;
  final ValueChanged<AiAgent> onOpen;
  final ValueChanged<AiAgent> onInstall;
  final ValueChanged<AiAgent> onUpdate;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 2 : 1;
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
          children: [
            const Text(
              'Coding agents',
              style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
            ),
            const SizedBox(height: 4),
            Text(
              linuxReady
                  ? 'Each agent runs in your Linux workstation with git, Node, Python '
                      'and your GitHub sign-in. Sessions open in ${folder.replaceFirst('/root', '~')}.'
                  : 'Install Linux first; agents run inside the workstation.',
              style: const TextStyle(color: MicroColors.subtle, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final agent in kAiAgents)
                  SizedBox(
                    width: columns == 2
                        ? (constraints.maxWidth - 36 - 12) / 2
                        : constraints.maxWidth - 36,
                    child: _AgentCard(
                      agent: agent,
                      installed: installed[agent.id] ?? false,
                      enabled: linuxReady,
                      onOpen: () => onOpen(agent),
                      onInstall: () => onInstall(agent),
                      onUpdate: () => onUpdate(agent),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({
    required this.agent,
    required this.installed,
    required this.enabled,
    required this.onOpen,
    required this.onInstall,
    required this.onUpdate,
  });

  final AiAgent agent;
  final bool installed;
  final bool enabled;
  final VoidCallback onOpen;
  final VoidCallback onInstall;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08), width: 0.8),
      ),
      child: Row(
        children: [
          AgentBadge(agent: agent, size: 46),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        agent.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 7),
                    _StatusPill(installed: installed),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  agent.blurb,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: MicroColors.subtle, fontSize: 12, height: 1.35),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton(
                      onPressed: !enabled ? null : (installed ? onOpen : onInstall),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(installed ? 'New session' : 'Install'),
                    ),
                    if (installed) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: enabled ? onUpdate : null,
                        child: const Text('Update'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.installed});

  final bool installed;

  @override
  Widget build(BuildContext context) {
    final color = installed ? Sequoia.green : MicroColors.subtle;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        installed ? 'Installed' : 'Not installed',
        style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}
