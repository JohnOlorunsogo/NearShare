import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

enum _HistoryFilter { all, received, sent }

/// Displays persisted offline transfer history with direction filtering and
/// animated expandable file lists.
class HistoryScreen extends ConsumerStatefulWidget {
  /// Creates a [HistoryScreen].
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _HistoryFilter _filter = _HistoryFilter.all;

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(historyProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: 'Refresh history',
              onPressed: () => ref.invalidate(historyProvider),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
            child: historyAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: padding,
                  child: Text('Error loading history: $err'),
                ),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return Padding(
                    padding: padding,
                    child: const EmptyStateView(
                      icon: Icons.history_rounded,
                      title: 'No past transfers yet',
                      description:
                          'Files you send or receive offline will appear here '
                          'for quick reference.',
                    ),
                  );
                }

                final filtered = _applyFilter(items);
                return ListView(
                  padding: padding,
                  children: [
                    _HistoryFilterBar(
                      selected: _filter,
                      onSelected: (next) => setState(() => _filter = next),
                    ),
                    const SizedBox(height: 16),
                    if (filtered.isEmpty)
                      const EmptyStateView(
                        icon: Icons.filter_list_rounded,
                        title: 'No matching transfers',
                        description: 'Try switching the direction filter.',
                      )
                    else
                      ...List<Widget>.generate(filtered.length, (index) {
                        final record = filtered[index];
                        return Padding(
                          key: ValueKey<String>(record.id),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FadeSlideEntrance(
                            delay: AppMotion.staggerDelay(context, index),
                            child: _HistoryRecordCard(record: record),
                          ),
                        );
                      }),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  List<TransferRecord> _applyFilter(List<TransferRecord> items) {
    return switch (_filter) {
      _HistoryFilter.all => items,
      _HistoryFilter.received =>
        items.where((r) => r.direction != 'send').toList(growable: false),
      _HistoryFilter.sent =>
        items.where((r) => r.direction == 'send').toList(growable: false),
    };
  }
}

class _HistoryFilterBar extends StatelessWidget {
  const _HistoryFilterBar({required this.selected, required this.onSelected});

  final _HistoryFilter selected;
  final ValueChanged<_HistoryFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('All'),
          selected: selected == _HistoryFilter.all,
          onSelected: (_) => onSelected(_HistoryFilter.all),
        ),
        ChoiceChip(
          label: const Text('Received'),
          selected: selected == _HistoryFilter.received,
          onSelected: (_) => onSelected(_HistoryFilter.received),
        ),
        ChoiceChip(
          label: const Text('Sent'),
          selected: selected == _HistoryFilter.sent,
          onSelected: (_) => onSelected(_HistoryFilter.sent),
        ),
      ],
    );
  }
}

class _HistoryRecordCard extends StatefulWidget {
  const _HistoryRecordCard({required this.record});

  final TransferRecord record;

  @override
  State<_HistoryRecordCard> createState() => _HistoryRecordCardState();
}

class _HistoryRecordCardState extends State<_HistoryRecordCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final record = widget.record;
    final isSend = record.direction == 'send';
    final hasFiles = record.files.isNotEmpty;
    final noun = record.files.length == 1 ? 'file' : 'files';
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: hasFiles
                ? () => setState(() => _expanded = !_expanded)
                : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSend
                          ? scheme.primaryContainer
                          : scheme.secondaryContainer,
                    ),
                    child: ExcludeSemantics(
                      child: Icon(
                        isSend
                            ? Icons.north_east_rounded
                            : Icons.south_west_rounded,
                        size: 20,
                        color: isSend
                            ? scheme.onPrimaryContainer
                            : scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${isSend ? 'Sent to' : 'Received from'} '
                          '${record.peerName}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${record.files.length} $noun • '
                          '${formatBytes(record.totalBytes)} • '
                          '${record.status.replaceAll('_', ' ')}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasFiles)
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
            child: _expanded && hasFiles
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      border: Border(
                        top: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Column(
                        children: record.files
                            .map(
                              (file) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    ExcludeSemantics(
                                      child: Icon(
                                        Icons.insert_drive_file_outlined,
                                        size: 16,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        file.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      formatBytes(file.size),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(growable: false),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
