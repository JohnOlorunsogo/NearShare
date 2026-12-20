import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

/// Enterprise transfer telemetry deck featuring live KPI Bento tiles, Lottie
/// packet-stream indicators, rolling throughput sparklines, and prism progress.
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
                child: IllustratedEmptyState(
                  illustrationAsset: AppAssets.illustTransfer,
                  lottieOverlayAsset: AppAssets.animTransferBeam,
                  title: 'No active transfers',
                  description:
                      'Select any nearby peer to stream files or folders over '
                      'end-to-end encrypted local QUIC.',
                  action: FilledButton.tonalIcon(
                    onPressed: () => context.go('/nearby'),
                    icon: const Icon(AppIcons.nearby, size: 17),
                    label: const Text('Browse nearby'),
                  ),
                ),
              ),
            );
          }

          return ResponsivePageBody(
            maxWidth: 880,
            child: ListView(
              padding: padding,
              children: [
                FadeSlideEntrance(
                  child: _TelemetryKpiRow(
                    activeCount: activeTransfers.length,
                    totalCount: transfers.length,
                    totalSpeedBps: totalSpeed,
                  ),
                ),
                const SizedBox(height: 18),
                const SectionHeader(title: 'Session streams'),
                ...List<Widget>.generate(transfers.length, (index) {
                  final transfer = transfers[index];
                  return Padding(
                    key: ValueKey<String>(transfer.transferId),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, index),
                      child: _TelemetryTransferCard(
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

class _TelemetryKpiRow extends StatelessWidget {
  const _TelemetryKpiRow({
    required this.activeCount,
    required this.totalCount,
    required this.totalSpeedBps,
  });

  final int activeCount;
  final int totalCount;
  final int totalSpeedBps;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final tiles = [
          _KpiTile(
            label: 'ACTIVE STREAMS',
            value: '$activeCount / $totalCount',
            accent: prism.brand,
            badge: const DuotoneSvgBadge(
              assetPath: AppAssets.badgeQuic,
              size: 34,
            ),
          ),
          _KpiTile(
            label: 'THROUGHPUT',
            value: totalSpeedBps > 0
                ? '${formatBytes(totalSpeedBps)}/s'
                : 'Idle',
            accent: prism.signalActive,
            badge: Icon(AppIcons.bolt, color: prism.signalActive, size: 20),
          ),
          _KpiTile(
            label: 'VERIFICATION',
            value: 'BLAKE3',
            accent: prism.signalTrust,
            badge: const DuotoneSvgBadge(
              assetPath: AppAssets.badgeBlake3,
              size: 34,
            ),
          ),
        ];

        if (compact) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: tiles[0]),
                  const SizedBox(width: 10),
                  Expanded(child: tiles[1]),
                ],
              ),
              const SizedBox(height: 10),
              tiles[2],
            ],
          );
        }

        return Row(
          children: [
            Expanded(child: tiles[0]),
            const SizedBox(width: 12),
            Expanded(child: tiles[1]),
            const SizedBox(width: 12),
            Expanded(child: tiles[2]),
          ],
        );
      },
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.accent,
    required this.badge,
  });

  final String label;
  final String value;
  final Color accent;
  final Widget badge;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return PrismCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppTypography.overline(prism.inkMuted)),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.mono(
                    color: accent,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ExcludeSemantics(child: badge),
        ],
      ),
    );
  }
}

class _TelemetryTransferCard extends StatelessWidget {
  const _TelemetryTransferCard({required this.transfer, this.onCancel});

  final ActiveTransfer transfer;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;
    final pct = (transfer.fraction * 100).round();
    final visual = _statusVisual(transfer.status, prism);
    final sparkSamples = transfer.speedSamples.length >= 2
        ? transfer.speedSamples
        : <double>[
            transfer.speedBps * 0.65,
            transfer.speedBps * 0.85,
            transfer.speedBps.toDouble(),
          ];

    return PrismCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!transfer.isTerminal)
                PrismLottie(
                  assetPath: AppAssets.animTransferBeam,
                  width: 56,
                  height: 28,
                  trigger: transfer.bytesDone,
                )
              else
                DuotoneSvgBadge(
                  assetPath: transfer.status == 'completed'
                      ? AppAssets.badgeBlake3
                      : AppAssets.badgeQuic,
                  size: 38,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      transfer.peerName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: prism.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${transfer.filesDone}/${transfer.totalFiles} '
                      '${transfer.totalFiles == 1 ? 'file' : 'files'}',
                      style: AppTypography.mono(
                        color: prism.inkMuted,
                        fontSize: 11.5,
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
          if (!transfer.isTerminal && transfer.speedBps > 0) ...[
            const SizedBox(height: 12),
            ThroughputSparkline(
              samples: sparkSamples,
              color: prism.signalActive,
              height: 30,
            ),
          ],
          const SizedBox(height: 14),
          AnimatedProgressBar(
            value: transfer.status == 'pending' ? null : transfer.fraction,
            semanticLabel: 'Transfer progress $pct percent',
            usePrismGradient:
                !transfer.isTerminal || transfer.status == 'completed',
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
                      style: AppTypography.mono(
                        color: prism.inkSecondary,
                        fontSize: 12,
                      ),
                    ),
                    if (transfer.speedBps > 0 && !transfer.isTerminal)
                      Text(
                        '${formatBytes(transfer.speedBps)}/s',
                        style: AppTypography.mono(
                          color: prism.signalActive,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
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
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: prism.signalDangerSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: prism.signalDanger.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      AppIcons.error,
                      size: 16,
                      color: prism.signalDanger,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      transfer.error!,
                      style: TextStyle(fontSize: 12.5, color: prism.inkPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  _StatusVisual _statusVisual(String status, PrismTokens prism) {
    return switch (status) {
      'completed' => _StatusVisual(
        label: 'Verified',
        icon: AppIcons.checkCircle,
        bg: prism.signalTrustSoft,
        fg: prism.signalTrust,
        barColor: prism.signalTrust,
      ),
      'failed' || 'rejected' => _StatusVisual(
        label: status == 'rejected' ? 'Declined' : 'Failed',
        icon: AppIcons.error,
        bg: prism.signalDangerSoft,
        fg: prism.signalDanger,
        barColor: prism.signalDanger,
      ),
      'cancelled' => _StatusVisual(
        label: 'Cancelled',
        icon: AppIcons.close,
        bg: prism.surface2,
        fg: prism.inkMuted,
        barColor: prism.inkMuted,
      ),
      'pending' => _StatusVisual(
        label: 'Negotiating',
        icon: AppIcons.pending,
        bg: prism.surface2,
        fg: prism.inkSecondary,
        barColor: prism.brand,
      ),
      _ => _StatusVisual(
        label: 'Streaming',
        icon: AppIcons.bolt,
        bg: prism.signalActiveSoft,
        fg: prism.signalActive,
        barColor: prism.brand,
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
