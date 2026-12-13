import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';

/// Displays active and recently finished in-session transfers with live speed
/// and progress indicators.
class TransfersScreen extends ConsumerWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transfers = ref.watch(engineUiProvider).transferList;

    return Scaffold(
      appBar: AppBar(title: const Text('Transfers')),
      body: transfers.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.swap_vert_rounded,
                      size: 44,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    const Text('No active transfers'),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: transfers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final t = transfers[index];
                return _TransferCard(
                  transfer: t,
                  onCancel: t.isTerminal
                      ? null
                      : () => ref
                            .read(engineUiProvider.notifier)
                            .cancelTransfer(t.transferId),
                );
              },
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
    final pct = (transfer.fraction * 100).round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    transfer.peerName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Chip(label: Text(transfer.status.replaceAll('_', ' '))),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              label: 'Transfer progress $pct percent',
              child: LinearProgressIndicator(
                value: transfer.status == 'pending' ? null : transfer.fraction,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '${formatBytes(transfer.bytesDone)} / '
                  '${formatBytes(transfer.totalBytes)} ($pct%)',
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  '${transfer.filesDone}/${transfer.totalFiles} files',
                  style: theme.textTheme.bodySmall,
                ),
                if (transfer.speedBps > 0 && !transfer.isTerminal)
                  Text(
                    '${formatBytes(transfer.speedBps)}/s',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            if (transfer.error != null) ...[
              const SizedBox(height: 6),
              Text(
                transfer.error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (onCancel != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
