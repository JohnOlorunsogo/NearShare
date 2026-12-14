import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/engine/engine_repository.dart';
import '../../../core/platform/direct_link_shim.dart';
import 'qr_matrix_view.dart';

/// Out-of-band pairing screen supporting QR Code, 6-Digit SPAKE2 PIN, and
/// router-free Direct Link (Android LocalOnlyHotspot / Wi-Fi Direct, Apple AWDL,
/// and manual hotspot fallback).
class PairScreen extends ConsumerStatefulWidget {
  const PairScreen({super.key});

  @override
  ConsumerState<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends ConsumerState<PairScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 3, vsync: this);
  late final EngineRepository _repo;
  late final DirectLinkShim _directLink;
  final _uriController = TextEditingController();
  final _addrController = TextEditingController();
  final _pinController = TextEditingController();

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
    _tabs.dispose();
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
      final hs = outcome.hotspot;
      if (hs != null && _caps.canJoinHotspot) {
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
      if (mounted) {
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pair device'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.qr_code_2_rounded), text: 'QR Code'),
            Tab(icon: Icon(Icons.pin_outlined), text: '6-Digit PIN'),
            Tab(icon: Icon(Icons.wifi_tethering_rounded), text: 'No Router'),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _error = null),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildQrTab(context),
                _buildPinTab(context),
                _buildDirectLinkTab(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQrTab(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  'Show this QR code on your device',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                if (_loadingQr)
                  const SizedBox(
                    height: 220,
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_qrInfo != null) ...[
                  QrMatrixView(
                    size: _qrInfo!.qrSize,
                    modules: _qrInfo!.qrModules,
                  ),
                  const SizedBox(height: 12),
                  if (_qrInfo!.addrs.isNotEmpty)
                    Text(
                      _qrInfo!.addrs.first,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _qrInfo!.uri),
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
                        onPressed: _refreshQr,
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
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pair with another device\'s QR URI',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _uriController,
                  decoration: const InputDecoration(
                    labelText: 'nearshare://pair?v=1&d=...',
                    hintText: 'Paste pairing URI',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _pairing ? null : _pairFromUri,
                  child: const Text('Pair from QR URI'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPinTab(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Share a 6-digit PIN (SPAKE2)',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Single-use PIN with a 3-attempt lockout. Enter the PIN and '
                  'address below on the other device.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                if (_pinInfo != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Text(
                          _pinInfo!.pin,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: 4,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                        if (_pinInfo!.addrs.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            _pinInfo!.addrs.first,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.tonal(
                  onPressed: _togglePinSession,
                  child: Text(
                    _pinInfo == null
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
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Enter a peer\'s 6-digit PIN',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _addrController,
                  decoration: const InputDecoration(
                    labelText: 'Peer address (IP:Port)',
                    hintText: '192.168.1.42:52188',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '6-digit PIN',
                    hintText: '849 201',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _pairing ? null : _pairWithPin,
                  child: const Text('Pair with PIN'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDirectLinkTab(BuildContext context) {
    final theme = Theme.of(context);
    final session = _hostSession;
    final qr = _hostQr;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_caps.supportsAwdl) ...[
          Card(
            child: ListTile(
              leading: Icon(
                Icons.wifi_tethering_rounded,
                color: theme.colorScheme.primary,
              ),
              title: const Text(
                'Apple peer-to-peer Wi-Fi (AWDL) active',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Nearby iPhones, iPads, and Macs discover each other directly '
                'with Wi-Fi and Bluetooth enabled — no router needed.',
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_caps.canHostHotspot || _caps.canHostWifiDirect) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Host a router-free direct link',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Start an ephemeral local hotspot (works with iOS, Android, '
                    'macOS, Windows, and Linux) or an Android Wi-Fi Direct group.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (session == null)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (_caps.canHostHotspot)
                          FilledButton.icon(
                            onPressed: _startingHost
                                ? null
                                : () => _startDirectHost(wifiDirect: false),
                            icon: const Icon(Icons.wifi_tethering_rounded),
                            label: const Text('Start Local Hotspot'),
                          ),
                        if (_caps.canHostWifiDirect)
                          FilledButton.tonalIcon(
                            onPressed: _startingHost
                                ? null
                                : () => _startDirectHost(wifiDirect: true),
                            icon: const Icon(Icons.devices_rounded),
                            label: const Text('Start Wi-Fi Direct'),
                          ),
                      ],
                    )
                  else if (qr != null) ...[
                    Center(
                      child: QrMatrixView(
                        size: _showWifiQr && qr.wifiQrSize != null
                            ? qr.wifiQrSize!
                            : qr.qrSize,
                        modules: _showWifiQr && qr.wifiQrModules != null
                            ? qr.wifiQrModules!
                            : qr.qrModules,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'SSID: ${session.ssid}\nPassword: ${session.psk}\n'
                      'Gateway: ${session.gateway}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        if (qr.wifiQrModules != null)
                          OutlinedButton(
                            onPressed: () =>
                                setState(() => _showWifiQr = !_showWifiQr),
                            child: Text(
                              _showWifiQr
                                  ? 'Show Near Share QR'
                                  : 'Show Wi-Fi Join QR',
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: qr.uri),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Hotspot pairing URI copied'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('Copy URI'),
                        ),
                        FilledButton.tonal(
                          onPressed: _stopDirectHost,
                          child: const Text('Stop Hotspot'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Universal fallback (any OS)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'When no Wi-Fi router is available between incompatible OSes '
                  '(for example iPhone ↔ Windows), enable Personal Hotspot on '
                  'one device and connect the other to it. No mobile data is '
                  'used for local transfers.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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
