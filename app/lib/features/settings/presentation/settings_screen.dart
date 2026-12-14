import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_providers.dart';

/// Local device preferences (device name, auto-accept for trusted peers,
/// download folder, and engine diagnostics).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _nameController = TextEditingController();
  bool _initialized = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(appSettingsProvider);
    final boot = ref.watch(engineBootstrapProvider);
    final version = ref.watch(engineRepositoryProvider).engineVersion();

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Settings error: $err')),
        data: (settings) {
          if (!_initialized) {
            _nameController.text = settings.deviceName;
            _initialized = true;
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Device name',
                  helperText: 'Visible to nearby devices on your local network',
                ),
                onSubmitted: (val) => ref
                    .read(appSettingsProvider.notifier)
                    .updateDeviceName(val),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: () async {
                    await ref
                        .read(appSettingsProvider.notifier)
                        .updateDeviceName(_nameController.text);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Device name updated')),
                      );
                    }
                  },
                  child: const Text('Save name'),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: SwitchListTile(
                  value: settings.autoAcceptTrusted,
                  onChanged: (val) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoAcceptTrusted(val),
                  title: const Text('Auto-accept from trusted devices'),
                  subtitle: const Text(
                    'Start receiving immediately without a confirmation prompt',
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('Download folder'),
                  subtitle: Text(settings.downloadDir),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('Core engine'),
                  subtitle: Text(
                    boot.when(
                      data: (info) =>
                          '$version • Device ID ${info.deviceId} • Port ${info.port}',
                      loading: () => '$version • Starting...',
                      error: (e, _) => '$version • Error: $e',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Card(
                child: ListTile(
                  leading: Icon(Icons.thermostat_rounded),
                  title: Text('Thermal backpressure guardrail'),
                  subtitle: Text(
                    'Automatically paces chunk streaming by 15% if battery '
                    'temperature exceeds 42°C (releases below 39°C).',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
