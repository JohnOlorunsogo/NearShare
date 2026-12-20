import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

/// Manages known and trusted devices persisted in the local Rust SQLite store.
class DevicesScreen extends ConsumerWidget {
  /// Creates a [DevicesScreen].
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devicesAsync = ref.watch(knownDevicesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Trusted devices')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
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
                    child: EmptyStateView(
                      icon: Icons.verified_user_outlined,
                      title: 'No trusted devices yet',
                      description:
                          'Devices you verify appear here so future transfers '
                          'skip the 6-digit security code.',
                      action: OutlinedButton.icon(
                        onPressed: () => context.push('/pair'),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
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
                      title: 'Known devices',
                      trailing: AnimatedStatusPill(
                        label: '$trustedCount trusted',
                        icon: Icons.shield_outlined,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        foregroundColor: Theme.of(context)
                            .colorScheme
                            .onSecondaryContainer,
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
    final scheme = theme.colorScheme;
    final shortId = device.id.length >= 8
        ? device.id.substring(0, 8)
        : device.id;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: device.trusted
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainerHigh,
              ),
              child: ExcludeSemantics(
                child: Icon(
                  deviceIconForModel(device.model),
                  color: device.trusted
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatDeviceModel(device.model)} • $shortId',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Rename ${device.name}',
              onPressed: onRename,
              icon: const Icon(Icons.edit_outlined),
            ),
            Semantics(
              label: 'Trust ${device.name}',
              child: Switch(value: device.trusted, onChanged: onToggleTrust),
            ),
          ],
        ),
      ),
    );
  }
}
