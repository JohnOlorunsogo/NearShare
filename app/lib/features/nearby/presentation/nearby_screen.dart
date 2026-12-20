import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/platform/proximity_shim.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/app_typography.dart';
import '../../../core/ui/prism_tokens.dart';

/// Spatial discovery workspace featuring an interactive orbital radar stage,
/// multi-peer file staging, BLE/NFC proximity triggers, and duotone peer cards.
class NearbyScreen extends ConsumerWidget {
  /// Creates a [NearbyScreen].
  const NearbyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prism = context.prism;
    final boot = ref.watch(engineBootstrapProvider);
    final deviceName = ref.watch(
      appSettingsProvider.select((s) => s.value?.deviceName ?? 'Starting...'),
    );
    final peers = ref.watch(engineUiProvider.select((s) => s.peerList));
    final sharedFds = ref.watch(pendingShareItemsProvider);
    final stagedPaths = ref.watch(stagedFilesProvider);
    final hasQueuedPayload = sharedFds.isNotEmpty || stagedPaths.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearby'),
        actions: [
          IconButton(
            tooltip: 'Stage files for quick send',
            onPressed: () => _stageFiles(ref),
            icon: Icon(
              AppIcons.stageFiles,
              color: stagedPaths.isNotEmpty ? prism.brand : prism.inkSecondary,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton.filledTonal(
              tooltip: 'Pair via QR or PIN',
              onPressed: () => context.push('/pair'),
              icon: const Icon(AppIcons.qrCode, size: 19),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final padding = AppSpacing.pagePaddingForWidth(width);
          final isExpanded =
              AppSpacing.sizeClassForWidth(width) == WindowSizeClass.expanded;

          final radarColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FadeSlideEntrance(
                child: _SpatialRadarStageCard(
                  deviceName: deviceName,
                  boot: boot,
                  peers: peers,
                  onPeerNodeTap: (peer) =>
                      _handleSend(context, ref, peer, sharedFds, stagedPaths),
                ),
              ),
              const _ProximityControlsSection(),
            ],
          );

          final rosterColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sharedFds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: _PendingShareBanner(
                    items: sharedFds,
                    onClear: () =>
                        ref.read(pendingShareItemsProvider.notifier).clear(),
                  ),
                ),
              if (stagedPaths.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: _StagedFilesBanner(
                    paths: stagedPaths,
                    onClear: () =>
                        ref.read(stagedFilesProvider.notifier).clear(),
                  ),
                ),
              SectionHeader(
                title: 'Nearby devices',
                trailing: peers.isEmpty
                    ? null
                    : AnimatedStatusPill(
                        label: '${peers.length} ONLINE',
                        icon: AppIcons.bolt,
                        backgroundColor: prism.signalActiveSoft,
                        foregroundColor: prism.signalActive,
                        monospace: true,
                      ),
              ),
              if (peers.isEmpty)
                IllustratedEmptyState(
                  illustrationAsset: AppAssets.illustRadar,
                  lottieOverlayAsset: AppAssets.animRadar,
                  title: 'Scanning local mesh for peers',
                  description:
                      'Connect both devices to the same Wi-Fi or personal '
                      'hotspot, or establish a direct link via QR or PIN.',
                  action: OutlinedButton.icon(
                    onPressed: () => context.push('/pair'),
                    icon: const Icon(AppIcons.qrCode, size: 17),
                    label: const Text('Open Connection Studio'),
                  ),
                )
              else
                ...List<Widget>.generate(peers.length, (index) {
                  final peer = peers[index];
                  return Padding(
                    key: ValueKey<String>(peer.id),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FadeSlideEntrance(
                      delay: AppMotion.staggerDelay(context, index),
                      child: _EnterprisePeerCard(
                        peer: peer,
                        hasQueuedPayload: hasQueuedPayload,
                        onSendTap: () => _handleSend(
                          context,
                          ref,
                          peer,
                          sharedFds,
                          stagedPaths,
                        ),
                        onSendFolderTap: () =>
                            _pickAndSendFolder(context, ref, peer),
                      ),
                    ),
                  );
                }),
            ],
          );

          if (isExpanded) {
            return ResponsivePageBody(
              child: SingleChildScrollView(
                padding: padding,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 356, child: radarColumn),
                    const SizedBox(width: 24),
                    Expanded(child: rosterColumn),
                  ],
                ),
              ),
            );
          }

          return ResponsivePageBody(
            child: ListView(
              padding: padding,
              children: [radarColumn, const SizedBox(height: 24), rosterColumn],
            ),
          );
        },
      ),
    );
  }

  Future<void> _stageFiles(WidgetRef ref) async {
    final picked = await FilePicker.pickFiles();
    final paths = picked
        .map((f) => f.path)
        .whereType<String>()
        .toList(growable: false);
    if (paths.isEmpty) return;
    ref.read(stagedFilesProvider.notifier).setPaths(paths);
  }

  Future<void> _handleSend(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
    List<SharedFdItem> sharedFds,
    List<String> stagedPaths,
  ) {
    if (sharedFds.isNotEmpty) {
      return _sendPendingFds(context, ref, peer, sharedFds);
    }
    if (stagedPaths.isNotEmpty) {
      return _sendPaths(context, ref, peer, stagedPaths);
    }
    return _pickAndSend(context, ref, peer);
  }

  Future<void> _sendPendingFds(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
    List<SharedFdItem> fds,
  ) async {
    try {
      await ref.read(engineUiProvider.notifier).sendFds(peer, fds);
      ref.read(pendingShareItemsProvider.notifier).clear();
      if (context.mounted) context.go('/transfers');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send shared files: $e')),
        );
      }
    }
  }

  Future<void> _pickAndSendFolder(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
  ) async {
    final folderUri = await FilePicker.pickDirectory();
    if (folderUri == null) return;
    final folderPath = folderUri.scheme == 'file'
        ? folderUri.toFilePath()
        : folderUri.path;
    if (folderPath.isEmpty || !context.mounted) return;
    await _sendPaths(context, ref, peer, [folderPath]);
  }

  Future<void> _pickAndSend(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
  ) async {
    final picked = await FilePicker.pickFiles();
    final paths = picked
        .map((f) => f.path)
        .whereType<String>()
        .toList(growable: false);
    if (paths.isEmpty || !context.mounted) return;
    await _sendPaths(context, ref, peer, paths);
  }

  Future<void> _sendPaths(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
    List<String> paths,
  ) async {
    try {
      await ref.read(engineUiProvider.notifier).sendFiles(peer, paths);
      if (context.mounted) context.go('/transfers');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to start transfer: $e')));
      }
    }
  }
}

