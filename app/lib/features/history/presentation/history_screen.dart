import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../transfer/presentation/transfers_screen.dart'
    show transferStatusTag;

enum _Filter { all, received, sent }

/// Past transfers, searchable by device or file name.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _clear() async {
    final agreed = await confirmAction(
      context,
      title: 'Clear history?',
      message:
          'This removes the list and any unfinished downloads. Files you '
          'received stay where they are.',
      action: 'Clear history',
    );
    if (!agreed) return;
    try {
      await ref.read(engineRepositoryProvider).clearHistory();
      ref.invalidate(historyProvider);
    } catch (e) {
      if (mounted) showNotice(context, describeError(e));
    }
  }

  bool _matches(TransferRecord r) {
    final isSend = r.direction == 'send';
    if (_filter == _Filter.sent && !isSend) return false;
    if (_filter == _Filter.received && isSend) return false;
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty ||
        r.peerName.toLowerCase().contains(q) ||
        r.files.any((f) => f.name.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(historyProvider);
    return AppPage(
      title: 'History',
      actions: [
        if (history.value?.isNotEmpty ?? false)
          TextButton(onPressed: _clear, child: const Text('Clear')),
      ],
      children: [
        history.when(
          loading: () => const LoadingBlock(),
          error: (e, _) => ErrorNotice(
            message: "Couldn't load your history. ${describeError(e)}",
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(historyProvider),
          ),
          data: (records) => records.isEmpty
              ? const EmptyState(
                  illustration: AppAssets.illustHistory,
                  title: 'No transfers yet',
                  description:
                      'Everything you send or receive is listed here. The list '
                      'stays on this device.',
                )
              : _buildList(context, records),
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context, List<TransferRecord> records) {
    final text = Theme.of(context).textTheme;
    final shown = records.where(_matches).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SlidingTabs<_Filter>(
          selected: _filter,
          onChanged: (f) => setState(() => _filter = f),
          options: const [
            TabOption(
              value: _Filter.all,
              label: 'All',
              icon: AppIcons.transfers,
            ),
            TabOption(
              value: _Filter.received,
              label: 'Received',
              icon: AppIcons.receive,
            ),
            TabOption(value: _Filter.sent, label: 'Sent', icon: AppIcons.send),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            fillColor: context.colors.surface,
            hintText: 'Search devices and files',
            prefixIcon: const Icon(AppIcons.search, size: 18),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(AppIcons.close, size: 16),
                  ),
          ),
        ),
        const SizedBox(height: 20),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Column(
              children: [
                Text('No matches', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Try another name, or switch to All.',
                  style: text.bodyMedium,
                ),
              ],
            ),
          )
        else
          for (final r in shown)
            Padding(
              key: ValueKey(r.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _RecordCard(record: r),
            ),
      ],
    );
  }
}

class _RecordCard extends StatefulWidget {
  const _RecordCard({required this.record});

  final TransferRecord record;

  @override
  State<_RecordCard> createState() => _RecordCardState();
}

class _RecordCardState extends State<_RecordCard> {
  /// A sent folder can hold thousands of files, too many to lay out at once.
  static const _visible = 100;

  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final r = widget.record;
    final isSend = r.direction == 'send';
    final duration = AppMotion.duration(context, AppMotion.medium);
    final count = r.files.length;
    final summary = count == 1
        ? r.files.first.name
        : '$count files, ${formatBytes(r.totalBytes)}';

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Semantics(
            expanded: count == 0 ? null : _open,
            child: InkWell(
              onTap: count == 0 ? null : () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    IconDisc.direction(context, isSend: isSend),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${isSend ? 'To' : 'From'} ${r.peerName}',
                            style: text.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: c.inkSoft),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatWhen(context, r.createdAtEpochSec),
                            style: text.bodySmall?.copyWith(color: c.inkMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    transferStatusTag(context, r.status),
                    if (count > 0) ...[
                      const SizedBox(width: 8),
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
                  ],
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
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Panel(
                      color: c.inset,
                      radius: AppRadius.row,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          for (final f in r.files.take(_visible))
                            FileRow(name: f.name, size: f.size),
                          if (count > _visible)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                'and ${count - _visible} more',
                                style: text.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
