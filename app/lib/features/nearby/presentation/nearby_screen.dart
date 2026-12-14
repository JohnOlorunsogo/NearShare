import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';

/// Primary screen displaying this device's local status and discovered nearby
/// peers on the local network.
class NearbyScreen extends ConsumerWidget {
  const NearbyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(engineBootstrapProvider);
    final settings = ref.watch(appSettingsProvider);
    final ui = ref.watch(engineUiProvider);
    final repo = ref.watch(engineRepositoryProvider);
    final sharedFds = ref.watch(pendingShareItemsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearby'),
        actions: [
          IconButton(
            tooltip: 'Pair via QR or PIN',
            onPressed: () => context.push('/pair'),
            icon: const Icon(Icons.qr_code_2_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (sharedFds.isNotEmpty) ...[
            _PendingShareBanner(
              items: sharedFds,
              onClear: () =>
                  ref.read(pendingShareItemsProvider.notifier).clear(),
            ),
            const SizedBox(height: 12),
          ],
          _LocalDeviceCard(
            deviceName: settings.value?.deviceName ?? 'Starting...',
            boot: boot,
            engineVersion: repo.engineVersion(),
          ),
          const SizedBox(height: 20),
          Text(
            'Nearby devices',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (ui.peerList.isEmpty)
            const _EmptyPeersCard()
          else
            ...ui.peerList.map(
              (peer) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PeerTile(
                  peer: peer,
                  hasPendingShare: sharedFds.isNotEmpty,
                  onSendTap: () => sharedFds.isNotEmpty
                      ? _sendPendingFds(context, ref, peer, sharedFds)
                      : _pickAndSend(context, ref, peer),
                  onSendFolderTap: () => _pickAndSendFolder(context, ref, peer),
                ),
              ),
            ),
        ],
      ),
    );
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
      if (context.mounted) {
        context.go('/transfers');
      }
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
      if (context.mounted) {
        context.go('/transfers');
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to start transfer: $e')));
      }
    }
  }
}

class _LocalDeviceCard extends StatelessWidget {
  const _LocalDeviceCard({
    required this.deviceName,
    required this.boot,
    required this.engineVersion,
  });

  final String deviceName;
  final AsyncValue<EngineStartInfo> boot;
  final String engineVersion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Icon(
                Icons.radar_rounded,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    deviceName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  boot.when(
                    data: (info) => Text(
                      'Ready offline • Port ${info.port} • $engineVersion',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    loading: () => const Text('Starting local engine...'),
                    error: (err, _) => Text(
                      'Engine error: $err',
                      style: TextStyle(color: theme.colorScheme.error),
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
    final total = items.fold<int>(0, (sum, i) => sum + i.size);
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: ListTile(
        leading: const Icon(Icons.ios_share_rounded),
        title: Text(
          'Ready to share ${items.length} '
          '${items.length == 1 ? 'file' : 'files'} (${formatBytes(total)})',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: const Text('Tap a nearby device below to send'),
        trailing: IconButton(
          tooltip: 'Cancel shared files',
          onPressed: onClear,
          icon: const Icon(Icons.close_rounded),
        ),
      ),
    );
  }
}

class _PeerTile extends StatelessWidget {
  const _PeerTile({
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
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: peer.trusted
              ? theme.colorScheme.secondaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          child: Icon(
            peer.trusted ? Icons.verified_user_outlined : Icons.devices_rounded,
          ),
        ),
        title: Text(
          peer.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${peer.model}${peer.trusted ? ' • Trusted' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!hasPendingShare)
              IconButton(
                tooltip: 'Send folder to ${peer.name}',
                onPressed: onSendFolderTap,
                icon: const Icon(Icons.folder_outlined),
              ),
            FilledButton.tonalIcon(
              onPressed: onSendTap,
              icon: const Icon(Icons.send_rounded, size: 18),
              label: Text(hasPendingShare ? 'Share' : 'Send'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPeersCard extends StatelessWidget {
  const _EmptyPeersCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(
              Icons.wifi_tethering_rounded,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'Looking for nearby devices...',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Make sure both devices are on the same Wi-Fi network or '
              'connected to a phone hotspot. Public/hotel Wi-Fi with client '
              'isolation can block local discovery.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
