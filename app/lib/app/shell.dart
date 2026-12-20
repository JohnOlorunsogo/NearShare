import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../core/ui/app_layout.dart';
import '../core/ui/app_motion.dart';
import '../features/transfer/presentation/incoming_offer_sheet.dart';
import '../features/transfer/presentation/sas_dialog.dart';

/// Adaptive navigation shell providing a bottom [NavigationBar] on compact
/// screens, a compact [NavigationRail] on medium screens, and an extended
/// sidebar [NavigationRail] on desktop windows.
///
/// Also coordinates global SAS verification dialogs and incoming file offer
/// sheets.
class AppShell extends ConsumerStatefulWidget {
  /// Creates an [AppShell].
  const AppShell({required this.navigationShell, super.key});

  /// Persistent indexed branch shell provided by `go_router`.
  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  String? _shownSasSessionId;
  String? _shownOfferId;
  int _lastIndex = 0;

  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    duration: AppMotion.fast,
    value: 1,
  );
  late final Animation<double> _tabFade = CurvedAnimation(
    parent: _tabAnim,
    curve: AppMotion.enterCurve,
  );

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.navigationShell.currentIndex;
    if (nextIndex != _lastIndex) {
      _lastIndex = nextIndex;
      if (!MediaQuery.disableAnimationsOf(context)) {
        _tabAnim.forward(from: 0.72);
      }
    }
  }

  @override
  void dispose() {
    _tabAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _listenGlobalPrompts();

    final activeCount = ref.watch(
      engineUiProvider.select(
        (ui) => ui.transferList.where((t) => !t.isTerminal).length,
      ),
    );
    final destinations = _buildDestinations(activeCount);

    return LayoutBuilder(
      builder: (context, constraints) {
        final sizeClass = AppSpacing.sizeClassForWidth(constraints.maxWidth);
        final body = FadeTransition(
          opacity: _tabFade,
          child: widget.navigationShell,
        );

        if (sizeClass == WindowSizeClass.compact) {
          return Scaffold(
            body: body,
            bottomNavigationBar: _CompactNavigationBar(
              selectedIndex: widget.navigationShell.currentIndex,
              destinations: destinations,
              onSelected: _goBranch,
            ),
          );
        }

        return Scaffold(
          body: Row(
            children: [
              _AdaptiveSideRail(
                selectedIndex: widget.navigationShell.currentIndex,
                extended: sizeClass == WindowSizeClass.expanded,
                destinations: destinations,
                onSelected: _goBranch,
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }

  void _listenGlobalPrompts() {
    ref.listen<EngineUiState>(engineUiProvider, (prev, next) {
      final sas = next.pendingSas;
      if (sas != null && sas.sessionId != _shownSasSessionId) {
        _shownSasSessionId = sas.sessionId;
        _presentSasDialog(sas);
      } else if (sas == null) {
        _shownSasSessionId = null;
      }

      final offer = next.pendingOffer;
      if (offer != null && offer.transferId != _shownOfferId) {
        _shownOfferId = offer.transferId;
        _presentOfferSheet(offer);
      } else if (offer == null) {
        _shownOfferId = null;
      }
    });
  }

  List<_NavDestinationData> _buildDestinations(int activeCount) {
    return [
      const _NavDestinationData(
        label: 'Nearby',
        icon: Icons.radar_rounded,
        selectedIcon: Icons.radar_rounded,
      ),
      _NavDestinationData(
        label: 'Transfers',
        icon: Icons.swap_vert_rounded,
        selectedIcon: Icons.swap_vert_rounded,
        badgeCount: activeCount,
      ),
      const _NavDestinationData(
        label: 'History',
        icon: Icons.history_rounded,
        selectedIcon: Icons.history_rounded,
      ),
      const _NavDestinationData(
        label: 'Devices',
        icon: Icons.verified_user_outlined,
        selectedIcon: Icons.verified_user_rounded,
      ),
      const _NavDestinationData(
        label: 'Settings',
        icon: Icons.tune_rounded,
        selectedIcon: Icons.tune_rounded,
      ),
    ];
  }

  void _goBranch(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  void _presentSasDialog(SasPrompt prompt) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SasVerificationDialog(
        prompt: prompt,
        onDecision: ({required matches, required trust}) {
          ref
              .read(engineUiProvider.notifier)
              .confirmSas(matches: matches, trust: trust);
        },
      ),
    );
  }

  void _presentOfferSheet(IncomingOffer offer) {
    showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      builder: (_) => IncomingOfferSheet(
        offer: offer,
        onRespond: ({required accept}) {
          ref.read(engineUiProvider.notifier).respondOffer(accept: accept);
          if (accept && mounted) {
            context.go('/transfers');
          }
        },
      ),
    );
  }
}

class _CompactNavigationBar extends StatelessWidget {
  const _CompactNavigationBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  final int selectedIndex;
  final List<_NavDestinationData> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        destinations: destinations
            .map(
              (d) => NavigationDestination(
                icon: _BadgedNavIcon(icon: d.icon, count: d.badgeCount),
                selectedIcon: _BadgedNavIcon(
                  icon: d.selectedIcon,
                  count: d.badgeCount,
                ),
                label: d.label,
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _AdaptiveSideRail extends StatelessWidget {
  const _AdaptiveSideRail({
    required this.selectedIndex,
    required this.extended,
    required this.destinations,
    required this.onSelected,
  });

  final int selectedIndex;
  final bool extended;
  final List<_NavDestinationData> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SafeArea(
      child: NavigationRail(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        extended: extended,
        minExtendedWidth: 204,
        labelType: extended
            ? NavigationRailLabelType.none
            : NavigationRailLabelType.all,
        leading: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ExcludeSemantics(
                  child: Icon(
                    Icons.near_me_rounded,
                    size: 20,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              if (extended) ...[
                const SizedBox(width: 12),
                Text(
                  'Near Share',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ],
          ),
        ),
        destinations: destinations
            .map(
              (d) => NavigationRailDestination(
                icon: _BadgedNavIcon(icon: d.icon, count: d.badgeCount),
                selectedIcon: _BadgedNavIcon(
                  icon: d.selectedIcon,
                  count: d.badgeCount,
                ),
                label: Text(d.label),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _BadgedNavIcon extends StatelessWidget {
  const _BadgedNavIcon({required this.icon, required this.count});

  final IconData icon;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return Icon(icon);
    return Badge.count(count: count, child: Icon(icon));
  }
}

class _NavDestinationData {
  const _NavDestinationData({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.badgeCount = 0,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final int badgeCount;
}
