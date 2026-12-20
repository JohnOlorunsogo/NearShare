import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/engine/engine_repository.dart';
import '../../../core/platform/direct_link_shim.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import 'qr_matrix_view.dart';

enum _PairMode { qr, pin, direct }

/// Out-of-band pairing flow with a simple animated mode selector for QR Code,
/// 6-Digit PIN (SPAKE2), and router-free Direct Link.
class PairScreen extends ConsumerStatefulWidget {
  /// Creates a [PairScreen].
  const PairScreen({super.key});

  @override
  ConsumerState<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends ConsumerState<PairScreen> {
  late final EngineRepository _repo;
  late final DirectLinkShim _directLink;
  final _uriController = TextEditingController();
  final _addrController = TextEditingController();
  final _pinController = TextEditingController();

  _PairMode _mode = _PairMode.qr;
  PairingQrInfo? _qrInfo;
  PinPairingInfo? _pinInfo;
  DirectLinkCapabilities _caps = const DirectLinkCapabilities.none();
  DirectLinkHostSession? _hostSession;
  PairingQrInfo? _hostQr;
  bool _showWifiQr = false;
  bool _loadingQr = false;
  bool _startingHost = false;
  bool _pairing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(engineRepositoryProvider);
    _directLink = ref.read(directLinkShimProvider);
    _refreshQr();
    _loadCapabilities();
  }

  @override
  void dispose() {
    if (_pinInfo != null) {
      _repo.stopPinPairing();
    }
    if (_hostSession?.mode == 'hotspot') {
      _directLink.stopLocalHotspot();
    } else if (_hostSession?.mode == 'wifi_direct') {
      _directLink.stopWifiDirectGroup();
    }
    _uriController.dispose();
    _addrController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _loadCapabilities() async {
    final caps = await _directLink.capabilities();
    if (mounted) setState(() => _caps = caps);
  }

  Future<void> _refreshQr() async {
    setState(() {
      _loadingQr = true;
      _error = null;
    });
    try {
      final info = await _repo.createPairingQr();
      if (mounted) setState(() => _qrInfo = info);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingQr = false);
    }
  }