class _SpatialRadarStageCard extends StatelessWidget {
  const _SpatialRadarStageCard({
    required this.deviceName,
    required this.boot,
    required this.peers,
    required this.onPeerNodeTap,
  });

  final String deviceName;
  final AsyncValue<EngineStartInfo> boot;
  final List<Peer> peers;
  final ValueChanged<Peer> onPeerNodeTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;

    return PrismCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const BrandLogoMark(size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'THIS NODE',
                      style: AppTypography.overline(prism.inkMuted),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: prism.inkPrimary,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
              boot.when(
                data: (info) => AnimatedStatusPill(
                  label: ':${info.port}',
                  icon: AppIcons.checkCircle,
                  backgroundColor: prism.signalTrustSoft,
                  foregroundColor: prism.signalTrust,
                  monospace: true,
                ),
                loading: () => AnimatedStatusPill(
                  label: 'BOOT',
                  icon: AppIcons.pending,
                  backgroundColor: prism.surface2,
                  foregroundColor: prism.inkMuted,
                  monospace: true,
                ),
                error: (_, _) => AnimatedStatusPill(
                  label: 'ERR',
                  icon: AppIcons.error,
                  backgroundColor: prism.signalDangerSoft,
                  foregroundColor: prism.signalDanger,
                  monospace: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Center(
            child: _OrbitalRadarCanvas(peers: peers, onPeerTap: onPeerNodeTap),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const DuotoneSvgBadge(
                    assetPath: AppAssets.badgeQuic,
                    size: 24,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'QUIC mTLS • BLAKE3',
                    style: AppTypography.mono(
                      color: prism.inkMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
              Text(
                peers.isEmpty ? 'Awaiting peers' : 'Tap node or Send to beam',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: prism.inkMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OrbitalRadarCanvas extends StatelessWidget {
  const _OrbitalRadarCanvas({required this.peers, required this.onPeerTap});

  final List<Peer> peers;
  final ValueChanged<Peer> onPeerTap;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    const stageSize = 216.0;
    const orbitRadius = 74.0;
    final visibleOrbitPeers = peers.take(6).toList(growable: false);

    return SizedBox(
      width: stageSize,
      height: stageSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: const Size(stageSize, stageSize),
            painter: _RadarGridPainter(
              ringColor: prism.borderSubtle,
              axisColor: prism.borderSubtle.withValues(alpha: 0.55),
            ),
          ),
          PrismLottie(
            assetPath: AppAssets.animRadar,
            width: 176,
            height: 176,
            trigger: peers.length,
          ),
          const BrandLogoMark(size: 46),
          ...List<Widget>.generate(visibleOrbitPeers.length, (i) {
            final peer = visibleOrbitPeers[i];
            final angle =
                -math.pi / 3 + (i * 2 * math.pi / visibleOrbitPeers.length);
            final dx = math.cos(angle) * orbitRadius;
            final dy = math.sin(angle) * orbitRadius;
            return Transform.translate(
              offset: Offset(dx, dy),
              child: ExcludeSemantics(
                child: Tooltip(
                  message: 'Beam to ${peer.name}',
                  child: GestureDetector(
                    onTap: () => onPeerTap(peer),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: prism.surface1,
                        border: Border.all(
                          color: peer.trusted ? prism.signalTrust : prism.brand,
                          width: 2,
                        ),
                        boxShadow: prism.cardShadow,
                      ),
                      child: DuotoneSvgBadge.forDeviceModel(
                        peer.model,
                        size: 32,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _RadarGridPainter extends CustomPainter {
  const _RadarGridPainter({required this.ringColor, required this.axisColor});

  final Color ringColor;
  final Color axisColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    final ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1.0;

    canvas
      ..drawCircle(center, maxR * 0.96, ringPaint)
      ..drawCircle(center, maxR * 0.68, ringPaint)
      ..drawCircle(center, maxR * 0.40, ringPaint)
      ..drawLine(
        Offset(center.dx - maxR * 0.96, center.dy),
        Offset(center.dx + maxR * 0.96, center.dy),
        axisPaint,
      )
      ..drawLine(
        Offset(center.dx, center.dy - maxR * 0.96),
        Offset(center.dx, center.dy + maxR * 0.96),
        axisPaint,
      );
  }

  @override
  bool shouldRepaint(covariant _RadarGridPainter oldDelegate) {
    return oldDelegate.ringColor != ringColor ||
        oldDelegate.axisColor != axisColor;
  }
}

class _PendingShareBanner extends StatelessWidget {
  const _PendingShareBanner({required this.items, required this.onClear});

  final List<SharedFdItem> items;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final total = items.fold<int>(0, (sum, i) => sum + i.size);
    final noun = items.length == 1 ? 'file' : 'files';

    return PrismCard(
      backgroundColor: prism.brandSoft,
      borderColor: prism.brand.withValues(alpha: 0.35),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(AppIcons.shareTray, color: prism.brand, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ready to share ${items.length} $noun (${formatBytes(total)})',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: prism.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Select any peer below to dispatch immediately',
                  style: TextStyle(fontSize: 12.5, color: prism.inkSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel shared files',
            onPressed: onClear,
            icon: Icon(AppIcons.close, color: prism.inkPrimary, size: 18),
          ),
        ],
      ),
    );
  }
}

class _StagedFilesBanner extends StatelessWidget {
  const _StagedFilesBanner({required this.paths, required this.onClear});

  final List<String> paths;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final noun = paths.length == 1 ? 'file' : 'files';

    return PrismCard(
      backgroundColor: prism.signalActiveSoft,
      borderColor: prism.signalActive.withValues(alpha: 0.35),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(
              AppIcons.stageFiles,
              color: prism.signalActive,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${paths.length} $noun staged for multi-peer beaming',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: prism.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tap Share on one or more peers to beam without re-picking',
                  style: TextStyle(fontSize: 12.5, color: prism.inkSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Clear staged files',
            onPressed: onClear,
            icon: Icon(AppIcons.close, color: prism.inkPrimary, size: 18),
          ),
        ],
      ),
    );
  }
}

class _EnterprisePeerCard extends StatelessWidget {
  const _EnterprisePeerCard({
    required this.peer,
    required this.hasQueuedPayload,
    required this.onSendTap,
    required this.onSendFolderTap,
  });

  final Peer peer;
  final bool hasQueuedPayload;
  final VoidCallback onSendTap;
  final VoidCallback onSendFolderTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;
    final endpoint = peer.addrs.isNotEmpty ? peer.addrs.first : 'mDNS';

    return PressableScale(
      child: PrismCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            DuotoneSvgBadge.forDeviceModel(peer.model, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        peer.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: prism.inkPrimary,
                          letterSpacing: -0.2,
                        ),
                      ),
                      if (peer.trusted)
                        AnimatedStatusPill(
                          label: 'Trusted',
                          icon: AppIcons.trusted,
                          backgroundColor: prism.signalTrustSoft,
                          foregroundColor: prism.signalTrust,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${formatDeviceModel(peer.model)} • $endpoint',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.mono(
                      color: prism.inkMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!hasQueuedPayload) ...[
              IconButton(
                tooltip: 'Send folder to ${peer.name}',
                onPressed: onSendFolderTap,
                icon: Icon(
                  AppIcons.folder,
                  size: 19,
                  color: prism.inkSecondary,
                ),
              ),
              const SizedBox(width: 4),
            ],
            FilledButton.icon(
              onPressed: onSendTap,
              icon: const Icon(AppIcons.send, size: 16),
              label: Text(hasQueuedPayload ? 'Share' : 'Send'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProximityControlsSection extends ConsumerStatefulWidget {
  const _ProximityControlsSection();

  @override
  ConsumerState<_ProximityControlsSection> createState() =>
      _ProximityControlsSectionState();
}

class _ProximityControlsSectionState
    extends ConsumerState<_ProximityControlsSection> {
  late final ProximityShim _shim;
  ProximityCapabilities _caps = const ProximityCapabilities.none();
  bool _bleActive = false;

  @override
  void initState() {
    super.initState();
    _shim = ref.read(proximityShimProvider);
    _shim.onBleScanStopped = () {
      if (mounted) setState(() => _bleActive = false);
    };
    _shim.onPeerDiscovered = (name, source) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Found $name via ${source.toUpperCase()}')),
        );
      }
    };
    _loadCaps();
  }

  @override
  void dispose() {
    if (_bleActive) {
      _shim.stopBleProximity();
    }
    super.dispose();
  }

  Future<void> _loadCaps() async {
    final caps = await _shim.capabilities();
    if (mounted) setState(() => _caps = caps);
  }

  Future<void> _toggleBle() async {
    try {
      if (_bleActive) {
        await _shim.stopBleProximity();
        if (mounted) setState(() => _bleActive = false);
      } else {
        await _shim.startBleProximity();
        if (mounted) setState(() => _bleActive = true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('BLE proximity error: $e')));
      }
    }
  }

  Future<void> _tapNfc() async {
    try {
      await _shim.startNfcRead();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Hold devices back-to-back (< 4 cm) to pair via NFC'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('NFC error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_caps.hasAny) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: FadeSlideEntrance(
        delay: AppMotion.staggerDelay(context, 1),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (_caps.supportsBle)
              _bleActive
                  ? FilledButton.icon(
                      onPressed: _toggleBle,
                      icon: const Icon(AppIcons.bleScanning, size: 17),
                      label: const Text('Stop BLE Scan'),
                    )
                  : FilledButton.tonalIcon(
                      onPressed: _toggleBle,
                      icon: const Icon(AppIcons.ble, size: 17),
                      label: const Text('BLE Proximity (30s)'),
                    ),
            if (_caps.supportsNfcRead)
              OutlinedButton.icon(
                onPressed: _tapNfc,
                icon: const Icon(AppIcons.nfc, size: 17),
                label: const Text('Tap NFC'),
              ),
          ],
        ),
      ),
    );
  }
}
