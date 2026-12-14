import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_providers.dart';

/// Manages known and trusted devices persisted in the local Rust SQLite store.
class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devicesAsync = ref.watch(knownDevicesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Trusted devices')),
      body: devicesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading devices: $err')),
        data: (devices) {
          if (devices.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Devices you verify will appear here so future transfers '
                  'can skip the 6-digit security code.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: devices.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final d = devices[index];
              final shortId = d.id.length >= 8 ? d.id.substring(0, 8) : d.id;
              return Card(
                child: ListTile(
                  title: Text(
                    d.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${d.model} • $shortId'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Rename ${d.name}',
                        onPressed: () =>
                            _renameDialog(context, ref, d.id, d.name),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      Switch(
                        value: d.trusted,
                        onChanged: (val) async {
                          await ref
                              .read(engineRepositoryProvider)
                              .setTrusted(deviceId: d.id, trusted: val);
                          ref.invalidate(knownDevicesProvider);
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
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
