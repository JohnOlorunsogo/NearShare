import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

/// Cryptographic device trust vault managing pinned Ed25519 peer identities.
class DevicesScreen extends ConsumerWidget {
  /// Creates a [DevicesScreen].
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prism = context.prism;
    final devicesAsync = ref.watch(knownDevicesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Trusted devices')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
            maxWidth: 880,
            child: devicesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: padding,
                  child: Text('Error loading devices: $err'),
                ),
              ),
              data: (devices) {
                if (devices.isEmpty) {
                  return Padding(
                    padding: padding,
                    child: IllustratedEmptyState(
                      illustrationAsset: AppAssets.illustVault,
                      lottieOverlayAsset: AppAssets.animShieldLock,
                      title: 'No trusted devices pinned yet',
                      description:
                          'Peers you verify via SAS, QR, or SPAKE2 PIN store '
                          'their Ed25519 public key here to skip future code '
                          'prompts.',
                      action: OutlinedButton.icon(
                        onPressed: () => context.push('/pair'),
                        icon: const Icon(AppIcons.qrCode, size: 17),
                        label: const Text('Pair a device'),
                      ),
                    ),
                  );
                }

                final trustedCount = devices.where((d) => d.trusted).length;
                return ListView(
                  padding: padding,
                  children: [
                    SectionHeader(
                      title: 'Ed25519 identity vault',
                      trailing: AnimatedStatusPill(
                        label: '$trustedCount PINNED',
                        icon: AppIcons.trusted,
                        backgroundColor: prism.signalTrustSoft,
                        foregroundColor: prism.signalTrust,
                        monospace: true,
                      ),
                    ),
                    ...List<Widget>.generate(devices.length, (index) {
                      final device = devices[index];
                      return Padding(
                        key: ValueKey<String>(device.id),
                        padding: const EdgeInsets.only(bottom: 12),
                        child: FadeSlideEntrance(
                          delay: AppMotion.staggerDelay(context, index),
                          child: _KnownDeviceCard(
                            device: device,
                            onRename: () => _renameDialog(
                              context,
                              ref,
                              device.id,
                              device.name,
                            ),
                            onToggleTrust: (trusted) async {
                              await ref
                                  .read(engineRepositoryProvider)
                                  .setTrusted(
                                    deviceId: device.id,
                                    trusted: trusted,
                                  );
                              ref.invalidate(knownDevicesProvider);
                            },
                          ),
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _renameDialog(
    BuildContext context,
    WidgetRef ref,
    String deviceId,
    String currentName,
  ) async {
    final controller = TextEditingController(text: currentName);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename device'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Device name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (nextName == null || nextName.isEmpty) return;
    await ref
        .read(engineRepositoryProvider)
        .renameDevice(deviceId: deviceId, name: nextName);
    ref.invalidate(knownDevicesProvider);
  }
}

class _KnownDeviceCard extends StatelessWidget {
  const _KnownDeviceCard({
    required this.device,
    required this.onRename,
    required this.onToggleTrust,
  });

  final KnownDevice device;
  final VoidCallback onRename;
  final ValueChanged<bool> onToggleTrust;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;
    final keySource = device.pubkeyHex.length > 8
        ? device.pubkeyHex
        : device.id;

    return PrismCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          DuotoneSvgBadge.forDeviceModel(device.model, size: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: prism.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      formatDeviceModel(device.model),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: prism.inkSecondary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: prism.surface2,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: prism.borderSubtle),
                      ),
                      child: Text(
                        formatKeyFingerprint(keySource),
                        style: AppTypography.mono(
                          color: prism.inkMuted,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Rename ${device.name}',
            onPressed: onRename,
            icon: Icon(AppIcons.edit, size: 18, color: prism.inkSecondary),
          ),
          Semantics(
            label: 'Trust ${device.name}',
            child: Switch(value: device.trusted, onChanged: onToggleTrust),
          ),
        ],
      ),
    );
  }
}
