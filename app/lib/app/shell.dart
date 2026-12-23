import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../core/ui/app_colors.dart';
import '../core/ui/app_icons.dart';
import '../core/ui/app_layout.dart';
import '../core/ui/app_motion.dart';

/// Main navigation: a floating dock on phones, a side rail on anything wider.
class AppShell extends ConsumerWidget {
  const AppShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  static const _transfersIndex = 1;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref
        .watch(engineUiProvider.select((s) => s.activeTransfers))
        .values
        .where((t) => !t.isTerminal)
        .toList(growable: false);
    final index = navigationShell.currentIndex;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            AppSpacing.sizeClassForWidth(constraints.maxWidth) ==
            WindowSizeClass.compact;
        final nav = _NavItems(
          selected: index,
          runningCount: running.length,
          vertical: !compact,
          onSelected: _go,
        );

        if (compact) {
          return Scaffold(
            extendBody: true,
            body: navigationShell,
            bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (running.isNotEmpty && index != _transfersIndex) ...[
                      _RunningPill(
                        transfers: running,
                        onTap: () => _go(_transfersIndex),
                      ),
                      const SizedBox(height: 8),
                    ],
                    _Dock(child: nav),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          body: Row(
            children: [
              SafeArea(
                right: false,
                child: SizedBox(
                  width: 104,
                  child: Column(
                    children: [
                      const SizedBox(height: 24),
                      const BrandTile(size: 48),
                      const SizedBox(height: 24),
                      Expanded(child: SingleChildScrollView(child: nav)),
                      if (running.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: _RunningRing(
                            transfers: running,
                            onTap: () => _go(_transfersIndex),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(child: navigationShell),
            ],
          ),
        );
      },
    );
  }

  void _go(int index) => navigationShell.goBranch(
    index,
    initialLocation: index == navigationShell.currentIndex,
  );
}

class _Dock extends StatelessWidget {
  const _Dock({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.surface,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: c.isDark ? 0.7 : 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: const EdgeInsets.all(6), child: child),
    );
  }
}

class _NavItems extends StatelessWidget {
  const _NavItems({
    required this.selected,
    required this.runningCount,
    required this.vertical,
    required this.onSelected,
  });

  final int selected;
  final int runningCount;
  final bool vertical;
  final ValueChanged<int> onSelected;

  static const _items = [
    ('Nearby', AppIcons.nearby),
    ('Transfers', AppIcons.transfers),
    ('History', AppIcons.history),
    ('Devices', AppIcons.devices),
    ('Settings', AppIcons.settings),
  ];

  @override
  Widget build(BuildContext context) {
    final children = [
      for (final (i, (label, icon)) in _items.indexed)
        _NavItem(
          label: label,
          icon: icon,
          badge: i == AppShell._transfersIndex ? runningCount : 0,
          selected: i == selected,
          onTap: () => onSelected(i),
        ),
    ];
    // Labels sit in fixed slots, so let them grow only a little.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: vertical
          ? Column(
              children: [
                for (final item in children)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                    child: SizedBox(width: double.infinity, child: item),
                  ),
              ],
            )
          : Row(children: [for (final item in children) Expanded(child: item)]),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = selected ? c.self : c.inkMuted;
    final iconWidget = Icon(icon, size: 21, color: color);

    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.medium),
        curve: AppMotion.enterCurve,
        decoration: BoxDecoration(
          color: selected ? c.selfSoft : c.selfSoft.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (badge > 0)
                    Badge.count(
                      count: badge,
                      backgroundColor: c.peer,
                      textColor: c.onSelf,
                      child: iconWidget,
                    )
                  else
                    iconWidget,
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: selected ? c.ink : c.inkMuted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

({double? progress, String label}) _summarise(List<ActiveTransfer> running) {
  final total = running.fold<int>(0, (n, t) => n + t.totalBytes);
  final done = running.fold<int>(0, (n, t) => n + t.bytesDone);
  final label = running.length == 1
      ? '${running.first.isSend ? 'Sending to' : 'Receiving from'} '
            '${running.first.peerName}'
      : '${running.length} transfers running';
  return (progress: total == 0 ? null : done / total, label: label);
}

/// Phone-size reminder that something is still moving.
class _RunningPill extends StatelessWidget {
  const _RunningPill({required this.transfers, required this.onTap});

  final List<ActiveTransfer> transfers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final summary = _summarise(transfers);
    final progress = summary.progress;
    return Material(
      color: c.raised,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      summary.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (progress != null)
                    Text(
                      '${(progress * 100).floor()}%',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TransferBar(
                value: progress,
                isSend: transfers.first.isSend,
                semanticLabel: summary.label,
                height: 5,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same reminder for the side rail.
class _RunningRing extends StatelessWidget {
  const _RunningRing({required this.transfers, required this.onTap});

  final List<ActiveTransfer> transfers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final summary = _summarise(transfers);
    final progress = summary.progress ?? 0;
    return Tooltip(
      message: summary.label,
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: SizedBox.square(
          dimension: 60,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox.square(
                dimension: 56,
                child: CircularProgressIndicator(
                  value: progress,
                  strokeWidth: 5,
                  strokeCap: StrokeCap.round,
                  color: c.forDirection(isSend: transfers.first.isSend),
                  backgroundColor: c.raised,
                ),
              ),
              Text(
                '${(progress * 100).floor()}%',
                textScaler: TextScaler.noScaling,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
