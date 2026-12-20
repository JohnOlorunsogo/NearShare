import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

/// Enterprise preferences studio featuring a branded identity banner, visual
/// theme preview cards, device broadcast settings, and collapsible Rust
/// `ns_core` & thermal telemetry.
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
            maxWidth: 740,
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
                      child: _BrandIdentityHeader(version: version),
                    ),
                    const SizedBox(height: 22),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 1),
                      child: _AppearanceStudioSection(
                        themeMode: settings.themeMode,
                        onChanged: (mode) => ref
                            .read(appSettingsProvider.notifier)
                            .setThemeMode(mode),
                      ),
                    ),
                    const SizedBox(height: 22),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 2),
                      child: _IdentitySection(
                        controller: _nameController,
                        onSave: () => _saveName(context),
                      ),
                    ),
                    const SizedBox(height: 22),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 3),
                      child: _SharingBehaviorSection(
                        autoAcceptTrusted: settings.autoAcceptTrusted,
                        downloadDir: settings.downloadDir,
                        onToggleAutoAccept: (val) => ref
                            .read(appSettingsProvider.notifier)
                            .setAutoAcceptTrusted(val),
                      ),
                    ),
                    const SizedBox(height: 22),
                    FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, 4),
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

class _BrandIdentityHeader extends StatelessWidget {
  const _BrandIdentityHeader({required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return PrismCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const BrandLogoMark(size: 52),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Near Share',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: prism.inkPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Zero-trust peer-to-peer QUIC spatial mesh',
                  style: TextStyle(fontSize: 13, color: prism.inkSecondary),
                ),
              ],
            ),
          ),
          AnimatedStatusPill(
            label: version,
            icon: AppIcons.engine,
            backgroundColor: prism.surface2,
            foregroundColor: prism.inkSecondary,
            monospace: true,
          ),
        ],
      ),
    );
  }
}

class _AppearanceStudioSection extends StatelessWidget {
  const _AppearanceStudioSection({
    required this.themeMode,
    required this.onChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Appearance'),
        Row(
          children: [
            Expanded(
              child: _ThemePreviewCard(
                label: 'System',
                icon: AppIcons.themeSystem,
                canvasColor: const Color(0xFFE2E8F0),
                cardColor: const Color(0xFF1E293B),
                accentColor: const Color(0xFF4F46E5),
                selected: themeMode == ThemeMode.system,
                onTap: () => onChanged(ThemeMode.system),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ThemePreviewCard(
                label: 'Light',
                icon: AppIcons.themeLight,
                canvasColor: const Color(0xFFF8FAFC),
                cardColor: const Color(0xFFFFFFFF),
                accentColor: const Color(0xFF4F46E5),
                selected: themeMode == ThemeMode.light,
                onTap: () => onChanged(ThemeMode.light),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ThemePreviewCard(
                label: 'Dark',
                icon: AppIcons.themeDark,
                canvasColor: const Color(0xFF0B0F17),
                cardColor: const Color(0xFF182234),
                accentColor: const Color(0xFF6366F1),
                selected: themeMode == ThemeMode.dark,
                onTap: () => onChanged(ThemeMode.dark),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.label,
    required this.icon,
    required this.canvasColor,
    required this.cardColor,
    required this.accentColor,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color canvasColor;
  final Color cardColor;
  final Color accentColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: PrismCard(
        onTap: onTap,
        padding: const EdgeInsets.all(12),
        borderColor: selected ? prism.brand : prism.borderSubtle,
        backgroundColor: selected ? prism.brandSoft : prism.surface1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: Container(
                height: 44,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: canvasColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: prism.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 24,
                      height: 6,
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    Container(
                      height: 14,
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    selected ? AppIcons.checkCircle : icon,
                    size: 15,
                    color: selected ? prism.brand : prism.inkMuted,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: prism.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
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
        const SectionHeader(title: 'Broadcast identity'),
        PrismCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: 'Device name',
                  helperText: 'Advertised via mDNS, Bonjour, and BLE proximity',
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
    final prism = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Sharing & storage'),
        PrismCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 6,
                ),
                value: autoAcceptTrusted,
                onChanged: onToggleAutoAccept,
                title: Text(
                  'Auto-accept from trusted devices',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: prism.inkPrimary,
                  ),
                ),
                subtitle: Text(
                  'Stream incoming files immediately when Ed25519 key is pinned',
                  style: TextStyle(fontSize: 12.5, color: prism.inkSecondary),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    const DuotoneSvgBadge(
                      assetPath: AppAssets.fileFolder,
                      size: 38,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Download folder',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: prism.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            downloadDir,
                            style: AppTypography.mono(
                              color: prism.inkMuted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy download folder path',
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: downloadDir),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Folder path copied')),
                          );
                        }
                      },
                      icon: Icon(
                        AppIcons.copy,
                        size: 17,
                        color: prism.inkSecondary,
                      ),
                    ),
                  ],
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
    final prism = context.prism;
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Telemetry & runtime'),
        PrismCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const DuotoneSvgBadge(
                          assetPath: AppAssets.badgeQuic,
                          size: 38,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Engine & thermal diagnostics',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: prism.inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.version,
                                style: AppTypography.mono(
                                  color: prism.inkMuted,
                                  fontSize: 11.5,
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
                              AppIcons.chevronDown,
                              size: 18,
                              color: prism.inkMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: duration,
                curve: AppMotion.enterCurve,
                child: _expanded
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: prism.borderSubtle),
                          ),
                        ),
                        child: Material(
                          color: prism.surface2,
                          child: Column(
                            children: [
                              ListTile(
                                leading: ExcludeSemantics(
                                  child: Icon(
                                    AppIcons.networkNode,
                                    size: 19,
                                    color: prism.brand,
                                  ),
                                ),
                                title: Text(
                                  'Core engine',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: prism.inkPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  widget.boot.when(
                                    data: (info) =>
                                        'Device ID ${info.deviceId} • '
                                        'Port ${info.port}',
                                    loading: () => 'Starting...',
                                    error: (e, _) => 'Error: $e',
                                  ),
                                  style: AppTypography.mono(
                                    color: prism.inkSecondary,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              const Divider(height: 1),
                              ListTile(
                                leading: ExcludeSemantics(
                                  child: Icon(
                                    AppIcons.thermal,
                                    size: 19,
                                    color: prism.signalWarn,
                                  ),
                                ),
                                title: Text(
                                  'Thermal backpressure guardrail',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: prism.inkPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  'Automatically paces chunk streaming by 15% '
                                  'above 42°C and restores full radio throughput '
                                  'below 39°C.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: prism.inkSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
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
