import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/engine/engine_repository.dart';
import 'qr_matrix_view.dart';

/// Out-of-band pairing screen supporting QR Code and 6-Digit SPAKE2 PIN pairing
/// when mDNS discovery is blocked or unavailable.
class PairScreen extends ConsumerStatefulWidget {
  const PairScreen({super.key});

  @override
  ConsumerState<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends ConsumerState<PairScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  late final EngineRepository _repo;
  final _uriController = TextEditingController();
  final _addrController = TextEditingController();
  final _pinController = TextEditingController();

  PairingQrInfo? _qrInfo;
  PinPairingInfo? _pinInfo;
  bool _loadingQr = false;
  bool _pairing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(engineRepositoryProvider);
    _refreshQr();
  }

  @override
  void dispose() {
    if (_pinInfo != null) {
      _repo.stopPinPairing();
    }
    _tabs.dispose();
    _uriController.dispose();
    _addrController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _refreshQr() async {
    setState(() {
      _loadingQr = true;
      _error = null;
    });
    try {
      final info = await ref.read(engineRepositoryProvider).createPairingQr();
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
      final peer = await ref
          .read(engineRepositoryProvider)
          .pairFromQr(uri: uri, trust: true);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Paired with ${peer.name}')));
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _togglePinSession() async {
    final repo = ref.read(engineRepositoryProvider);
    if (_pinInfo != null) {
      await repo.stopPinPairing();
      if (mounted) setState(() => _pinInfo = null);
      return;
    }
    setState(() => _error = null);
    try {
      final info = await repo.startPinPairing();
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
      final peer = await ref
          .read(engineRepositoryProvider)
          .pairWithPin(addr: addr, pin: pin, trust: true);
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
              children: [_buildQrTab(context), _buildPinTab(context)],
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
}
