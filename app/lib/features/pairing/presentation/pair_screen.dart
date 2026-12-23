import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/engine/engine_repository.dart';
import '../../../core/platform/direct_link_shim.dart';
import '../../../core/platform/system_shim.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import 'pair_link_dialog.dart';
import 'qr_matrix_view.dart';
import 'scan_screen.dart';

enum _PairMode { qr, pin, direct }

/// Connects two devices that cannot find each other: by code, by PIN, or over
/// a direct Wi-Fi link when there is no router.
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
  Timer? _qrExpiry;
  Timer? _pinExpiry;
  bool _qrExpired = false;
  bool _askingAboutLink = false;
  Route<String>? _scanRoute;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(engineRepositoryProvider);
    _directLink = ref.read(directLinkShimProvider);
    _refreshQr();
    _loadCapabilities();
    // The link that opened this screen, if that is how we got here.
    WidgetsBinding.instance.addPostFrameCallback((_) => _askAboutLink());
  }

  @override
  void dispose() {
    _qrExpiry?.cancel();
    _pinExpiry?.cancel();
    if (_pinInfo != null) {
      _repo.stopPinPairing();
    }
    final session = _hostSession;
    if (session != null) unawaited(_stopHosting(session));
    _uriController.dispose();
    _addrController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _loadCapabilities() async {
    final caps = await _directLink.capabilities();
    if (mounted) setState(() => _caps = caps);
  }

  /// Runs [onExpire] when a code with this expiry time stops working.
  Timer _expireAt(int epochSec, VoidCallback onExpire) {
    final left = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000)
        .difference(DateTime.now());
    return Timer(left.isNegative ? Duration.zero : left, () {
      if (mounted) setState(onExpire);
    });
  }

  Future<void> _refreshQr() async {
    setState(() {
      _loadingQr = true;
      _error = null;
    });
    try {
      // A link can open this screen before the engine is running.
      await ref.read(engineBootstrapProvider.future);
      final info = await _repo.createPairingQr();
      if (!mounted) return;
      setState(() {
        _qrInfo = info;
        _qrExpired = false;
      });
      _qrExpiry?.cancel();
      _qrExpiry = _expireAt(info.expiresAtEpochSec, () => _qrExpired = true);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _loadingQr = false);
    }
  }

  Future<void> _pairFromField() async {
    final link = _uriController.text.trim();
    if (link.isNotEmpty) await _pairFromLink(link);
  }

  Future<void> _scan() async {
    final route = MaterialPageRoute<String>(builder: (_) => const ScanScreen());
    _scanRoute = route;
    final link = await Navigator.of(context).push(route);
    if (_scanRoute == route) _scanRoute = null;
    if (link != null && mounted) await _pairFromLink(link);
  }

  /// Asks about a link opened from outside the app, then pairs if the user
  /// agrees. A newer link that arrives meanwhile is asked about afterwards.
  Future<void> _askAboutLink() async {
    if (!mounted || _askingAboutLink || _pairing) return;
    if (ref.read(pendingPairLinkProvider) == null) return;
    final link = ref.read(pendingPairLinkProvider.notifier).take()!;
    final scanRoute = _scanRoute;
    if (scanRoute != null && scanRoute.isActive) {
      _scanRoute = null;
      Navigator.of(context).removeRoute(scanRoute);
    }
    setState(() {
      _askingAboutLink = true;
      _mode = _PairMode.qr;
      _error = null;
    });
    var agreed = false;
    try {
      final caps = await _directLink.capabilities();
      final preview = await _repo.previewPairingLink(link);
      if (!mounted) return;
      agreed =
          await showDialog<bool>(
            context: context,
            builder: (_) => PairLinkDialog(
              preview: preview,
              joinsWifi: caps.canJoinHotspot,
            ),
          ) ??
          false;
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      _askingAboutLink = false;
    }
    if (!mounted) return;
    if (agreed) {
      await _pairFromLink(link);
    } else {
      await _askAboutLink();
    }
  }

  /// Pairs with and trusts the device behind [link].
  Future<void> _pairFromLink(String link) async {
    setState(() {
      _pairing = true;
      _error = null;
    });
    try {
      await ref.read(engineBootstrapProvider.future);
      final outcome = await _repo.pairFromQrDetailed(uri: link, trust: true);
      final joined = await _joinHotspot(outcome.hotspot);
      if (mounted) {
        final hs = outcome.hotspot;
        _finish(
          hs != null && !joined
              ? 'Paired with ${outcome.peer.name}. Join the Wi-Fi network '
                    '"${hs.ssid}" with password ${hs.psk} to send files.'
              : 'Paired with ${outcome.peer.name}',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
    await _askAboutLink();
  }

  /// Reports success and closes, unless another link is waiting for an answer.
  void _finish(String message) {
    showNotice(context, message);
    if (ref.read(pendingPairLinkProvider) == null) context.pop();
  }

  /// Joins the other device's Wi-Fi. Returns whether that worked.
  Future<bool> _joinHotspot(HotspotCredentials? hotspot) async {
    if (hotspot == null || !_caps.canJoinHotspot) return false;
    try {
      return await _directLink.joinHotspot(
        ssid: hotspot.ssid,
        psk: hotspot.psk,
      );
    } catch (_) {
      // The caller shows the network details so it can be joined by hand.
      return false;
    }
  }

  Future<void> _togglePinSession() async {
    if (_pinInfo != null) {
      _pinExpiry?.cancel();
      await _repo.stopPinPairing();
      if (mounted) setState(() => _pinInfo = null);
      return;
    }
    setState(() => _error = null);
    try {
      final info = await _repo.startPinPairing();
      if (!mounted) {
        // The screen closed while the PIN was being made; don't leave it open.
        await _repo.stopPinPairing();
        return;
      }
      setState(() => _pinInfo = info);
      _pinExpiry?.cancel();
      _pinExpiry = _expireAt(info.expiresAtEpochSec, () => _pinInfo = null);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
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
      if (mounted) _finish('Paired with ${peer.name}');
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
    await _askAboutLink();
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
      final PairingQrInfo qr;
      try {
        qr = await _repo.createHotspotPairingQr(
          ssid: session.ssid,
          psk: session.psk,
          gateway: session.gateway,
        );
      } catch (_) {
        await _stopHosting(session);
        rethrow;
      }
      if (!mounted) {
        // The screen closed while the link was starting; don't leave it on.
        await _stopHosting(session);
        return;
      }
      setState(() {
        _hostSession = session;
        _hostQr = qr;
        _showWifiQr = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _startingHost = false);
    }
  }

  Future<void> _stopHosting(DirectLinkHostSession session) =>
      session.mode == 'hotspot'
      ? _directLink.stopLocalHotspot()
      : _directLink.stopWifiDirectGroup();

  Future<void> _stopDirectHost() async {
    final session = _hostSession;
    if (session == null) return;
    await _stopHosting(session);
    if (mounted) {
      setState(() {
        _hostSession = null;
        _hostQr = null;
      });
    }
  }

  /// Someone entered the PIN shown here, which also uses it up.
  void _onPaired(PeerPairedEvent event) {
    if (_pinInfo == null || _pairing) return;
    _pinExpiry?.cancel();
    setState(() => _pinInfo = null);
    showNotice(context, 'Paired with ${event.peerName}');
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(engineUiProvider.select((s) => s.lastPaired), (_, event) {
      if (event != null) _onPaired(event);
    });
    ref.listen(pendingPairLinkProvider, (_, link) {
      if (link != null) unawaited(_askAboutLink());
    });
    final error = _error;

    return AppPage(
      title: 'Pair a device',
      leading: IconButton(
        tooltip: 'Back',
        onPressed: () => context.pop(),
        icon: const Icon(AppIcons.back),
      ),
      children: [
        SlidingTabs<_PairMode>(
          selected: _mode,
          onChanged: (next) => setState(() {
            _mode = next;
            _error = null;
          }),
          options: const [
            TabOption(
              value: _PairMode.qr,
              label: 'QR code',
              icon: AppIcons.qrCode,
            ),
            TabOption(
              value: _PairMode.pin,
              label: 'PIN',
              icon: AppIcons.pinKey,
            ),
            TabOption(
              value: _PairMode.direct,
              label: 'No Wi-Fi',
              icon: AppIcons.directWifi,
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (error != null) ...[
          ErrorNotice(
            message: error,
            onAction: () => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
        ],
        switch (_mode) {
          _PairMode.qr => _QrTab(
            loading: _loadingQr,
            expired: _qrExpired,
            pairing: _pairing,
            info: _qrInfo,
            controller: _uriController,
            onScan: ref.watch(canScanProvider) ? _scan : null,
            onRefresh: _refreshQr,
            onPair: _pairFromField,
          ),
          _PairMode.pin => _PinTab(
            pairing: _pairing,
            info: _pinInfo,
            addrController: _addrController,
            pinController: _pinController,
            onToggle: _togglePinSession,
            onPair: _pairWithPin,
          ),
          _PairMode.direct => _DirectTab(
            caps: _caps,
            starting: _startingHost,
            session: _hostSession,
            qr: _hostQr,
            showWifiQr: _showWifiQr,
            onToggleQr: () => setState(() => _showWifiQr = !_showWifiQr),
            onStart: _startDirectHost,
            onStop: _stopDirectHost,
          ),
        },
      ],
    );
  }
}

/// "Show" and "enter" halves of a pairing method: side by side when there is
/// room, stacked otherwise.
class _TwoPanels extends StatelessWidget {
  const _TwoPanels({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Panel(child: first)),
                const SizedBox(width: 14),
                Expanded(child: Panel(child: second)),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Panel(child: first),
                const SizedBox(height: 14),
                Panel(child: second),
              ],
            ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleMedium),
          const SizedBox(height: 4),
          Text(body, style: text.bodyMedium),
        ],
      ),
    );
  }
}

Future<void> _copyLink(BuildContext context, String uri) async {
  await Clipboard.setData(ClipboardData(text: uri));
  if (context.mounted) showNotice(context, 'Link copied');
}

String _validUntil(BuildContext context, int epochSec) =>
    'Works until ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(epochSec * 1000)), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';

class _QrTab extends StatelessWidget {
  const _QrTab({
    required this.loading,
    required this.expired,
    required this.pairing,
    required this.info,
    required this.controller,
    required this.onScan,
    required this.onRefresh,
    required this.onPair,
  });

  final bool loading;
  final bool expired;
  final bool pairing;
  final PairingQrInfo? info;
  final TextEditingController controller;

  /// Opens the camera, or null on devices that cannot scan.
  final VoidCallback? onScan;
  final VoidCallback onRefresh;
  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final code = info;
    final scan = onScan;

    final panels = _TwoPanels(
      first: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Intro(
            title: 'Show this code',
            body:
                'On a phone or tablet, open Near Share, tap Pair, then Scan '
                'code. On a computer, copy the link and paste it into Near '
                'Share there.',
          ),
          if (loading)
            const SizedBox(
              height: 248,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (code != null) ...[
            Center(
              child: Opacity(
                opacity: expired ? 0.15 : 1,
                child: FittedBox(
                  child: QrMatrixView(
                    size: code.qrSize,
                    modules: code.qrModules,
                    semanticLabel: expired
                        ? 'Expired pairing QR code'
                        : 'Pairing QR code',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              expired
                  ? 'This code has expired'
                  : _validUntil(context, code.expiresAtEpochSec),
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              if (code != null && !expired)
                FilledButton.tonalIcon(
                  onPressed: () => _copyLink(context, code.uri),
                  icon: const Icon(AppIcons.copy, size: 16),
                  label: const Text('Copy link'),
                ),
              if (!loading)
                OutlinedButton(
                  onPressed: onRefresh,
                  child: const Text('New code'),
                ),
            ],
          ),
        ],
      ),
      second: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Intro(
            title: 'Have a link?',
            body: 'Open it on this device, or paste it here.',
          ),
          TextField(
            controller: controller,
            autocorrect: false,
            enableSuggestions: false,
            minLines: 1,
            maxLines: 3,
            style: AppTypography.mono(color: context.colors.ink),
            decoration: const InputDecoration(
              labelText: 'Pairing link',
              hintText: 'nearshare://pair…',
            ),
          ),
          const SizedBox(height: 14),
          _PairButton(
            pairing: pairing,
            fields: [controller],
            onPressed: onPair,
          ),
        ],
      ),
    );
    if (scan == null) return panels;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Intro(
                title: 'Scan the other device',
                body: 'Point the camera at its pairing code.',
              ),
              FilledButton.icon(
                onPressed: pairing ? null : scan,
                icon: const Icon(AppIcons.scan, size: 18),
                label: Text(pairing ? 'Pairing…' : 'Scan code'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        panels,
      ],
    );
  }
}

/// Enabled once every field has text; shows progress while pairing.
class _PairButton extends StatelessWidget {
  const _PairButton({
    required this.pairing,
    required this.fields,
    required this.onPressed,
  });

  final bool pairing;
  final List<TextEditingController> fields;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(fields),
      builder: (context, _) => FilledButton(
        onPressed: pairing || fields.any((f) => f.text.trim().isEmpty)
            ? null
            : onPressed,
        child: Text(pairing ? 'Pairing…' : 'Pair'),
      ),
    );
  }
}

