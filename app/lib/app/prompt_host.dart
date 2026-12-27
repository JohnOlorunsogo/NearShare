import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../core/ui/app_components.dart';
import '../features/transfer/presentation/incoming_offer_sheet.dart';
import '../features/transfer/presentation/sas_dialog.dart';

/// Shows security codes and incoming offers, one at a time, over any screen.
///
/// Sits above the navigator so prompts still appear while a full-screen route
/// covers the main shell. Closes a prompt if the other device gives up first.
class PromptHost extends ConsumerStatefulWidget {
  const PromptHost({
    required this.navigatorKey,
    required this.onAccepted,
    required this.child,
    super.key,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  /// Called after the user accepts files.
  final VoidCallback onAccepted;
  final Widget child;

  @override
  ConsumerState<PromptHost> createState() => _PromptHostState();
}

class _PromptHostState extends ConsumerState<PromptHost>
    with WidgetsBindingObserver {
  String? _openId;
  String _openPeer = '';
  BuildContext? _openContext;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  @override
  Widget build(BuildContext context) {
    ref.listen(
      engineUiProvider.select((s) => (s.sasQueue, s.offerQueue)),
      (_, _) => _sync(),
    );
    return widget.child;
  }

  void _sync() {
    final state = ref.read(engineUiProvider);
    final open = _openId;
    if (open == null) {
      unawaited(_showNext(state));
      return;
    }
    final stillWaiting =
        state.sasQueue.any((p) => p.sessionId == open) ||
        state.offerQueue.any((o) => o.transferId == open);
    if (!stillWaiting) {
      final promptContext = _openContext;
      _close();
      // A notification button can answer an offer while its sheet is open.
      if (ref.read(engineUiProvider.notifier).wasAnsweredHere(open)) {
        if (state.activeTransfers.containsKey(open)) widget.onAccepted();
        return;
      }
      if (promptContext != null && promptContext.mounted) {
        showNotice(promptContext, '$_openPeer cancelled');
      }
    }
  }

  /// A closing prompt can build again after the next one has opened, and must
  /// not take its place. That one would then stay open once answered.
  void _noteOpen(String id, BuildContext promptContext) {
    if (id != _openId) return;
    if (_openContext == null) {
      // It may have been withdrawn before there was anything to close.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sync();
      });
    }
    _openContext = promptContext;
  }

  /// Removes exactly the prompt's own route, even if something is on top.
  void _close() {
    final promptContext = _openContext;
    _openContext = null;
    if (promptContext == null || !promptContext.mounted) return;
    final route = ModalRoute.of(promptContext);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(promptContext).pop();
    } else {
      Navigator.of(promptContext).removeRoute(route);
    }
  }

  Future<void> _showNext(EngineUiState state) async {
    // Nothing is built in the background, so a prompt opened now could not be
    // closed again if a notification button answers it first.
    if (!SchedulerBinding.instance.framesEnabled) return;
    final navigator = widget.navigatorKey.currentContext;
    if (navigator == null) return;
    final sas = state.pendingSas;
    final offer = state.pendingOffer;
    if (sas != null) {
      _openId = sas.sessionId;
      _openPeer = sas.peerName;
      await _showSas(navigator, sas);
    } else if (offer != null) {
      _openId = offer.transferId;
      _openPeer = offer.peerName;
      await _showOffer(navigator, offer);
    } else {
      return;
    }
    _openId = null;
    _openContext = null;
    if (mounted) _sync();
  }

  Future<void> _showSas(BuildContext context, SasPrompt prompt) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (promptContext) {
        _noteOpen(prompt.sessionId, promptContext);
        return SasVerificationDialog(
          prompt: prompt,
          onDecision: ({required matches, required trust}) {
            _close();
            ref
                .read(engineUiProvider.notifier)
                .confirmSas(prompt.sessionId, matches: matches, trust: trust);
          },
        );
      },
    );
  }

  Future<void> _showOffer(BuildContext context, IncomingOffer offer) {
    return showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      builder: (promptContext) {
        _noteOpen(offer.transferId, promptContext);
        return IncomingOfferSheet(
          offer: offer,
          onRespond: ({required accept}) {
            _close();
            ref
                .read(engineUiProvider.notifier)
                .respondOffer(offer.transferId, accept: accept);
            if (accept) widget.onAccepted();
          },
        );
      },
    );
  }
}
