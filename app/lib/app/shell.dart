import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../core/ui/app_icons.dart';
import '../core/ui/app_layout.dart';
import '../core/ui/app_motion.dart';
import '../core/ui/app_typography.dart';
import '../core/ui/prism_tokens.dart';
import '../features/transfer/presentation/incoming_offer_sheet.dart';
import '../features/transfer/presentation/sas_dialog.dart';

/// Adaptive enterprise application shell providing:
/// - Expanded Desktop Sidebar (`>= 840px`) with brand mark, local node status
///   capsule, animated Lucide navigation tiles, and a live transfer mini-dock.
/// - Medium Tablet Rail (`600-839px`) with compact Lucide icons and badges.
/// - Compact Mobile Navigation Bar (`< 600px`) with floating active-transfer
///   toast pill when files are streaming on another tab.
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
        _tabAnim.forward(from: 0.76);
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

    final activeTransfers = ref.watch(
      engineUiProvider.select(
        (ui) =>
            ui.transferList.where((t) => !t.isTerminal).toList(growable: false),
      ),
    );
    final destinations = _buildDestinations(activeTransfers.length);
    final currentIndex = widget.navigationShell.currentIndex;

    return LayoutBuilder(
      builder: (context, constraints) {
        final sizeClass = AppSpacing.sizeClassForWidth(constraints.maxWidth);
        final body = FadeTransition(
          opacity: _tabFade,
          child: widget.navigationShell,
        );

        if (sizeClass == WindowSizeClass.compact) {
          final showMiniDock = activeTransfers.isNotEmpty && currentIndex != 1;
          return Scaffold(
            body: Column(
              children: [
                Expanded(child: body),
                if (showMiniDock)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: _LiveTransferMiniDock(
                      transfers: activeTransfers,
                      onTap: () => _goBranch(1),
                    ),
                  ),
              ],
            ),
            bottomNavigationBar: _CompactNavigationBar(
              selectedIndex: currentIndex,
              destinations: destinations,
              onSelected: _goBranch,
            ),
          );
        }

        if (sizeClass == WindowSizeClass.medium) {
          return Scaffold(
            body: Row(
              children: [
                _MediumNavigationRail(
                  selectedIndex: currentIndex,
                  destinations: destinations,
                  onSelected: _goBranch,
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            ),
          );
        }

        return Scaffold(
          body: Row(
            children: [
              _ExpandedEnterpriseSidebar(
                selectedIndex: currentIndex,
                destinations: destinations,
                activeTransfers: activeTransfers,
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
      const _NavDestinationData(label: 'Nearby', icon: AppIcons.nearby),
      _NavDestinationData(
        label: 'Transfers',
        icon: AppIcons.transfers,
        badgeCount: activeCount,
      ),
      const _NavDestinationData(label: 'History', icon: AppIcons.history),
      const _NavDestinationData(label: 'Devices', icon: AppIcons.devices),
      const _NavDestinationData(label: 'Settings', icon: AppIcons.settings),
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

class _ExpandedEnterpriseSidebar extends ConsumerWidget {
  const _ExpandedEnterpriseSidebar({
    required this.selectedIndex,
    required this.destinations,
    required this.activeTransfers,
    required this.onSelected,
  });

  final int selectedIndex;
  final List<_NavDestinationData> destinations;
  final List<ActiveTransfer> activeTransfers;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prism = context.prism;
    final deviceName = ref.watch(
      appSettingsProvider.select((s) => s.value?.deviceName ?? 'Near Share'),
    );
    final boot = ref.watch(engineBootstrapProvider);

    return DecoratedBox(
      decoration: BoxDecoration(color: prism.surface1),
      child: SafeArea(
        child: SizedBox(
          width: 236,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      const BrandLogoMark(size: 36),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Near Share',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: prism.inkPrimary,
                              ),
                            ),
                            Text(
                              'QUIC • mTLS',
                              style: AppTypography.mono(
                                color: prism.inkMuted,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SidebarLocalNodeCapsule(deviceName: deviceName, boot: boot),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 8),
                  child: Text(
                    'WORKSPACE',
                    style: AppTypography.overline(prism.inkMuted),
                  ),
                ),
                ...List<Widget>.generate(destinations.length, (index) {
                  final dest = destinations[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _SidebarNavTile(
                      data: dest,
                      selected: index == selectedIndex,
                      onTap: () => onSelected(index),
                    ),
                  );
                }),
                const Spacer(),
                if (activeTransfers.isNotEmpty)
                  _LiveTransferMiniDock(
                    transfers: activeTransfers,
                    onTap: () => onSelected(1),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarLocalNodeCapsule extends StatelessWidget {
  const _SidebarLocalNodeCapsule({
    required this.deviceName,
    required this.boot,
  });

  final String deviceName;
  final AsyncValue<EngineStartInfo> boot;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final portLabel = boot.maybeWhen(
      data: (info) => ':${info.port}',
      orElse: () => 'boot',
    );
    final isReady = boot.hasValue;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: prism.surface2,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: prism.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isReady ? prism.signalTrust : prism.signalWarn,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              deviceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: prism.inkPrimary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            portLabel,
            style: AppTypography.mono(color: prism.inkMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.data,
    required this.selected,
    required this.onTap,
  });

  final _NavDestinationData data;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final duration = AppMotion.duration(context, AppMotion.fast);

    return Semantics(
      button: true,
      selected: selected,
      label: data.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.enterCurve,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? prism.brandSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? prism.brand.withValues(alpha: 0.28)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    data.icon,
                    size: 18,
                    color: selected ? prism.brand : prism.inkMuted,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    data.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected ? prism.inkPrimary : prism.inkSecondary,
                    ),
                  ),
                ),
                if (data.badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: prism.brand,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${data.badgeCount}',
                      style: AppTypography.mono(
                        color: prism.onBrand,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MediumNavigationRail extends StatelessWidget {
  const _MediumNavigationRail({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  final int selectedIndex;
  final List<_NavDestinationData> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: NavigationRail(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        labelType: NavigationRailLabelType.all,
        leading: const Padding(
          padding: EdgeInsets.only(top: 10, bottom: 16),
          child: BrandLogoMark(size: 36),
        ),
        destinations: destinations
            .map(
              (d) => NavigationRailDestination(
                icon: _BadgedNavIcon(icon: d.icon, count: d.badgeCount),
                label: Text(d.label),
              ),
            )
            .toList(growable: false),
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
    final prism = context.prism;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: prism.borderSubtle)),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        destinations: destinations
            .map(
              (d) => NavigationDestination(
                icon: _BadgedNavIcon(icon: d.icon, count: d.badgeCount),
                label: d.label,
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _LiveTransferMiniDock extends StatelessWidget {
  const _LiveTransferMiniDock({required this.transfers, required this.onTap});

  final List<ActiveTransfer> transfers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final primary = transfers.first;
    final totalSpeed = transfers.fold<int>(0, (sum, t) => sum + t.speedBps);
    final pct = (primary.fraction * 100).round();

    return Material(
      color: prism.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: prism.borderStrong),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      AppIcons.bolt,
                      size: 15,
                      color: prism.signalActive,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      transfers.length == 1
                          ? primary.peerName
                          : '${transfers.length} active streams',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: prism.inkPrimary,
                      ),
                    ),
                  ),
                  Text(
                    totalSpeed > 0 ? '${formatBytes(totalSpeed)}/s' : '$pct%',
                    style: AppTypography.mono(
                      color: prism.signalActive,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AnimatedProgressBar(
                value: primary.status == 'pending' ? null : primary.fraction,
                semanticLabel: 'Active transfer $pct percent',
                height: 5,
              ),
            ],
          ),
        ),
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
    this.badgeCount = 0,
  });

  final String label;
  final IconData icon;
  final int badgeCount;
}
