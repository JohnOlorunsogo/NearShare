import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

enum _HistoryFilter { all, received, sent }

/// Audit-grade offline transfer ledger featuring volume summary metrics,
/// instant peer/filename search, sliding direction filters, and expandable
/// duotone file manifests.
class HistoryScreen extends ConsumerStatefulWidget {
  /// Creates a [HistoryScreen].
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _HistoryFilter _filter = _HistoryFilter.all;
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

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
              icon: const Icon(AppIcons.refresh, size: 19),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
            maxWidth: 880,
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
                    child: const IllustratedEmptyState(
                      illustrationAsset: AppAssets.illustHistory,
                      title: 'No past transfers yet',
                      description:
                          'Completed and interrupted QUIC sessions are logged '
                          'locally in SQLite with BLAKE3 integrity metadata.',
                    ),
                  );
                }

                final filtered = _applyFilters(items);
                return ListView(
                  padding: padding,
                  children: [
                    FadeSlideEntrance(child: _LedgerSummaryRow(records: items)),
                    const SizedBox(height: 16),
                    _LedgerControlsBar(
                      searchController: _searchController,
                      query: _query,
                      filter: _filter,
                      onQueryChanged: (v) => setState(() => _query = v),
                      onFilterChanged: (next) => setState(() => _filter = next),
                    ),
                    const SizedBox(height: 18),
                    const SectionHeader(title: 'Audit log'),
                    if (filtered.isEmpty)
                      const IllustratedEmptyState(
                        illustrationAsset: AppAssets.illustHistory,
                        title: 'No matching records',
                        description:
                            'Adjust your search filter or direction tab.',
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

  List<TransferRecord> _applyFilters(List<TransferRecord> items) {
    final q = _query.trim().toLowerCase();
    return items
        .where((r) {
          final matchesDir = switch (_filter) {
            _HistoryFilter.all => true,
            _HistoryFilter.received => r.direction != 'send',
            _HistoryFilter.sent => r.direction == 'send',
          };
          if (!matchesDir) return false;
          if (q.isEmpty) return true;
          if (r.peerName.toLowerCase().contains(q)) return true;
          return r.files.any((f) => f.name.toLowerCase().contains(q));
        })
        .toList(growable: false);
  }
}

class _LedgerSummaryRow extends StatelessWidget {
  const _LedgerSummaryRow({required this.records});

  final List<TransferRecord> records;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final totalBytes = records.fold<int>(0, (sum, r) => sum + r.totalBytes);
    final receivedCount = records.where((r) => r.direction != 'send').length;
    final sentCount = records.where((r) => r.direction == 'send').length;

    return Row(
      children: [
        Expanded(
          child: PrismCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'TOTAL VOLUME',
                  style: AppTypography.overline(prism.inkMuted),
                ),
                const SizedBox(height: 4),
                Text(
                  formatBytes(totalBytes),
                  style: AppTypography.mono(
                    color: prism.brand,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: PrismCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('RECEIVED', style: AppTypography.overline(prism.inkMuted)),
                const SizedBox(height: 4),
                Text(
                  '$receivedCount',
                  style: AppTypography.mono(
                    color: prism.signalTrust,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: PrismCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('SENT', style: AppTypography.overline(prism.inkMuted)),
                const SizedBox(height: 4),
                Text(
                  '$sentCount',
                  style: AppTypography.mono(
                    color: prism.signalActive,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LedgerControlsBar extends StatelessWidget {
  const _LedgerControlsBar({
    required this.searchController,
    required this.query,
    required this.filter,
    required this.onQueryChanged,
    required this.onFilterChanged,
  });

  final TextEditingController searchController;
  final String query;
  final _HistoryFilter filter;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<_HistoryFilter> onFilterChanged;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SlidingSegmentedControl<_HistoryFilter>(
          selected: filter,
          onChanged: onFilterChanged,
          segments: const [
            SlidingSegment<_HistoryFilter>(
              value: _HistoryFilter.all,
              label: 'All',
              icon: AppIcons.transfers,
            ),
            SlidingSegment<_HistoryFilter>(
              value: _HistoryFilter.received,
              label: 'Received',
              icon: AppIcons.receive,
            ),
            SlidingSegment<_HistoryFilter>(
              value: _HistoryFilter.sent,
              label: 'Sent',
              icon: AppIcons.send,
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: searchController,
          onChanged: onQueryChanged,
          decoration: InputDecoration(
            hintText: 'Filter by peer or file name...',
            prefixIcon: Icon(AppIcons.search, size: 18, color: prism.inkMuted),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      searchController.clear();
                      onQueryChanged('');
                    },
                    icon: Icon(AppIcons.close, size: 16, color: prism.inkMuted),
                  ),
          ),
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
    final prism = context.prism;
    final record = widget.record;
    final isSend = record.direction == 'send';
    final hasFiles = record.files.isNotEmpty;
    final noun = record.files.length == 1 ? 'file' : 'files';
    final duration = AppMotion.duration(context, AppMotion.medium);

    return PrismCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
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
                        borderRadius: BorderRadius.circular(13),
                        color: isSend ? prism.brandSoft : prism.signalTrustSoft,
                        border: Border.all(
                          color: (isSend ? prism.brand : prism.signalTrust)
                              .withValues(alpha: 0.3),
                        ),
                      ),
                      child: ExcludeSemantics(
                        child: Icon(
                          isSend ? AppIcons.send : AppIcons.receive,
                          size: 19,
                          color: isSend ? prism.brand : prism.signalTrust,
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
                              fontWeight: FontWeight.w800,
                              color: prism.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${record.files.length} $noun • '
                            '${formatBytes(record.totalBytes)} • '
                            '${record.status.replaceAll('_', ' ')}',
                            style: AppTypography.mono(
                              color: prism.inkMuted,
                              fontSize: 11.5,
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
            child: _expanded && hasFiles
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: prism.surface2,
                      border: Border(
                        top: BorderSide(color: prism.borderSubtle),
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
                                  vertical: 5,
                                ),
                                child: Row(
                                  children: [
                                    DuotoneSvgBadge.forFileName(
                                      file.name,
                                      size: 32,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        file.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: prism.inkPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      formatBytes(file.size),
                                      style: AppTypography.mono(
                                        color: prism.inkMuted,
                                        fontSize: 11.5,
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