class _PinTab extends StatelessWidget {
  const _PinTab({
    required this.pairing,
    required this.info,
    required this.addrController,
    required this.pinController,
    required this.onToggle,
    required this.onPair,
  });

  final bool pairing;
  final PinPairingInfo? info;
  final TextEditingController addrController;
  final TextEditingController pinController;
  final VoidCallback onToggle;
  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final active = info;

    return _TwoPanels(
      first: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Intro(
            title: 'Show a PIN',
            body:
                'Enter it on the other device. It works once, and stops after '
                'three wrong tries.',
          ),
          if (active != null) ...[
            CodeDigits(code: active.pin, semanticPrefix: 'PIN'),
            const SizedBox(height: 16),
            if (active.addrs.isNotEmpty) ...[
              Text(
                'Address',
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
              SelectableText(
                active.addrs.first,
                textAlign: TextAlign.center,
                style: AppTypography.mono(color: c.ink, fontSize: 16),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              _validUntil(context, active.expiresAtEpochSec),
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onToggle, child: const Text('Stop')),
          ] else
            FilledButton.tonal(
              onPressed: onToggle,
              child: const Text('Create PIN'),
            ),
        ],
      ),
      second: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Intro(
            title: 'Enter a PIN',
            body: 'Type the address and PIN shown on the other device.',
          ),
          TextField(
            controller: addrController,
            autocorrect: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            style: AppTypography.mono(color: c.ink),
            decoration: const InputDecoration(
              labelText: 'Address',
              hintText: '192.168.1.42:52188',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: pinController,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[0-9 ]')),
              LengthLimitingTextInputFormatter(7),
            ],
            onSubmitted: (_) => onPair(),
            style: AppTypography.mono(color: c.ink, letterSpacing: 2),
            decoration: const InputDecoration(
              labelText: 'PIN',
              hintText: '849 201',
            ),
          ),
          const SizedBox(height: 14),
          _PairButton(
            pairing: pairing,
            fields: [addrController, pinController],
            onPressed: onPair,
          ),
        ],
      ),
    );
  }
}

