import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// The status getters (isGranted, isPermanentlyDenied) are extension members
// declared by permission_handler, so that library must be imported here too.
import 'package:permission_handler/permission_handler.dart';

import '../core/macos_design.dart';
import '../core/wallpapers.dart';
import '../services/permissions_service.dart';

/// First-run Android permission setup.
///
/// It looks like the macOS setup assistant that installs the guest: the
/// wallpaper behind a single glass panel. Every request goes through
/// Android's own dialog (or, for All files access on Android 11+, its own
/// settings screen); nothing is silently granted.
class PermissionsOnboarding extends StatefulWidget {
  const PermissionsOnboarding({
    super.key,
    required this.service,
    required this.onDone,
  });

  final PermissionsService service;
  final VoidCallback onDone;

  @override
  State<PermissionsOnboarding> createState() => _PermissionsOnboardingState();
}

class _PermissionsOnboardingState extends State<PermissionsOnboarding>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.service.addListener(_onPermissionsChanged);
  }

  void _onPermissionsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_onPermissionsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from the All files access screen (or from App info) must
    // update the cards without asking the user to reopen setup.
    if (state == AppLifecycleState.resumed) {
      widget.service.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF0E1622),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            wallpaperById(kDefaultWallpaperId).asset,
            fit: BoxFit.cover,
            alignment: wallpaperById(kDefaultWallpaperId).focus,
            cacheWidth: 1600,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF8FB4E3), Color(0xFF7BA3D6), Color(0xFFE8C7C7)],
                  stops: [0.0, 0.62, 1.0],
                ),
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x59000000), Color(0x99000000)],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 380),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, child) => Opacity(
                      opacity: value.clamp(0.0, 1.0).toDouble(),
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - value)),
                        child: child,
                      ),
                    ),
                    child: _panel(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xE611151C),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.8),
        boxShadow: const [
          BoxShadow(
            color: Color(0x73000000),
            blurRadius: 40,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: AnimatedBuilder(
          animation: widget.service,
          builder: (context, _) => _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final service = widget.service;
    final granted = SetupAccess.values
        .where(service.isGranted)
        .length;
    final total = SetupAccess.values.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF6CB6FF), Color(0xFF2F6EF2)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x552F6EF2),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(Icons.cloud_rounded, color: Colors.white, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Misty OS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      '$granted of $total permissions ready',
                      style: const TextStyle(color: Color(0xA6FFFFFF), fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'Set up Android access',
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Misty OS only asks for what it uses: your files, notifications, a stable Linux session and Bluetooth. Android shows every request itself.',
            style: TextStyle(color: Color(0xB8FFFFFF), fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (service.isBusy)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(
                minHeight: 3,
                borderRadius: BorderRadius.all(Radius.circular(2)),
              ),
            )
          else
            FilledButton.icon(
              onPressed: service.requestAll,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF15181E),
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
              ),
              icon: const Icon(Icons.lock_open_rounded, size: 19),
              label: const Text(
                'Allow all',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 14),
          for (final access in SetupAccess.values) ...[
            _accessRow(context, access),
            const SizedBox(height: 9),
          ],
          const SizedBox(height: 6),
          FilledButton(
            onPressed: widget.onDone,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
            ),
            child: Text(
              service.isGranted(SetupAccess.files) ? 'Continue' : 'Continue without files',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'You can change any of these later in Android Settings. If something important is still off, Misty OS will ask again in about a week.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0x80FFFFFF), fontSize: 11, height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _accessRow(BuildContext context, SetupAccess access) {
    final service = widget.service;
    final meta = _meta(access);
    final status = service.statusOf(access);
    final allowed = status.isGranted;
    final blocked = status.isPermanentlyDenied;
    final needsSettings = access == SetupAccess.files && service.needsAllFilesSettings;

    final (label, color) = allowed
        ? ('Allowed', Sequoia.green)
        : blocked
            ? ('Settings', Sequoia.orange)
            : ('Not allowed', const Color(0x8AFFFFFF));

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: allowed ? 0.075 : 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: allowed
              ? Sequoia.green.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.07),
          width: 0.8,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(meta.icon, color: allowed ? Sequoia.green : Colors.white, size: 19),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        meta.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          color: color,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  meta.description,
                  style: const TextStyle(color: Color(0xA6FFFFFF), fontSize: 11.5, height: 1.35),
                ),
                if (needsSettings && !allowed) ...[
                  const SizedBox(height: 3),
                  const Text(
                    'Android opens Settings → All files access. Turn on “Allow management of all files”.',
                    style: TextStyle(color: Color(0xFF8FBCFF), fontSize: 10.5, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          if (!allowed) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: service.isBusy
                  ? null
                  : () async {
                      HapticFeedback.selectionClick();
                      if (blocked) {
                        await service.openSettings(access);
                      } else {
                        final result = await service.request(access);
                        if (result.isPermanentlyDenied) {
                          await service.openSettings(access);
                        }
                      }
                      await service.refresh();
                    },
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                minimumSize: const Size(56, 34),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(
                needsSettings ? 'Open' : (blocked ? 'Settings' : 'Allow'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 5, left: 4),
              child: Icon(Icons.check_circle_rounded, color: Sequoia.green, size: 19),
            ),
        ],
      ),
    );
  }

  _AccessMeta _meta(SetupAccess access) => switch (access) {
        SetupAccess.files => const _AccessMeta(
            icon: Icons.folder_open_rounded,
            title: 'Files & storage',
            description:
                'Open Downloads, photos and documents from Finder, Linux and the terminal.',
          ),
        SetupAccess.notifications => const _AccessMeta(
            icon: Icons.notifications_none_rounded,
            title: 'Notifications',
            description:
                'Keep Linux downloads, installs and the background session visible.',
          ),
        SetupAccess.battery => const _AccessMeta(
            icon: Icons.battery_charging_full_rounded,
            title: 'Battery',
            description:
                'Let long builds and downloads finish while Misty OS is in your pocket.',
          ),
        SetupAccess.bluetooth => const _AccessMeta(
            icon: Icons.bluetooth_rounded,
            title: 'Bluetooth',
            description:
                'Show and switch Bluetooth from Control Center on Android 12 and later.',
          ),
      };
}

class _AccessMeta {
  const _AccessMeta({required this.icon, required this.title, required this.description});

  final IconData icon;
  final String title;
  final String description;
}
