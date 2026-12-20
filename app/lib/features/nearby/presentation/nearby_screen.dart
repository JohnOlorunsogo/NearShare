import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/platform/proximity_shim.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';

/// Primary discovery hub showing this device's readiness, proximity actions,
/// and discovered nearby peers with one-tap sharing.
class NearbyScreen extends ConsumerWidget {
  /// Creates a [NearbyScreen].
  const NearbyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(engineBootstrapProvider);
    final deviceName = ref.watch(
      appSettingsProvider.select((s) => s.value?.deviceName ?? 'Starting...'),
    );
    final peers = ref.watch(engineUiProvider.select((s) => s.peerList));
    final sharedFds = ref.watch(pendingShareItemsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearby'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton.filledTonal(
              tooltip: 'Pair via QR or PIN',
              onPressed: () => context.push('/pair'),
              icon: const Icon(Icons.qr_code_2_rounded),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final padding = AppSpacing.pagePaddingForWidth(width);
          final useTwoColumns =
              AppSpacing.sizeClassForWidth(width) == WindowSizeClass.expanded &&
              peers.length > 1;

          return ResponsivePageBody(
            child: ListView(
              padding: padding,
              children: [
                AnimatedSwitcher(
                  duration: AppMotion.duration(context, AppMotion.medium),
                  switchInCurve: AppMotion.enterCurve,
                  switchOutCurve: AppMotion.exitCurve,
                  child: sharedFds.isEmpty
                      ? const SizedBox.shrink()
                      : Padding(
                          key: ValueKey<int>(sharedFds.length),
                          padding: const EdgeInsets.only(bottom: 14),
                          child: _PendingShareBanner(
                            items: sharedFds,
                            onClear: () => ref
                                .read(pendingShareItemsProvider.notifier)
                                .clear(),
                          ),
                        ),
                ),
                FadeSlideEntrance(
                  child: _LocalIdentityHero(
                    deviceName: deviceName,
                    boot: boot,
                    peerCount: peers.length,
                  ),
                ),
                const _ProximityControlsSection(),
                const SizedBox(height: 22),
                SectionHeader(
                  title: 'Nearby devices',
                  trailing: peers.isEmpty
                      ? null
                      : AnimatedStatusPill(
                          label: '${peers.length} online',
                          icon: Icons.circle,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                ),
                if (peers.isEmpty)
                  EmptyStateView(
                    icon: Icons.wifi_tethering_rounded,
                    useRadar: true,
                    title: 'Looking for nearby devices...',
                    description:
                        'Join the same Wi-Fi or personal hotspot on both '
                        'devices, or pair directly with a code.',
                    action: OutlinedButton.icon(
                      onPressed: () => context.push('/pair'),
                      icon: const Icon(Icons.qr_code_rounded, size: 18),
                      label: const Text('Pair with QR or PIN'),
                    ),
                  )
                else if (useTwoColumns)
                  _ExpandedPeerGrid(
                    peers: peers,
                    sharedFds: sharedFds,
                    onSend: (peer) =>
                        _handleSend(context, ref, peer, sharedFds),
                    onSendFolder: (peer) =>
                        _pickAndSendFolder(context, ref, peer),
                  )
                else
                  ...List<Widget>.generate(peers.length, (index) {
                    final peer = peers[index];
                    return Padding(
                      key: ValueKey<String>(peer.id),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: FadeSlideEntrance(
                        delay: AppMotion.staggerDelay(context, index),
                        child: _PeerCard(
                          peer: peer,
                          hasPendingShare: sharedFds.isNotEmpty,
                          onSendTap: () =>
                              _handleSend(context, ref, peer, sharedFds),
                          onSendFolderTap: () =>
                              _pickAndSendFolder(context, ref, peer),
                        ),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _handleSend(
    BuildContext context,
    WidgetRef ref,
    Peer peer,
    List<SharedFdItem> sharedFds,
  ) {
    if (sharedFds.isNotEmpty) {
      return _sendPendingFds(context, ref, peer, sharedFds);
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
    if (folderPath.isEmpty) return;

    try {
      await ref.read(engineUiProvider.notifier).sendFiles(peer, [folderPath]);
      if (context.mounted) context.go('/transfers');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed to send folder: $e')));
      }
    }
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
    if (paths.isEmpty) return;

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

class _LocalIdentityHero extends StatelessWidget {
  const _LocalIdentityHero({
    required this.deviceName,
    required this.boot,
    required this.peerCount,
  });

  final String deviceName;
  final AsyncValue<EngineStartInfo> boot;
  final int peerCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            RadarPulseAvatar(
              icon: Icons.radar_rounded,
              radius: 26,
              pulseTrigger: peerCount,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Visible as',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    deviceName,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  boot.when(
                    data: (_) => AnimatedStatusPill(
                      label: 'Ready offline',
                      icon: Icons.check_circle_outline_rounded,
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                    ),
                    loading: () => AnimatedStatusPill(
                      label: 'Starting...',
                      icon: Icons.hourglass_top_rounded,
                      backgroundColor: scheme.surfaceContainerHighest,
                      foregroundColor: scheme.onSurfaceVariant,
                    ),
                    error: (err, _) => Text(
                      'Engine error: $err',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingShareBanner extends StatelessWidget {
  const _PendingShareBanner({required this.items, required this.onClear});

  final List<SharedFdItem> items;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = items.fold<int>(0, (sum, i) => sum + i.size);
    final noun = items.length == 1 ? 'file' : 'files';

    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.ios_share_rounded,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ready to share ${items.length} $noun '
                    '(${formatBytes(total)})',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tap a device below to send right away',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Cancel shared files',
              onPressed: onClear,
              icon: Icon(Icons.close_rounded, color: scheme.onPrimaryContainer),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandedPeerGrid extends StatelessWidget {
  const _ExpandedPeerGrid({
    required this.peers,
    required this.sharedFds,
    required this.onSend,
    required this.onSendFolder,
  });

  final List<Peer> peers;
  final List<SharedFdItem> sharedFds;
  final ValueChanged<Peer> onSend;
  final ValueChanged<Peer> onSendFolder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final colWidth = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: List<Widget>.generate(peers.length, (index) {
            final peer = peers[index];
            return SizedBox(
              key: ValueKey<String>(peer.id),
              width: colWidth,
              child: FadeSlideEntrance(
                delay: AppMotion.staggerDelay(context, index),
                child: _PeerCard(
                  peer: peer,
                  hasPendingShare: sharedFds.isNotEmpty,
                  onSendTap: () => onSend(peer),
                  onSendFolderTap: () => onSendFolder(peer),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

class _PeerCard extends StatelessWidget {
  const _PeerCard({
    required this.peer,
    required this.hasPendingShare,
    required this.onSendTap,
    required this.onSendFolderTap,
  });

  final Peer peer;
  final bool hasPendingShare;
  final VoidCallback onSendTap;
  final VoidCallback onSendFolderTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return PressableScale(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: peer.trusted
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainerHigh,
                ),
                child: ExcludeSemantics(
                  child: Icon(
                    deviceIconForModel(peer.model),
                    color: peer.trusted
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      peer.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          formatDeviceModel(peer.model),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (peer.trusted)
                          AnimatedStatusPill(
                            label: 'Trusted',
                            icon: Icons.verified_user_outlined,
                            backgroundColor: scheme.secondaryContainer,
                            foregroundColor: scheme.onSecondaryContainer,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (!hasPendingShare) ...[
                IconButton(
                  tooltip: 'Send folder to ${peer.name}',
                  onPressed: onSendFolderTap,
                  icon: const Icon(Icons.folder_outlined),
                ),
                const SizedBox(width: 4),
              ],
              FilledButton.icon(
                onPressed: onSendTap,
                icon: const Icon(Icons.north_east_rounded, size: 18),
                label: Text(hasPendingShare ? 'Share' : 'Send'),
              ),
            ],
          ),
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
                      icon: const Icon(
                        Icons.bluetooth_searching_rounded,
                        size: 18,
                      ),
                      label: const Text('Stop BLE Scan'),
                    )
                  : FilledButton.tonalIcon(
                      onPressed: _toggleBle,
                      icon: const Icon(Icons.bluetooth_rounded, size: 18),
                      label: const Text('BLE Proximity (30s)'),
                    ),
            if (_caps.supportsNfcRead)
              OutlinedButton.icon(
                onPressed: _tapNfc,
                icon: const Icon(Icons.nfc_rounded, size: 18),
                label: const Text('Tap NFC'),
              ),
          ],
        ),
      ),
    );
  }
}
