import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/engine/engine_models.dart';
import '../core/engine/engine_providers.dart';
import '../core/platform/alert_shim.dart';
import '../core/platform/system_shim.dart';
import '../core/ui/app_components.dart';

/// Turns what the engine reports into sounds while the app is on screen and
/// into notifications while it is not.
class AlertHost extends ConsumerStatefulWidget {
  const AlertHost({
    required this.onOpenTransfers,
    required this.child,
    super.key,
  });

  /// Called when the user taps a notification about a transfer.
  final VoidCallback onOpenTransfers;
  final Widget child;

  @override
  ConsumerState<AlertHost> createState() => _AlertHostState();
}

class _AlertHostState extends ConsumerState<AlertHost>
    with WidgetsBindingObserver {
  /// Android drops notification updates that come too quickly.
  static const _progressInterval = Duration(seconds: 1);

  late final AlertShim _alerts = ref.read(alertShimProvider);

  /// Prompts that already made a sound, and those with a notification.
  final _announced = <String>{};
  final _notified = <String>{};
  Timer? _progressTimer;
  bool _transferring = false;
  bool _onScreen = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Ask for permission once the app works, not over a blank screen.
    ref.listenManual(engineBootstrapProvider.select((b) => b.hasValue), (
      _,
      ready,
    ) {
      if (ready) unawaited(_alerts.start(_onAction));
      _syncVisible();
    }, fireImmediately: true);
    ref.listenManual(
      appSettingsProvider.select(
        (s) => (s.value?.stayVisible, s.value?.deviceName),
      ),
      (_, _) => _syncVisible(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progressTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A phone app is "inactive" while the system shows something over it, but
    // a desktop app is whenever another window is in use.
    final onScreen = switch (state) {
      AppLifecycleState.resumed => true,
      AppLifecycleState.inactive => _onScreen,
      _ => false,
    };
    if (onScreen == _onScreen) return;
    _onScreen = onScreen;
    if (onScreen) _syncVisible();
    _syncPrompts(ref.read(engineUiProvider));
  }

  /// Stays visible only while there is an engine for others to find.
  void _syncVisible() {
    final settings = ref.read(appSettingsProvider).value;
    final on =
        settings != null &&
        settings.stayVisible &&
        ref.read(engineBootstrapProvider).hasValue;
    unawaited(_alerts.setStayVisible(on ? settings.deviceName : null));
  }

  bool get _silent => ref.read(appSettingsProvider).value?.sounds == false;

  void _onAction(AlertAction action, String id) {
    if (!mounted) return;
    final engine = ref.read(engineUiProvider.notifier);
    switch (action) {
      case AlertAction.accept:
        unawaited(engine.respondOffer(id, accept: true));
      case AlertAction.decline:
        unawaited(engine.respondOffer(id, accept: false));
      case AlertAction.cancel:
        unawaited(engine.cancelTransfer(id));
      case AlertAction.stopVisible:
        unawaited(ref.read(appSettingsProvider.notifier).setStayVisible(false));
      case AlertAction.open:
        // A waiting prompt is already on top of whatever screen is open.
        final transfers = ref.read(engineUiProvider).activeTransfers;
        if (id.isEmpty || transfers.containsKey(id)) widget.onOpenTransfers();
    }
  }

  void _onState(EngineUiState? before, EngineUiState now) {
    if (before?.offerQueue != now.offerQueue ||
        before?.sasQueue != now.sasQueue) {
      _syncPrompts(now);
    }
    if (before?.activeTransfers == now.activeTransfers) return;
    for (final t in now.activeTransfers.values) {
      final wasRunning =
          before?.activeTransfers[t.transferId]?.isTerminal != true;
      if (t.isTerminal && wasRunning) _announceEnd(t);
    }
    _syncProgress(now);
  }

  /// Keeps one notification per unanswered prompt while the app is not on
  /// screen, and none while it is, since the prompt itself is visible then.
  void _syncPrompts(EngineUiState state) {
    final waiting = {
      for (final p in state.sasQueue)
        p.sessionId: (
          title: 'Check the code with ${p.peerName}',
          body: 'Open Near Share and compare codes to continue.',
          isOffer: false,
        ),
      for (final o in state.offerQueue)
        o.transferId: (
          title: '${o.peerName} wants to send you files',
          body: _describe(o),
          isOffer: true,
        ),
    };
    for (final id in _notified.toList()) {
      if (_onScreen || !waiting.containsKey(id)) {
        _notified.remove(id);
        unawaited(_alerts.dismiss(id));
      }
    }
    for (final MapEntry(key: id, value: prompt) in waiting.entries) {
      final isNew = _announced.add(id);
      if (!_onScreen && _notified.add(id)) {
        unawaited(
          _alerts.show(
            id: id,
            title: prompt.title,
            body: prompt.body,
            sound: AlertSound.incoming,
            silent: _silent || !isNew,
            isOffer: prompt.isOffer,
          ),
        );
      } else if (_onScreen && isNew) {
        _play(AlertSound.incoming);
      }
    }
  }

  static String _describe(IncomingOffer offer) {
    final size = formatBytes(offer.totalBytes);
    return switch (offer.files) {
      [final only] => '${only.name}, $size',
      final files => '${files.length} files, $size',
    };
  }

  void _play(AlertSound sound) {
    if (!_silent) unawaited(_alerts.play(sound));
  }

  void _announceEnd(ActiveTransfer t) {
    // Whoever cancelled it here already knows.
    if (t.status == 'cancelled' &&
        ref.read(engineUiProvider.notifier).wasCancelledHere(t.transferId)) {
      return;
    }
    final done = t.status == 'completed';
    final sound = done ? AlertSound.complete : AlertSound.failed;
    if (_onScreen) {
      _play(sound);
      return;
    }
    final files = switch (t.totalFiles) {
      0 => 'Files',
      1 => '1 file',
      final n => '$n files',
    };
    final error = t.error;
    unawaited(
      _alerts.show(
        id: t.transferId,
        title: switch (t.status) {
          'completed' when t.isSend => 'Sent to ${t.peerName}',
          'completed' => 'Received from ${t.peerName}',
          'rejected' => '${t.peerName} declined',
          'cancelled' => 'Transfer with ${t.peerName} was cancelled',
          _ when t.isSend => "Couldn't send to ${t.peerName}",
          _ => "Couldn't receive from ${t.peerName}",
        },
        body: done && error == null
            ? '$files, ${formatBytes(t.totalBytes)}'
            : (done || t.status == 'failed') && error != null
            ? describeError(error)
            : 'Tap to see the transfer.',
        sound: sound,
        silent: _silent,
      ),
    );
  }

  void _syncProgress(EngineUiState state) {
    if (state.activeTransfers.values.every((t) => t.isTerminal)) {
      _progressTimer?.cancel();
      _progressTimer = null;
      _alerts.hideProgress();
      _setTransferring(false);
    } else if (_progressTimer == null) {
      _setTransferring(true);
      _showProgress(state);
      _progressTimer = Timer.periodic(
        _progressInterval,
        (_) => _showProgress(ref.read(engineUiProvider)),
      );
    }
  }

  void _setTransferring(bool on) {
    if (on == _transferring) return;
    _transferring = on;
    unawaited(ref.read(systemShimProvider).setTransferring(on));
  }

  void _showProgress(EngineUiState state) {
    final running = [
      for (final t in state.activeTransfers.values)
        if (!t.isTerminal) t,
    ];
    if (running.isEmpty) return;
    final only = running.length == 1 ? running.single : null;
    final total = running.fold<int>(0, (n, t) => n + t.totalBytes);
    final done = running.fold<int>(0, (n, t) => n + t.bytesDone);
    final speed = running.fold<int>(0, (n, t) => n + t.speedBps);
    final started = total > 0 && done > 0;
    unawaited(
      _alerts.showProgress(
        title: switch (only) {
          null => '${running.length} transfers',
          ActiveTransfer(isSend: true) => 'Sending to ${only.peerName}',
          _ => 'Receiving from ${only.peerName}',
        },
        body: only?.isSaving == true
            ? 'Saving to your folder'
            : started
            ? '${formatBytes(done)} of ${formatBytes(total)}, '
                  '${formatBytes(speed)}/s'
            : 'Waiting to start',
        percent: started ? (done * 100 ~/ total).clamp(0, 100) : null,
        cancelId: only?.isSaving == true ? null : only?.transferId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(engineUiProvider, _onState);
    return widget.child;
  }
}