  Future<void> _pairFromUri() async {
    final uri = _uriController.text.trim();
    if (uri.isEmpty) return;
    setState(() {
      _pairing = true;
      _error = null;
    });
    try {
      final outcome = await _repo.pairFromQrDetailed(uri: uri, trust: true);
      await _tryJoinOutcomeHotspot(outcome);
      if (mounted) {
        final hs = outcome.hotspot;
        final note = hs != null && !_caps.canJoinHotspot
            ? 'Paired with ${outcome.peer.name}. Join Wi-Fi "${hs.ssid}" '
                  '(password: ${hs.psk}) to send files.'
            : 'Paired with ${outcome.peer.name}';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(note)));
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _tryJoinOutcomeHotspot(QrPairOutcome outcome) async {
    final hs = outcome.hotspot;
    if (hs == null || !_caps.canJoinHotspot) return;
    try {
      await _directLink.joinHotspot(ssid: hs.ssid, psk: hs.psk);
    } catch (joinErr) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Paired with ${outcome.peer.name}, but Wi-Fi join failed: '
              '$joinErr (connect to ${hs.ssid} manually)',
            ),
          ),
        );
      }
    }
  }

  Future<void> _togglePinSession() async {
    if (_pinInfo != null) {
      await _repo.stopPinPairing();
      if (mounted) setState(() => _pinInfo = null);
      return;
    }
    setState(() => _error = null);
    try {
      final info = await _repo.startPinPairing();
      if (mounted) setState(() => _pinInfo = info);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _pairWithPin() async {
    final addr = _addrController.text.trim();
    final pin = _pinController.text.trim();
    if (addr.isEmpty || pin.isEmpty) return;
    setState(() {
      _pairing = true;
      _error = null;
    });
    try {
      final peer = await _repo.pairWithPin(addr: addr, pin: pin, trust: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paired with ${peer.name} via PIN')),
        );
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _startDirectHost({required bool wifiDirect}) async {
    setState(() {
      _startingHost = true;
      _error = null;
    });
    try {
      final session = wifiDirect
          ? await _directLink.startWifiDirectGroup()
          : await _directLink.startLocalHotspot();
      final qr = await _repo.createHotspotPairingQr(
        ssid: session.ssid,
        psk: session.psk,
        gateway: session.gateway,
      );
      if (mounted) {
        setState(() {
          _hostSession = session;
          _hostQr = qr;
          _showWifiQr = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _startingHost = false);
    }
  }

  Future<void> _stopDirectHost() async {
    final session = _hostSession;
    if (session == null) return;
    if (session.mode == 'hotspot') {
      await _directLink.stopLocalHotspot();
    } else {
      await _directLink.stopWifiDirectGroup();
    }
    if (mounted) {
      setState(() {
        _hostSession = null;
        _hostQr = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Scaffold(
      appBar: AppBar(title: const Text('Pair device')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = AppSpacing.pagePaddingForWidth(constraints.maxWidth);
          return ResponsivePageBody(
            maxWidth: 640,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding.left,
                    8,
                    padding.right,
                    8,
                  ),
                  child: _PairModeSelector(
                    selected: _mode,
                    onChanged: (next) => setState(() => _mode = next),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: padding.left,
                      vertical: 4,
                    ),
                    child: _InlineErrorCard(
                      message: _error!,
                      onDismiss: () => setState(() => _error = null),
                    ),
                  ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: AppMotion.enterCurve,
                    switchOutCurve: AppMotion.exitCurve,
                    child: switch (_mode) {
                      _PairMode.qr => _QrPairSection(
                        key: const ValueKey<_PairMode>(_PairMode.qr),
                        padding: padding,
                        loadingQr: _loadingQr,
                        pairing: _pairing,
                        qrInfo: _qrInfo,
                        uriController: _uriController,
                        onRefresh: _refreshQr,
                        onPairFromUri: _pairFromUri,
                      ),
                      _PairMode.pin => _PinPairSection(
                        key: const ValueKey<_PairMode>(_PairMode.pin),
                        padding: padding,
                        pairing: _pairing,
                        pinInfo: _pinInfo,
                        addrController: _addrController,
                        pinController: _pinController,
                        onTogglePin: _togglePinSession,
                        onPairWithPin: _pairWithPin,
                      ),
                      _PairMode.direct => _DirectLinkSection(
                        key: const ValueKey<_PairMode>(_PairMode.direct),
                        padding: padding,
                        caps: _caps,
                        startingHost: _startingHost,
                        session: _hostSession,
                        qr: _hostQr,
                        showWifiQr: _showWifiQr,
                        onToggleQrKind: () =>
                            setState(() => _showWifiQr = !_showWifiQr),
                        onStartHost: _startDirectHost,
                        onStopHost: _stopDirectHost,
                      ),
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PairModeSelector extends StatelessWidget {
  const _PairModeSelector({required this.selected, required this.onChanged});

  final _PairMode selected;
  final ValueChanged<_PairMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<_PairMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment<_PairMode>(
            value: _PairMode.qr,
            icon: Icon(Icons.qr_code_2_rounded, size: 18),
            label: Text('QR Code'),
          ),
          ButtonSegment<_PairMode>(
            value: _PairMode.pin,
            icon: Icon(Icons.pin_outlined, size: 18),
            label: Text('6-Digit PIN'),
          ),
          ButtonSegment<_PairMode>(
            value: _PairMode.direct,
            icon: Icon(Icons.wifi_tethering_rounded, size: 18),
            label: Text('No Router'),
          ),
        ],
        selected: <_PairMode>{selected},
        onSelectionChanged: (set) => onChanged(set.first),
      ),
    );
  }
}

class _InlineErrorCard extends StatelessWidget {
  const _InlineErrorCard({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.error_outline_rounded,
                color: scheme.onErrorContainer,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: onDismiss,
              child: Text(
                'Dismiss',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrPairSection extends StatelessWidget {
  const _QrPairSection({
    required this.padding,
    required this.loadingQr,
    required this.pairing,
    required this.qrInfo,
    required this.uriController,
    required this.onRefresh,
    required this.onPairFromUri,
    super.key,
  });

  final EdgeInsets padding;
  final bool loadingQr;
  final bool pairing;
  final PairingQrInfo? qrInfo;
  final TextEditingController uriController;
  final VoidCallback onRefresh;
  final VoidCallback onPairFromUri;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = qrInfo;

    return ListView(
      padding: padding,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Text(
                  'Scan to pair instantly',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Point the other device at this code or share the link.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (loadingQr)
                  const SizedBox(
                    height: 224,
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (info != null) ...[
                  QrMatrixView(size: info.qrSize, modules: info.qrModules),
                  if (info.addrs.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      info.addrs.first,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: info.uri),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Pairing URI copied'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy URI'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Have a pairing link?',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: uriController,
                  decoration: const InputDecoration(
                    labelText: 'Pairing URI',
                    hintText: 'nearshare://pair?v=1&d=...',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: pairing ? null : onPairFromUri,
                  child: const Text('Pair from QR URI'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PinPairSection extends StatelessWidget {
  const _PinPairSection({
    required this.padding,
    required this.pairing,
    required this.pinInfo,
    required this.addrController,
    required this.pinController,
    required this.onTogglePin,
    required this.onPairWithPin,
    super.key,
  });

  final EdgeInsets padding;
  final bool pairing;
  final PinPairingInfo? pinInfo;
  final TextEditingController addrController;
  final TextEditingController pinController;
  final VoidCallback onTogglePin;
  final VoidCallback onPairWithPin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activePin = pinInfo;
    final duration = AppMotion.duration(context, AppMotion.medium);

    return ListView(
      padding: padding,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Share a one-time 6-digit PIN',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Enter this PIN and address on the other device. '
                  'Protected by SPAKE2 with a 3-attempt limit.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: AppMotion.enterCurve,
                  switchOutCurve: AppMotion.exitCurve,
                  child: activePin == null
                      ? const SizedBox.shrink()
                      : Padding(
                          key: ValueKey<String>(activePin.pin),
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 18,
                              horizontal: 16,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  activePin.pin,
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 4,
                                        color: scheme.onPrimaryContainer,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                                if (activePin.addrs.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    activePin.addrs.first,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onPrimaryContainer,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                ),
                FilledButton.tonal(
                  onPressed: onTogglePin,
                  child: Text(
                    activePin == null
                        ? 'Generate 6-digit PIN'
                        : 'Stop PIN window',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Connect to a peer PIN',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: addrController,
                  decoration: const InputDecoration(
                    labelText: 'Peer address (IP:Port)',
                    hintText: '192.168.1.42:52188',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '6-digit PIN',
                    hintText: '849 201',
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: pairing ? null : onPairWithPin,
                  child: const Text('Pair with PIN'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DirectLinkSection extends StatelessWidget {
  const _DirectLinkSection({
    required this.padding,
    required this.caps,
    required this.startingHost,
    required this.session,
    required this.qr,
    required this.showWifiQr,
    required this.onToggleQrKind,
    required this.onStartHost,
    required this.onStopHost,
    super.key,
  });

  final EdgeInsets padding;
  final DirectLinkCapabilities caps;
  final bool startingHost;
  final DirectLinkHostSession? session;
  final PairingQrInfo? qr;
  final bool showWifiQr;
  final VoidCallback onToggleQrKind;
  final void Function({required bool wifiDirect}) onStartHost;
  final VoidCallback onStopHost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activeSession = session;
    final activeQr = qr;

    return ListView(
      padding: padding,
      children: [
        if (caps.supportsAwdl) ...[
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(16),
              leading: ExcludeSemantics(
                child: Icon(
                  Icons.wifi_tethering_rounded,
                  color: scheme.primary,
                ),
              ),
              title: const Text(
                'Apple peer-to-peer Wi-Fi (AWDL) active',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Nearby Apple devices discover each other directly with '
                'Wi-Fi and Bluetooth on — no router required.',
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (caps.canHostHotspot || caps.canHostWifiDirect) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Host a direct Wi-Fi link',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Create a temporary local hotspot so another device can '
                    'connect and share offline without a router.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (activeSession == null)
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (caps.canHostHotspot)
                          FilledButton.icon(
                            onPressed: startingHost
                                ? null
                                : () => onStartHost(wifiDirect: false),
                            icon: const Icon(Icons.wifi_tethering_rounded),
                            label: const Text('Start Local Hotspot'),
                          ),
                        if (caps.canHostWifiDirect)
                          FilledButton.tonalIcon(
                            onPressed: startingHost
                                ? null
                                : () => onStartHost(wifiDirect: true),
                            icon: const Icon(Icons.devices_rounded),
                            label: const Text('Start Wi-Fi Direct'),
                          ),
                      ],
                    )
                  else if (activeQr != null)
                    _ActiveHotspotView(
                      session: activeSession,
                      qr: activeQr,
                      showWifiQr: showWifiQr,
                      onToggleQrKind: onToggleQrKind,
                      onStopHost: onStopHost,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.lightbulb_outline_rounded,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Personal Hotspot works everywhere',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'No Wi-Fi router nearby? Turn on Personal Hotspot on '
                        'one device and join it from the other. Transfers stay '
                        '100% local and use zero mobile data.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ],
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

class _ActiveHotspotView extends StatelessWidget {
  const _ActiveHotspotView({
    required this.session,
    required this.qr,
    required this.showWifiQr,
    required this.onToggleQrKind,
    required this.onStopHost,
  });

  final DirectLinkHostSession session;
  final PairingQrInfo qr;
  final bool showWifiQr;
  final VoidCallback onToggleQrKind;
  final VoidCallback onStopHost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      children: [
        Center(
          child: QrMatrixView(
            size: showWifiQr && qr.wifiQrSize != null
                ? qr.wifiQrSize!
                : qr.qrSize,
            modules: showWifiQr && qr.wifiQrModules != null
                ? qr.wifiQrModules!
                : qr.qrModules,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'SSID: ${session.ssid}\n'
            'Password: ${session.psk}\n'
            'Gateway: ${session.gateway}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.45,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (qr.wifiQrModules != null)
              OutlinedButton(
                onPressed: onToggleQrKind,
                child: Text(
                  showWifiQr ? 'Show Near Share QR' : 'Show Wi-Fi Join QR',
                ),
              ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: qr.uri));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Hotspot pairing URI copied')),
                  );
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy URI'),
            ),
            FilledButton.tonal(
              onPressed: onStopHost,
              child: const Text('Stop Hotspot'),
            ),
          ],
        ),
      ],
    );
  }
}
