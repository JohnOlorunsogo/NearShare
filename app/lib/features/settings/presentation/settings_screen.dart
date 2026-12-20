import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

/// Clean grouped preferences screen for appearance, device identity, transfer
/// behavior, and progressive-disclosure engine diagnostics.
class SettingsScreen extends ConsumerStatefulWidget {
  /// Creates a [SettingsScreen].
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
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
            maxWidth: 680,
            child: settingsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: padding,
                  child: Text('Settings error: $err'),
                ),
              ),
              data: (settings) {
                if (!_initialized) {
                  _nameController.text = settings.deviceName;
                  _initialized = true;
                }
                return ListView(
                  padding: padding,
                  children: [
                    FadeSlideEntrance(
                      child: _AppearanceSection(
                        themeMode: settings.themeMode,
                        onChanged: (mode) => ref
                            .read(appSettingsProvider.notifier)
                            .setThemeMode(mode),
                      ),
                    ),
                    const SizedBox(height: 18),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 1),
                      child: _IdentitySection(
                        controller: _nameController,
                        onSave: () => _saveName(context),
                      ),
                    ),
                    const SizedBox(height: 18),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 2),
                      child: _SharingBehaviorSection(
                        autoAcceptTrusted: settings.autoAcceptTrusted,
                        downloadDir: settings.downloadDir,
                        onToggleAutoAccept: (val) => ref
                            .read(appSettingsProvider.notifier)
                            .setAutoAcceptTrusted(val),
                      ),
                    ),
                    const SizedBox(height: 18),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 3),
                      child: _DiagnosticsSection(version: version, boot: boot),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _saveName(BuildContext context) async {
    await ref
        .read(appSettingsProvider.notifier)
        .updateDeviceName(_nameController.text);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Device name updated')));
    }
  }
}

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({required this.themeMode, required this.onChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Appearance'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_rounded, size: 18),
                  label: Text('System'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined, size: 18),
                  label: Text('Light'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined, size: 18),
                  label: Text('Dark'),
                ),
              ],
              selected: <ThemeMode>{themeMode},
              onSelectionChanged: (set) => onChanged(set.first),
            ),
          ),
        ),
      ],
    );
  }
}

class _IdentitySection extends StatelessWidget {
  const _IdentitySection({required this.controller, required this.onSave});

  final TextEditingController controller;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'This device'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'Device name',
                    helperText: 'Shown to nearby people on your local network',
                  ),
                  onSubmitted: (_) => onSave(),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: onSave,
                    child: const Text('Save name'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SharingBehaviorSection extends StatelessWidget {
  const _SharingBehaviorSection({
    required this.autoAcceptTrusted,
    required this.downloadDir,
    required this.onToggleAutoAccept,
  });

  final bool autoAcceptTrusted;
  final String downloadDir;
  final ValueChanged<bool> onToggleAutoAccept;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Sharing'),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                value: autoAcceptTrusted,
                onChanged: onToggleAutoAccept,
                title: const Text(
                  'Auto-accept from trusted devices',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Receive files immediately without a confirmation sheet',
                ),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExcludeSemantics(
                  child: Icon(Icons.folder_outlined, color: scheme.primary),
                ),
                title: const Text(
                  'Download folder',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(downloadDir),
                trailing: IconButton(
                  tooltip: 'Copy download folder path',
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: downloadDir));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Folder path copied')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiagnosticsSection extends StatefulWidget {
  const _DiagnosticsSection({required this.version, required this.boot});

  final String version;
  final AsyncValue<EngineStartInfo> boot;

  @override
  State<_DiagnosticsSection> createState() => _DiagnosticsSectionState();
}

class _DiagnosticsSectionState extends State<_DiagnosticsSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Advanced'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.memory_rounded,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Engine & thermal diagnostics',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              widget.version,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: duration,
                        curve: AppMotion.enterCurve,
                        child: ExcludeSemantics(
                          child: Icon(
                            Icons.expand_more_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedSize(
                duration: duration,
                curve: AppMotion.enterCurve,
                child: _expanded
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainer,
                          border: Border(
                            top: BorderSide(color: scheme.outlineVariant),
                          ),
                        ),
                        child: Column(
                          children: [
                            ListTile(
                              leading: const ExcludeSemantics(
                                child: Icon(Icons.hub_outlined, size: 20),
                              ),
                              title: const Text('Core engine'),
                              subtitle: Text(
                                widget.boot.when(
                                  data: (info) =>
                                      'Device ID ${info.deviceId} • '
                                      'Port ${info.port}',
                                  loading: () => 'Starting...',
                                  error: (e, _) => 'Error: $e',
                                ),
                              ),
                            ),
                            const Divider(height: 1),
                            const ListTile(
                              leading: ExcludeSemantics(
                                child: Icon(Icons.thermostat_rounded, size: 20),
                              ),
                              title: Text('Thermal backpressure guardrail'),
                              subtitle: Text(
                                'Automatically paces chunk streaming by 15% '
                                'above 42°C and restores full speed below '
                                '39°C.',
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
