import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

/// Displays live and recently completed session transfers with smoothly
/// interpolated progress bars and tabular speed telemetry.
class TransfersScreen extends ConsumerWidget {
  /// Creates a [TransfersScreen].
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transfers = ref.watch(engineUiProvider.select((s) => s.transferList));
    final activeTransfers = transfers
        .where((t) => !t.isTerminal)
        .toList(growable: false);
    final totalSpeed = activeTransfers.fold<int>(
      0,
      (sum, t) => sum + t.speedBps,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Transfers')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          if (transfers.isEmpty) {
            return ResponsivePageBody(
              child: Padding(
                padding: padding,
                child: EmptyStateView(
                  icon: Icons.swap_vert_rounded,
                  title: 'No active transfers',
                  description:
                      'Select any nearby device to share photos, videos, or '
                      'folders directly over local Wi-Fi.',
                  action: FilledButton.tonalIcon(
                    onPressed: () => context.go('/nearby'),
                    icon: const Icon(Icons.radar_rounded, size: 18),
                    label: const Text('Browse nearby'),
                  ),
                ),
              ),
            );
          }

          return ResponsivePageBody(
            child: ListView(
              padding: padding,
              children: [
                if (activeTransfers.isNotEmpty) ...[
                  FadeSlideEntrance(
                    child: _TransferSummaryStrip(
                      activeCount: activeTransfers.length,
                      totalSpeedBps: totalSpeed,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                ...List<Widget>.generate(transfers.length, (index) {
                  final transfer = transfers[index];
                  return Padding(
                    key: ValueKey<String>(transfer.transferId),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, index),
                      child: _TransferCard(
                        transfer: transfer,
                        onCancel: transfer.isTerminal
                            ? null
                            : () => ref
                                  .read(engineUiProvider.notifier)
                                  .cancelTransfer(transfer.transferId),
                      ),
                    ),
                  );
                }),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TransferSummaryStrip extends StatelessWidget {
  const _TransferSummaryStrip({
    required this.activeCount,
    required this.totalSpeedBps,
  });

  final int activeCount;
  final int totalSpeedBps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final noun = activeCount == 1 ? 'transfer' : 'transfers';

    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(Icons.bolt_rounded, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$activeCount active $noun',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
            if (totalSpeedBps > 0)
              Text(
                '${formatBytes(totalSpeedBps)}/s',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onPrimaryContainer,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({required this.transfer, this.onCancel});

  final ActiveTransfer transfer;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pct = (transfer.fraction * 100).round();
    final visual = _statusVisual(transfer.status, scheme);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.surfaceContainerHigh,
                  ),
                  child: ExcludeSemantics(
                    child: Icon(
                      Icons.swap_horiz_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transfer.peerName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${transfer.filesDone} of ${transfer.totalFiles} '
                        '${transfer.totalFiles == 1 ? 'file' : 'files'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedStatusPill(
                  label: visual.label,
                  icon: visual.icon,
                  backgroundColor: visual.bg,
                  foregroundColor: visual.fg,
                ),
              ],
            ),
            const SizedBox(height: 16),
            AnimatedProgressBar(
              value: transfer.status == 'pending' ? null : transfer.fraction,
              semanticLabel: 'Transfer progress $pct percent',
              color: visual.barColor,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        '${formatBytes(transfer.bytesDone)} / '
                        '${formatBytes(transfer.totalBytes)} ($pct%)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (transfer.speedBps > 0 && !transfer.isTerminal)
                        Text(
                          '${formatBytes(transfer.speedBps)}/s',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                if (onCancel != null)
                  TextButton(onPressed: onCancel, child: const Text('Cancel')),
              ],
            ),
            if (transfer.error != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: scheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        transfer.error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  _StatusVisual _statusVisual(String status, ColorScheme scheme) {
    return switch (status) {
      'completed' => _StatusVisual(
        label: 'Completed',
        icon: Icons.check_circle_outline_rounded,
        bg: scheme.secondaryContainer,
        fg: scheme.onSecondaryContainer,
        barColor: scheme.primary,
      ),
      'failed' || 'rejected' => _StatusVisual(
        label: status == 'rejected' ? 'Declined' : 'Failed',
        icon: Icons.error_outline_rounded,
        bg: scheme.errorContainer,
        fg: scheme.onErrorContainer,
        barColor: scheme.error,
      ),
      'cancelled' => _StatusVisual(
        label: 'Cancelled',
        icon: Icons.cancel_outlined,
        bg: scheme.surfaceContainerHighest,
        fg: scheme.onSurfaceVariant,
        barColor: scheme.outline,
      ),
      'pending' => _StatusVisual(
        label: 'Waiting',
        icon: Icons.schedule_rounded,
        bg: scheme.surfaceContainerHighest,
        fg: scheme.onSurfaceVariant,
        barColor: scheme.primary,
      ),
      _ => _StatusVisual(
        label: 'Transferring',
        icon: Icons.sync_rounded,
        bg: scheme.primaryContainer,
        fg: scheme.onPrimaryContainer,
        barColor: scheme.primary,
      ),
    };
  }
}

class _StatusVisual {
  const _StatusVisual({
    required this.label,
    required this.icon,
    required this.bg,
    required this.fg,
    required this.barColor,
  });

  final String label;
  final IconData icon;
  final Color bg;
  final Color fg;
  final Color barColor;
}
