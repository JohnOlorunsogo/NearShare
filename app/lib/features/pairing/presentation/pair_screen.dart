import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/engine/engine_repository.dart';
import '../../../core/platform/direct_link_shim.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';
import 'qr_matrix_view.dart';

enum _PairMode { qr, pin, direct }

/// Enterprise "Connection Studio" for out-of-band QR Passes, 6-keycap SPAKE2
/// PIN ceremonies, and router-free Direct Mesh links.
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
            maxWidth: 680,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding.left,
                    8,
                    padding.right,
                    10,
                  ),
                  child: SlidingSegmentedControl<_PairMode>(
                    selected: _mode,
                    onChanged: (next) => setState(() => _mode = next),
                    segments: const [
                      SlidingSegment<_PairMode>(
                        value: _PairMode.qr,
                        label: 'QR Code',
                        icon: AppIcons.qrCode,
                      ),
                      SlidingSegment<_PairMode>(
                        value: _PairMode.pin,
                        label: '6-Digit PIN',
                        icon: AppIcons.pinKey,
                      ),
                      SlidingSegment<_PairMode>(
                        value: _PairMode.direct,
                        label: 'No Router',
                        icon: AppIcons.directWifi,
                      ),
                    ],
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

class _InlineErrorCard extends StatelessWidget {
  const _InlineErrorCard({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return PrismCard(
      backgroundColor: prism.signalDangerSoft,
      borderColor: prism.signalDanger.withValues(alpha: 0.4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(AppIcons.error, color: prism.signalDanger, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: prism.inkPrimary, fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: onDismiss,
            child: Text('Dismiss', style: TextStyle(color: prism.signalDanger)),
          ),
        ],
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
    final prism = context.prism;
    final info = qrInfo;

    return ListView(
      padding: padding,
      children: [
        PrismCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const BrandLogoMark(size: 28),
                  const SizedBox(width: 8),
                  Text(
                    'SIGNED PAIRING PASS',
                    style: AppTypography.overline(prism.inkMuted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Scan to pair & pin Ed25519 identity',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: prism.inkPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              if (loadingQr)
                const SizedBox(
                  height: 232,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (info != null) ...[
                QrMatrixView(size: info.qrSize, modules: info.qrModules),
                if (info.addrs.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: prism.surface2,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: prism.borderSubtle),
                    ),
                    child: Text(
                      info.addrs.first,
                      style: AppTypography.mono(
                        color: prism.inkSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: info.uri));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Pairing URI copied')),
                          );
                        }
                      },
                      icon: const Icon(AppIcons.copy, size: 16),
                      label: const Text('Copy URI'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onRefresh,
                      icon: const Icon(AppIcons.refresh, size: 16),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        PrismCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader(title: 'Redeem peer URI'),
              TextField(
                controller: uriController,
                style: AppTypography.mono(color: prism.inkPrimary),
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
    final prism = context.prism;
    final activePin = pinInfo;
    final duration = AppMotion.duration(context, AppMotion.medium);

    return ListView(
      padding: padding,
      children: [
        PrismCard(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PrismLottie(
                    assetPath: AppAssets.animShieldLock,
                    width: 46,
                    height: 46,
                    trigger: activePin?.pin ?? 'idle',
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'SPAKE2 KEY EXCHANGE',
                          style: AppTypography.overline(prism.inkMuted),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Share a one-time 6-digit PIN',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: prism.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Zero-knowledge PAKE handshake with a 3-attempt brute-force '
                'lockout. Enter this PIN and address on the remote peer.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: prism.inkSecondary,
                  height: 1.45,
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
                            horizontal: 14,
                          ),
                          decoration: BoxDecoration(
                            color: prism.surface2,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: prism.borderStrong),
                          ),
                          child: Column(
                            children: [
                              CryptoDigitKeycaps(
                                code: activePin.pin,
                                semanticPrefix: 'One-time PIN',
                              ),
                              if (activePin.addrs.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  activePin.addrs.first,
                                  style: AppTypography.mono(
                                    color: prism.inkSecondary,
                                    fontSize: 12,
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
        const SizedBox(height: 16),
        PrismCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader(title: 'Connect to remote PIN'),
              TextField(
                controller: addrController,
                style: AppTypography.mono(color: prism.inkPrimary),
                decoration: const InputDecoration(
                  labelText: 'Peer address (IP:Port)',
                  hintText: '192.168.1.42:52188',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pinController,
                keyboardType: TextInputType.number,
                style: AppTypography.mono(
                  color: prism.inkPrimary,
                  letterSpacing: 2.0,
                ),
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
    final prism = context.prism;
    final activeSession = session;
    final activeQr = qr;

    return ListView(
      padding: padding,
      children: [
        _MeshTopologyHeader(active: activeSession != null || caps.supportsAwdl),
        const SizedBox(height: 14),
        if (caps.supportsAwdl) ...[
          PrismCard(
            child: Row(
              children: [
                const DuotoneSvgBadge(assetPath: AppAssets.badgeMesh, size: 42),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Apple peer-to-peer Wi-Fi (AWDL) active',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: prism.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Nearby Macs, iPhones, and iPads bridge directly with '
                        'Wi-Fi and Bluetooth enabled — no router required.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: prism.inkSecondary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (caps.canHostHotspot || caps.canHostWifiDirect) ...[
          PrismCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Host a router-free direct link',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: prism.inkPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Broadcast an ephemeral local Wi-Fi link so any nearby '
                  'device can pair and transfer at full radio throughput.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: prism.inkSecondary,
                    height: 1.45,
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
                          icon: const Icon(AppIcons.directWifi, size: 17),
                          label: const Text('Start Local Hotspot'),
                        ),
                      if (caps.canHostWifiDirect)
                        FilledButton.tonalIcon(
                          onPressed: startingHost
                              ? null
                              : () => onStartHost(wifiDirect: true),
                          icon: const Icon(AppIcons.networkNode, size: 17),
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
          const SizedBox(height: 14),
        ],
        PrismCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(AppIcons.tip, color: prism.brand, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Personal Hotspot works across every OS',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: prism.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Bridging iPhone to Windows or Linux off-grid? Enable '
                      'Personal Hotspot on one device and connect the other. '
                      'QUIC traffic stays strictly on the local link with '
                      'zero mobile data usage.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: prism.inkSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MeshTopologyHeader extends StatelessWidget {
  const _MeshTopologyHeader({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return PrismCard(
      backgroundColor: prism.surface2,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          const BrandLogoMark(size: 32),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Container(
                height: 2,
                decoration: BoxDecoration(gradient: prism.prismGradient),
              ),
            ),
          ),
          PrismLottie(
            assetPath: AppAssets.animHotspotBeacon,
            width: 38,
            height: 38,
            trigger: active,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Container(
                height: 2,
                decoration: BoxDecoration(gradient: prism.prismGradient),
              ),
            ),
          ),
          const DuotoneSvgBadge(assetPath: AppAssets.badgeMesh, size: 32),
        ],
      ),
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
    final prism = context.prism;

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
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: prism.surface2,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: prism.borderSubtle),
          ),
          child: Text(
            'SSID: ${session.ssid}\n'
            'Password: ${session.psk}\n'
            'Gateway: ${session.gateway}',
            textAlign: TextAlign.center,
            style: AppTypography.mono(color: prism.inkPrimary, fontSize: 12),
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
              icon: const Icon(AppIcons.copy, size: 16),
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