class _DirectTab extends StatelessWidget {
  const _DirectTab({
    required this.caps,
    required this.starting,
    required this.session,
    required this.qr,
    required this.showWifiQr,
    required this.onToggleQr,
    required this.onStart,
    required this.onStop,
  });

  final DirectLinkCapabilities caps;
  final bool starting;
  final DirectLinkHostSession? session;
  final PairingQrInfo? qr;
  final bool showWifiQr;
  final VoidCallback onToggleQr;
  final void Function({required bool wifiDirect}) onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final hosting = session;
    final code = qr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (caps.canHostHotspot || caps.canHostWifiDirect) ...[
          Panel(
            child: hosting != null && code != null
                ? _HostingView(
                    session: hosting,
                    qr: code,
                    showWifiQr: showWifiQr,
                    onToggleQr: onToggleQr,
                    onStop: onStop,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _Intro(
                        title: 'Start a private network',
                        body:
                            'This device becomes the Wi-Fi network. The other '
                            'device scans a code to join it.',
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          if (caps.canHostHotspot)
                            FilledButton(
                              onPressed: starting
                                  ? null
                                  : () => onStart(wifiDirect: false),
                              child: const Text('Start hotspot'),
                            ),
                          if (caps.canHostWifiDirect)
                            OutlinedButton(
                              onPressed: starting
                                  ? null
                                  : () => onStart(wifiDirect: true),
                              child: const Text('Use Wi-Fi Direct'),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
        ],
        if (caps.supportsAwdl) ...[
          const _Tip(
            asset: AppAssets.badgeMesh,
            title: 'Between Apple devices, nothing to set up',
            body:
                'Macs, iPhones and iPads find each other without a router. '
                'Keep Wi-Fi and Bluetooth on, then look in Nearby.',
          ),
          const SizedBox(height: 14),
        ],
        const _Tip(
          asset: 'assets/icons/device_iphone.svg',
          title: 'Any mix of devices: use a personal hotspot',
          body:
              'Turn on the hotspot on one phone and join it from the other '
              "device. Files stay on that link and don't use mobile data.",
        ),
      ],
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip({required this.asset, required this.title, required this.body});

  final String asset;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Panel(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ThemedSvg(asset, width: 36, height: 36),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                const SizedBox(height: 4),
                Text(body, style: text.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HostingView extends StatelessWidget {
  const _HostingView({
    required this.session,
    required this.qr,
    required this.showWifiQr,
    required this.onToggleQr,
    required this.onStop,
  });

  final DirectLinkHostSession session;
  final PairingQrInfo qr;
  final bool showWifiQr;
  final VoidCallback onToggleQr;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final wifiSize = qr.wifiQrSize;
    final wifiModules = qr.wifiQrModules;
    final wifi = showWifiQr && wifiSize != null && wifiModules != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const MotionClip(
              assetPath: AppAssets.animHotspotBeacon,
              width: 48,
              height: 48,
              restProgress: 0.4,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Your network is on', style: text.titleMedium),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: FittedBox(
            child: QrMatrixView(
              size: wifi ? wifiSize : qr.qrSize,
              modules: wifi ? wifiModules : qr.qrModules,
              semanticLabel: wifi ? 'Wi-Fi QR code' : 'Pairing QR code',
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          wifi
              ? 'Scan with the other device\'s camera to join this network. '
                    'It then shows up in Nearby.'
              : 'Scan with Near Share on the other device to pair, or copy '
                    'the link and paste it there.',
          style: text.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 14),
        Panel(
          color: c.inset,
          radius: AppRadius.row,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            children: [
              for (final (label, value) in [
                ('Network', session.ssid),
                ('Password', session.psk),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 88,
                        child: Text(label, style: text.bodySmall),
                      ),
                      Expanded(
                        child: SelectableText(
                          value,
                          style: AppTypography.mono(color: c.ink),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            if (wifiModules != null)
              OutlinedButton(
                onPressed: onToggleQr,
                child: Text(wifi ? 'Show pairing code' : 'Show Wi-Fi code'),
              ),
            OutlinedButton(
              onPressed: () => _copyLink(context, qr.uri),
              child: const Text('Copy link'),
            ),
            FilledButton.tonal(
              onPressed: onStop,
              child: const Text('Turn off'),
            ),
          ],
        ),
      ],
    );
  }
}
