import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../features/transfer/presentation/incoming_offer_sheet.dart';
import '../features/transfer/presentation/sas_dialog.dart';

/// Adaptive navigation shell (bottom `NavigationBar` on narrow screens,
/// `NavigationRail` on tablet/desktop) that also presents global SAS dialogs
/// and incoming transfer offer sheets.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  String? _shownSasSessionId;
  String? _shownOfferId;

  @override
  Widget build(BuildContext context) {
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

    final destinations = const [
      _NavItem('Nearby', Icons.radar_rounded),
      _NavItem('Transfers', Icons.swap_vert_rounded),
      _NavItem('History', Icons.history_rounded),
      _NavItem('Devices', Icons.devices_other_rounded),
      _NavItem('Settings', Icons.settings_outlined),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: widget.navigationShell.currentIndex,
                  onDestinationSelected: _goBranch,
                  labelType: NavigationRailLabelType.all,
                  destinations: destinations
                      .map(
                        (d) => NavigationRailDestination(
                          icon: Icon(d.icon),
                          label: Text(d.label),
                        ),
                      )
                      .toList(growable: false),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: widget.navigationShell),
              ],
            ),
          );
        }

        return Scaffold(
          body: widget.navigationShell,
          bottomNavigationBar: NavigationBar(
            selectedIndex: widget.navigationShell.currentIndex,
            onDestinationSelected: _goBranch,
            destinations: destinations
                .map(
                  (d) =>
                      NavigationDestination(icon: Icon(d.icon), label: d.label),
                )
                .toList(growable: false),
          ),
        );
      },
    );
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

class _NavItem {
  const _NavItem(this.label, this.icon);
  final String label;
  final IconData icon;
}
