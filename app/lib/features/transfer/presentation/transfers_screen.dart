import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/radar_link.dart';

/// Transfers from this session: running ones first, then finished ones.
class TransfersScreen extends ConsumerWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(engineUiProvider.select((s) => s.activeTransfers));
    final transfers = ref.read(engineUiProvider).transferList;
    final running = transfers.where((t) => !t.isTerminal).toList();
    final finished = transfers.where((t) => t.isTerminal).toList();
    final notifier = ref.read(engineUiProvider.notifier);

    return AppPage(
      title: 'Transfers',
      children: [
        if (transfers.isEmpty)
          EmptyState(
            illustration: AppAssets.illustTransfer,
            title: 'Nothing is moving',
            description:
                'Files you send or receive show up here while they travel. '
                'They go straight between devices, never through a server.',
            action: FilledButton(
              onPressed: () => context.go('/nearby'),
              child: const Text('Find a device'),
            ),
          ),
        for (final t in running)
          Padding(
            key: ValueKey(t.transferId),
            padding: const EdgeInsets.only(bottom: 14),
            child: _RunningTransfer(
              transfer: t,
              onCancel: () => notifier.cancelTransfer(t.transferId),
            ),
          ),
        if (finished.isNotEmpty) ...[
          const SizedBox(height: 10),
          SectionTitle(
            'Finished',
            trailing: TextButton(
              onPressed: notifier.clearFinished,
              child: const Text('Clear'),
            ),
          ),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                for (final t in finished)
                  _FinishedTransfer(
                    transfer: t,
                    onResume: notifier.canResume(t)
                        ? () => notifier.resume(t.transferId)
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

String _count(int n) => '$n ${n == 1 ? 'file' : 'files'}';

class _RunningTransfer extends StatelessWidget {
  const _RunningTransfer({required this.transfer, required this.onCancel});

  final ActiveTransfer transfer;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final t = transfer;
    final waiting = t.status == 'pending' || t.totalBytes == 0;
    final timeLeft = t.timeLeft;
    final title = t.isSend
        ? 'Sending to ${t.peerName}'
        : 'Receiving from ${t.peerName}';

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 168, child: _ApproachStage(transfer: t)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: text.titleMedium),
                const SizedBox(height: 6),
                if (waiting)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t.isSend
                              ? 'Waiting for ${t.peerName} to accept'
                              : 'Getting ready',
                          style: text.bodyMedium,
                        ),
                      ),
                      const MotionClip(
                        assetPath: AppAssets.animTransferBeam,
                        width: 96,
                        height: 32,
                        restProgress: 0.4,
                      ),
                    ],
                  )
                else
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Text(
                        '${(t.fraction * 100).floor()}%',
                        style: text.displaySmall,
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (t.speedBps > 0)
                            Text(
                              '${formatBytes(t.speedBps)}/s',
                              style: text.titleMedium,
                            ),
                          if (timeLeft != null)
                            Text(
                              formatTimeLeft(timeLeft),
                              style: text.bodyMedium,
                            ),
                        ],
                      ),
                    ],
                  ),
                if (t.speedSamples.length > 1) ...[
                  const SizedBox(height: 12),
                  SpeedTrace(
                    samples: t.speedSamples,
                    color: c.forDirection(isSend: t.isSend),
                  ),
                ],
                const SizedBox(height: 12),
                TransferBar(
                  value: waiting ? null : t.fraction,
                  isSend: t.isSend,
                  semanticLabel: title,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        waiting
                            ? _count(t.totalFiles)
                            : t.isSaving
                            ? 'Saving to your folder'
                            : '${formatBytes(t.bytesDone)} of '
                                  '${formatBytes(t.totalBytes)}, '
                                  '${t.filesDone} of ${_count(t.totalFiles)}',
                        style: text.bodySmall,
                      ),
                    ),
                    if (!t.isSaving)
                      TextButton(
                        onPressed: onCancel,
                        child: const Text('Cancel'),
                      )
                    else
                      const SizedBox(height: 48),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The two devices drift together as the transfer completes.
class _ApproachStage extends StatelessWidget {
  const _ApproachStage({required this.transfer});

  final ActiveTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: transfer.fraction),
      duration: AppMotion.duration(context, AppMotion.emphasized),
      curve: Curves.easeOut,
      builder: (context, t, _) => LayoutBuilder(
        builder: (context, box) {
          const disc = 52.0;
          final nearest = disc / 2 / box.maxWidth;
          final gap = lerpDouble(0.36, nearest, t)!;
          Widget node({required bool self}) => Positioned(
            left: (0.5 + (self ? -gap : gap)) * box.maxWidth - disc / 2,
            top: box.maxHeight / 2 - disc / 2,
            child: IconDisc(
              size: disc,
              background: self ? c.self : c.peer,
              child: Icon(
                self == transfer.isSend ? AppIcons.send : AppIcons.receive,
                size: 22,
                color: c.onSelf,
              ),
            ),
          );
          return Stack(
            children: [
              Positioned.fill(
                child: RadarLink(
                  self: Offset((0.5 - gap) * box.maxWidth, box.maxHeight / 2),
                  peer: Offset((0.5 + gap) * box.maxWidth, box.maxHeight / 2),
                  isSend: transfer.isSend,
                  progress: t,
                  clearance: disc / 2,
                ),
              ),
              node(self: true),
              node(self: false),
            ],
          );
        },
      ),
    );
  }
}

class _FinishedTransfer extends StatelessWidget {
  const _FinishedTransfer({required this.transfer, this.onResume});

  final ActiveTransfer transfer;

  /// Continues a failed send, where that is possible.
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final t = transfer;
    final error = t.error;
    final showError =
        error != null && t.status != 'cancelled' && t.status != 'rejected';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconDisc.direction(context, isSend: t.isSend),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${t.isSend ? 'To' : 'From'} ${t.peerName}',
                  style: text.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  t.totalBytes > 0
                      ? '${_count(t.totalFiles)}, ${formatBytes(t.totalBytes)}'
                      : _count(t.totalFiles),
                  style: text.bodySmall,
                ),
                if (showError)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      describeError(error),
                      style: text.bodySmall?.copyWith(color: c.danger),
                    ),
                  ),
                if (onResume != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                      onPressed: onResume,
                      child: const Text('Resume'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          transferStatusTag(context, t.status),
        ],
      ),
    );
  }
}

/// The label for a transfer status, shared with History.
StatusTag transferStatusTag(BuildContext context, String status) {
  final c = context.colors;
  final (label, icon, color, background) = switch (status) {
    'completed' => ('Done', AppIcons.check, c.trust, c.trustSoft),
    'rejected' => ('Declined', AppIcons.close, c.inkSoft, c.raised),
    'cancelled' => ('Cancelled', AppIcons.close, c.inkSoft, c.raised),
    'failed' => ('Failed', AppIcons.error, c.danger, c.dangerSoft),
    'pending' => ('Waiting', AppIcons.pending, c.warn, c.warnSoft),
    _ => ('In progress', AppIcons.transfers, c.self, c.selfSoft),
  };
  return StatusTag(
    label: label,
    icon: icon,
    color: color,
    background: background,
  );
}
