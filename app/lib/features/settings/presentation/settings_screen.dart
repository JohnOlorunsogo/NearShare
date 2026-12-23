import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

/// Preferences for this device.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final text = Theme.of(context).textTheme;

    return AppPage(
      title: 'Settings',
      maxWidth: 640,
      children: [
        settings.when(
          loading: () => const LoadingBlock(),
          error: (e, _) => ErrorNotice(
            message: "Couldn't load your settings. ${describeError(e)}",
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(appSettingsProvider),
          ),
          data: (s) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('This device'),
              _NamePanel(
                savedName: s.deviceName,
                onSave: notifier.updateDeviceName,
              ),
              const SizedBox(height: 26),
              const SectionTitle('Appearance'),
              SlidingTabs<ThemeMode>(
                selected: s.themeMode,
                onChanged: notifier.setThemeMode,
                options: const [
                  TabOption(
                    value: ThemeMode.system,
                    label: 'System',
                    icon: AppIcons.themeSystem,
                  ),
                  TabOption(
                    value: ThemeMode.light,
                    label: 'Light',
                    icon: AppIcons.themeLight,
                  ),
                  TabOption(
                    value: ThemeMode.dark,
                    label: 'Dark',
                    icon: AppIcons.themeDark,
                  ),
                ],
              ),
              const SizedBox(height: 26),
              const SectionTitle('Alerts'),
              Panel(
                padding: EdgeInsets.zero,
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
                  value: s.sounds,
                  onChanged: notifier.setSounds,
                  title: Text('Sounds', style: text.titleSmall),
                  subtitle: Text(
                    'Play a sound when someone wants to send you files and '
                    'when a transfer ends.',
                    style: text.bodySmall,
                  ),
                ),
              ),
              const SizedBox(height: 26),
              const SectionTitle('Receiving'),
              Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    SwitchListTile(
                      contentPadding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
                      value: s.autoAcceptTrusted,
                      onChanged: notifier.setAutoAcceptTrusted,
                      title: Text(
                        'Accept files from trusted devices',
                        style: text.titleSmall,
                      ),
                      subtitle: Text(
                        "They start right away, without asking. You're always "
                        'asked about other devices.',
                        style: text.bodySmall,
                      ),
                    ),
                    if (defaultTargetPlatform == TargetPlatform.android) ...[
                      const Divider(indent: 20, endIndent: 20),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
                        value: s.stayVisible,
                        onChanged: notifier.setStayVisible,
                        title: Text(
                          'Stay visible in the background',
                          style: text.titleSmall,
                        ),
                        subtitle: Text(
                          'Others can send you files while you use other apps. '
                          'Shows a permanent notification and uses more '
                          'battery.',
                          style: text.bodySmall,
                        ),
                      ),
                    ],
                    const Divider(indent: 20, endIndent: 20),
                    _FolderRow(settings: s),
                  ],
                ),
              ),
              const SizedBox(height: 26),
              const SectionTitle('About'),
              const _AboutPanel(),
            ],
          ),
        ),
      ],
    );
  }
}

class _NamePanel extends StatefulWidget {
  const _NamePanel({required this.savedName, required this.onSave});

  final String savedName;
  final Future<void> Function(String name) onSave;

  @override
  State<_NamePanel> createState() => _NamePanelState();
}

class _NamePanelState extends State<_NamePanel> {
  late final _controller = TextEditingController(text: widget.savedName);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _controller.text.trim();
    if (name.isEmpty || name == widget.savedName) return;
    FocusScope.of(context).unfocus();
    await widget.onSave(name);
    if (mounted) showNotice(context, 'Other devices now see "$name"');
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: ValueListenableBuilder(
        valueListenable: _controller,
        builder: (context, value, _) {
          final name = value.text.trim();
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  onSubmitted: (_) => _save(),
                  inputFormatters: [LengthLimitingTextInputFormatter(48)],
                  decoration: InputDecoration(
                    labelText: 'Name',
                    helperText: 'What other devices see',
                    errorText: name.isEmpty ? 'Enter a name' : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: FilledButton(
                  onPressed: name.isEmpty || name == widget.savedName
                      ? null
                      : _save,
                  child: const Text('Save'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shows where received files go and lets the user change it.
class _FolderRow extends ConsumerStatefulWidget {
  const _FolderRow({required this.settings});

  final AppSettings settings;

  @override
  ConsumerState<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends ConsumerState<_FolderRow> {
  bool _busy = false;

  Future<void> _change(Future<bool> Function() change) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final changed = await change();
      if (!mounted || !changed) return;
      final folder = ref.read(appSettingsProvider).value?.saveFolder;
      if (folder != null) {
        showNotice(context, 'New files are saved to ${folder.label}');
      }
    } catch (_) {
      if (mounted) {
        showNotice(context, "Can't save to that folder. Choose another one.");
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final notifier = ref.read(appSettingsProvider.notifier);
    final folder = widget.settings.saveFolder;
    final missing = widget.settings.missingFolder;
    final isCustom = folder.token != null || missing != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ThemedSvg(AppAssets.fileFolder, width: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Saved to', style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(folder.label, style: text.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          if (missing != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '"$missing" can\'t be reached right now, so files are saved '
                'here instead.',
                style: text.bodySmall?.copyWith(color: c.danger),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (isCustom)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _change(() async {
                          await notifier.resetSaveFolder();
                          return true;
                        }),
                  child: const Text('Use default'),
                ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _change(notifier.chooseSaveFolder),
                child: const Text('Change folder'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AboutPanel extends ConsumerStatefulWidget {
  const _AboutPanel();

  @override
  ConsumerState<_AboutPanel> createState() => _AboutPanelState();
}

class _AboutPanelState extends ConsumerState<_AboutPanel> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final boot = ref.watch(engineBootstrapProvider);
    final version = ref.watch(engineRepositoryProvider).engineVersion();
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Row(
              children: [
                const BrandTile(size: 56),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Near Share', style: text.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        'Files go straight between devices, encrypted, with no '
                        'account and no internet.',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(indent: 20, endIndent: 20),
          Semantics(
            expanded: _open,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Technical details',
                          style: text.titleSmall,
                        ),
                      ),
                      AnimatedRotation(
                        turns: _open ? 0.5 : 0,
                        duration: duration,
                        child: Icon(
                          AppIcons.chevronDown,
                          size: 18,
                          color: c.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: AppMotion.enterCurve,
            alignment: Alignment.topCenter,
            child: _open
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: _details(boot, version),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _details(AsyncValue<EngineStartInfo> boot, String version) {
    final text = Theme.of(context).textTheme;
    final c = context.colors;
    final info = boot.value;
    final rows = [
      ('Engine', version),
      ('Transport', 'QUIC with mutual TLS'),
      ('File check', 'BLAKE3'),
      if (info != null) ...[
        ('Device ID', info.deviceId),
        ('Key', formatKeyFingerprint(info.pubkeyHex)),
        ('Port', '${info.port}'),
      ],
      ('Heat limit', 'Slows down above 42 °C, back to full speed below 39 °C'),
    ];
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 104, child: Text(label, style: text.bodySmall)),
                Expanded(
                  child: SelectableText(
                    value,
                    style: text.bodySmall?.copyWith(color: c.ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
