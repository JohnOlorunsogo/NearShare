import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';

/// Displays persisted offline transfer history loaded from the Rust SQLite store.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(historyProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
        actions: [
          IconButton(
            tooltip: 'Refresh history',
            onPressed: () => ref.invalidate(historyProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: historyAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading history: $err')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(child: Text('No past transfers yet'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) => _HistoryCard(record: items[index]),
          );
        },
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.record});

  final TransferRecord record;

  @override
  Widget build(BuildContext context) {
    final isSend = record.direction == 'send';
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(
            isSend ? Icons.north_east_rounded : Icons.south_west_rounded,
          ),
        ),
        title: Text(
          '${isSend ? 'Sent to' : 'Received from'} ${record.peerName}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${record.files.length} '
          '${record.files.length == 1 ? 'file' : 'files'} • '
          '${formatBytes(record.totalBytes)} • '
          '${record.status.replaceAll('_', ' ')}',
        ),
      ),
    );
  }
}
