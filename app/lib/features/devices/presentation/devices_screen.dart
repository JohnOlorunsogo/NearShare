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
              return Card(
                child: SwitchListTile(
                  value: d.trusted,
                  onChanged: (val) async {
                    await ref
                        .read(engineRepositoryProvider)
                        .setTrusted(deviceId: d.id, trusted: val);
                    ref.invalidate(knownDevicesProvider);
                  },
                  title: Text(
                    d.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${d.model} • ${d.id.substring(0, 8)}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
