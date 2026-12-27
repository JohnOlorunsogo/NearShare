import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_typography.dart';

/// Every device this one has met, and whether it is trusted.
class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(knownDevicesProvider);
    return AppPage(
      title: 'Devices',
      actions: [
        FilledButton.tonalIcon(
          onPressed: () => context.push('/pair'),
          icon: const Icon(AppIcons.qrCode, size: 18),
          label: const Text('Pair'),
        ),
      ],
      children: [
        devices.when(
          loading: () => const LoadingBlock(),
          error: (e, _) => ErrorNotice(
            message: "Couldn't load your devices. ${describeError(e)}",
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(knownDevicesProvider),
          ),
          data: (all) {
            if (all.isEmpty) {
              return EmptyState(
                illustration: AppAssets.illustVault,
                title: 'No devices yet',
                description:
                    'Pair with a device once and it can send to you without '
                    'comparing codes each time.',
                action: FilledButton(
                  onPressed: () => context.push('/pair'),
                  child: const Text('Pair a device'),
                ),
              );
            }
            final trusted = all.where((d) => d.trusted).toList();
            final others = all.where((d) => !d.trusted).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (trusted.isNotEmpty)
                  _Group(title: 'Trusted', devices: trusted),
                if (trusted.isNotEmpty && others.isNotEmpty)
                  const SizedBox(height: 26),
                if (others.isNotEmpty)
                  _Group(title: 'Not trusted', devices: others),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.devices});

  final String title;
  final List<KnownDevice> devices;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              for (final d in devices)
                _DeviceRow(key: ValueKey(d.id), device: d),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeviceRow extends ConsumerWidget {
  const _DeviceRow({required this.device, super.key});

  final KnownDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final key = device.pubkeyHex.length > 8 ? device.pubkeyHex : device.id;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        children: [
          IconDisc(
            size: 48,
            background: c.inset,
            child: ThemedSvg.device(device.model),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(device.name, style: text.titleSmall),
                const SizedBox(height: 2),
                Text(
                  'Last seen ${_lowerFirst(formatWhen(context, device.lastSeenEpochSec))}',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 2),
                Tooltip(
                  message: 'Key fingerprint',
                  child: Text(
                    formatKeyFingerprint(key),
                    style: AppTypography.mono(color: c.inkMuted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<void>(
            tooltip: 'Options for ${device.name}',
            icon: const Icon(AppIcons.more, size: 18),
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: () => _rename(context, ref),
                child: const Text('Rename'),
              ),
              PopupMenuItem(
                onTap: () => _forget(context, ref),
                child: const Text('Forget'),
              ),
            ],
          ),
          Semantics(
            label: 'Trust ${device.name}',
            child: Switch(
              value: device.trusted,
              onChanged: (v) => _apply(
                context,
                ref,
                () => ref
                    .read(engineRepositoryProvider)
                    .setTrusted(deviceId: device.id, trusted: v),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _lowerFirst(String s) =>
      s.startsWith('Today') || s.startsWith('Yesterday')
      ? s[0].toLowerCase() + s.substring(1)
      : s;

  Future<void> _apply(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() change,
  ) async {
    try {
      await change();
      ref.invalidate(knownDevicesProvider);
    } catch (e) {
      if (context.mounted) showNotice(context, describeError(e));
    }
  }

  Future<void> _forget(BuildContext context, WidgetRef ref) async {
    final agreed = await confirmAction(
      context,
      title: 'Forget ${device.name}?',
      message:
          'It will no longer be trusted, and the name you gave it is removed. '
          'To trust it again, compare codes or pair again.',
      action: 'Forget',
    );
    if (!agreed || !context.mounted) return;
    await _apply(
      context,
      ref,
      () => ref.read(engineRepositoryProvider).forgetDevice(device.id),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(currentName: device.name),
    );
    if (name == null || name == device.name || !context.mounted) return;
    await _apply(
      context,
      ref,
      () => ref
          .read(engineRepositoryProvider)
          .renameDevice(deviceId: device.id, name: name),
    );
  }
}

/// Owns its text controller so it outlives the closing animation.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.currentName});

  final String currentName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.currentName)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.currentName.length,
    );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename device'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 48,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(
          labelText: 'Name',
          helperText: 'Only you see this name.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _save,
            child: const Text('Rename'),
          ),
        ),
      ],
    );
  }
}
