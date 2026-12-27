import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/engine/engine_models.dart';
import '../../../core/engine/engine_providers.dart';
import '../../../core/platform/proximity_shim.dart';
import '../../../core/platform/share_intent_shim.dart';
import '../../../core/ui/app_colors.dart';
import '../../../core/ui/app_components.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/app_layout.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/ui/wave_field.dart';
import '../../pairing/presentation/pair_link_dialog.dart';

/// Home: who is nearby, and what to send them.
class NearbyScreen extends ConsumerWidget {
  const NearbyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peers = ref
        .watch(engineUiProvider.select((s) => s.peers))
        .values
        .toList(growable: false);
    final busy = ref.watch(fileWorkProvider) != FileWork.none;
    final send = busy ? null : (Peer peer) => _send(context, ref, peer);

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final gutter = AppSpacing.gutterForWidth(constraints.maxWidth);
          final safe = MediaQuery.paddingOf(context);
          final side = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _EngineProblem(),
              const _Tray(),
              const SizedBox(height: 24),
              _DeviceList(peers: peers, onSend: send),
              const _ProximityControls(),
            ],
          );

          if (constraints.maxWidth >= AppSpacing.expandedBreakpoint) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.sheet),
                      child: _Stage(
                        peers: peers,
                        onSend: send,
                        headerPadding: EdgeInsets.fromLTRB(
                          28,
                          safe.top + 20,
                          20,
                          0,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 408,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(20, safe.top + 32, 24, 32),
                    child: side,
                  ),
                ),
              ],
            );
          }

          return SingleChildScrollView(
            padding: EdgeInsets.only(bottom: safe.bottom + 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height:
                      safe.top +
                      math.min(480, constraints.maxWidth * 1.05).toDouble(),
                  child: _Stage(
                    peers: peers,
                    onSend: send,
                    blendsIntoPage: true,
                    headerPadding: EdgeInsets.fromLTRB(
                      gutter,
                      safe.top + 12,
                      gutter,
                      0,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: side,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Sends whatever is ready to go, or asks for files first.
  Future<void> _send(BuildContext context, WidgetRef ref, Peer peer) async {
    final shared = ref.read(pendingShareItemsProvider);
    final engine = ref.read(engineUiProvider.notifier);
    final work = ref.read(fileWorkProvider.notifier);
    try {
      await work.run(FileWork.preparing, () async {
        if (shared.isNotEmpty) {
          await engine.sendStaged(peer, shared);
          ref.read(pendingShareItemsProvider.notifier).clear();
        } else {
          var files = ref.read(stagedFilesProvider);
          if (files.isEmpty) {
            work.advance(FileWork.adding);
            files = await _pickFiles();
            if (files.isEmpty) return;
            work.advance(FileWork.preparing);
          }
          await engine.sendStaged(peer, files);
        }
        if (context.mounted) context.go('/transfers');
      });
    } catch (e) {
      if (context.mounted) showNotice(context, describeError(e));
    }
  }
}

Future<List<StagedFile>> _pickFiles() async {
  // Copies left by versions that let the picker copy every file.
  if (Platform.isAndroid) unawaited(FilePicker.clearTemporaryFiles());
  final picked = await FilePicker.pickFiles(
    // By default Android copies each file into the app first, which takes long
    // and needs the space twice for big files.
    androidOptions: const FilePickerAndroidOptions(
      safOptions: AndroidSAFOptions(copyToCache: false),
    ),
  );
  return [
    for (final f in picked)
      if (f.path ?? (f.uri.isScheme('content') ? '${f.uri}' : null)
          case final location?)
        StagedFile(location: location, name: f.name, size: f.lengthSync()),
  ];
}

/// The wave field with this device in the middle and others around it.
class _Stage extends ConsumerStatefulWidget {
  const _Stage({
    required this.peers,
    required this.onSend,
    required this.headerPadding,
    this.blendsIntoPage = false,
  });

  /// Fades the bottom edge into the page instead of ending in a clean edge.
  final bool blendsIntoPage;
  final List<Peer> peers;

  /// Null while files are being added or prepared.
  final ValueChanged<Peer>? onSend;
  final EdgeInsets headerPadding;

  @override
  ConsumerState<_Stage> createState() => _StageState();
}

class _StageState extends ConsumerState<_Stage> {
  int _pulse = 0;

  /// Evenly spread slots, filled so that few devices still look balanced.
  static const _angles = [-32.0, 212.0, 90.0, 148.0, 32.0, 270.0];

  static Offset _slot(int i) {
    final a = _angles[i] * math.pi / 180;
    return Offset(0.5 + 0.35 * math.cos(a), 0.57 + 0.27 * math.sin(a));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ground = Color.lerp(c.canvas, c.surface, 0.55)!;
    final boot = ref.watch(engineBootstrapProvider);
    final name = ref.watch(
      appSettingsProvider.select((s) => s.value?.deviceName ?? ''),
    );
    final shown = widget.peers.take(WaveField.maxPeers).toList();
    final hidden = widget.peers.length - shown.length;
    final status = switch (boot) {
      AsyncData() when name.isNotEmpty => 'Visible as $name',
      AsyncError() => 'Not visible to other devices',
      _ => 'Starting',
    };

    return ColoredBox(
      color: ground,
      child: LayoutBuilder(
        builder: (context, box) {
          Widget at(Offset p, double width, double lift, Widget child) =>
              Positioned(
                left: p.dx * box.maxWidth - width / 2,
                top: p.dy * box.maxHeight - lift,
                width: width,
                child: child,
              );

          return Stack(
            children: [
              Positioned.fill(
                child: WaveField(
                  self: const Offset(0.5, 0.57),
                  peers: [for (var i = 0; i < shown.length; i++) _slot(i)],
                  spacing: math.max(18, box.maxHeight / 26),
                  replay: (_pulse, shown.map((p) => p.id).join()),
                ),
              ),
              if (widget.blendsIntoPage)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 64,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [c.canvas, c.canvas.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ),
                ),
              at(
                const Offset(0.5, 0.57),
                72,
                36,
                Center(
                  child: IconDisc(
                    size: 72,
                    background: c.self,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.mode(c.onSelf, BlendMode.srcIn),
                      child: ThemedSvg.device(
                        Platform.operatingSystem,
                        size: 36,
                      ),
                    ),
                  ),
                ),
              ),
              for (final (i, peer) in shown.indexed)
                at(
                  _slot(i),
                  116,
                  32,
                  _PeerNode(
                    peer: peer,
                    onTap: switch (widget.onSend) {
                      final send? => () => send(peer),
                      null => null,
                    },
                  ),
                ),
              // Quiets the waves behind the title.
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: widget.headerPadding.top + 96,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.4, 1],
                        colors: [ground, ground.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: widget.headerPadding,
                child: PageHeader(
                  title: 'Nearby',
                  subtitle: hidden > 0
                      ? '$status, $hidden more in the list'
                      : status,
                  actions: [
                    IconButton(
                      tooltip: 'Send out a new signal',
                      onPressed: () => setState(() => _pulse++),
                      icon: const Icon(AppIcons.nearby),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonalIcon(
                      onPressed: () => context.push('/pair'),
                      icon: const Icon(AppIcons.qrCode, size: 18),
                      label: const Text('Pair'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Text that stays legible on top of the waves.
class _Caption extends StatelessWidget {
  const _Caption(this.label, {this.style});

  final String label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colors.surface,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: style,
        ),
      ),
    );
  }
}

class _PeerNode extends StatelessWidget {
  const _PeerNode({required this.peer, required this.onTap});

  final Peer peer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // The list below offers the same action with a full label.
    return ExcludeSemantics(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: PressableScale(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconDisc(
                size: 64,
                background: c.surface,
                border: c.peer,
                child: ThemedSvg.device(peer.model, size: 32),
              ),
              const SizedBox(height: 6),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: _Caption(
                  peer.name,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explains why discovery is off, with a way to try again.
class _EngineProblem extends ConsumerWidget {
  const _EngineProblem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(engineBootstrapProvider);
    if (!boot.hasError || boot.isLoading) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ErrorNotice(
        message: "Near Share couldn't start. ${describeError(boot.error!)}",
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(engineBootstrapProvider),
      ),
    );
  }
}

/// The files that will go to the next device the user picks.
class _Tray extends ConsumerWidget {
  const _Tray();

  static const _visible = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final shared = ref.watch(pendingShareItemsProvider);
    final staged = ref.watch(stagedFilesProvider);
    final work = ref.watch(fileWorkProvider);

    if (shared.isNotEmpty) {
      return _TrayPanel(
        title: _title(shared),
        work: work,
        onClear: () => ref.read(pendingShareItemsProvider.notifier).clear(),
        rows: [
          for (final f in shared.take(_visible))
            FileRow(name: f.name, size: f.size),
          if (shared.length > _visible) _more(text, shared.length - _visible),
        ],
      );
    }

    if (staged.isNotEmpty) {
      return _TrayPanel(
        title: _title(staged),
        work: work,
        onClear: () => ref.read(stagedFilesProvider.notifier).clear(),
        rows: [
          for (final file in staged.take(_visible))
            FileRow(
              name: file.name,
              size: file.size,
              icon: file.isFolder ? AppAssets.fileFolder : null,
              trailing: IconButton(
                tooltip: 'Remove ${file.name}',
                onPressed: work != FileWork.none
                    ? null
                    : () => ref.read(stagedFilesProvider.notifier).remove(file),
                icon: const Icon(AppIcons.close, size: 16),
              ),
            ),
          if (staged.length > _visible) _more(text, staged.length - _visible),
        ],
        footer: const _AddButtons(primary: false),
      );
    }

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('What do you want to send?', style: text.titleLarge),
          const SizedBox(height: 6),
          Text(
            'Add files, then pick a device. You can send the same files to '
            'more than one.',
            style: text.bodyMedium,
          ),
          const SizedBox(height: 18),
          if (work != FileWork.none) ...[
            _FileWorkStatus(work),
            const SizedBox(height: 14),
          ],
          const _AddButtons(primary: true),
        ],
      ),
    );
  }

  /// How many files there are, and their size if all sizes are known.
  static String _title(List<StagedFile> files) {
    final count = files.length;
    final ready = '$count ${count == 1 ? 'item' : 'items'} ready';
    final sizes = files.map((f) => f.size);
    if (sizes.contains(null)) return ready;
    final bytes = sizes.nonNulls.fold<int>(0, (a, b) => a + b);
    return '$ready, ${formatBytes(bytes)}';
  }

  static Widget _more(TextTheme text, int n) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text('and $n more', style: text.bodySmall),
  );
}

/// Says that files are being worked on, so a wait does not look like a freeze.
class _FileWorkStatus extends StatelessWidget {
  const _FileWorkStatus(this.work);

  final FileWork work;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              work == FileWork.adding
                  ? 'Adding files…'
                  : 'Getting files ready to send…',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrayPanel extends StatelessWidget {
  const _TrayPanel({
    required this.title,
    required this.rows,
    required this.onClear,
    required this.work,
    this.footer,
  });

  final String title;
  final List<Widget> rows;
  final VoidCallback onClear;
  final FileWork work;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 4),
              Expanded(child: Text(title, style: text.titleMedium)),
              TextButton(
                onPressed: work == FileWork.none ? onClear : null,
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Panel(
            color: c.inset,
            radius: AppRadius.row,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: work == FileWork.none
                ? Text('Now pick a device.', style: text.bodyMedium)
                : _FileWorkStatus(work),
          ),
          if (footer != null) ...[const SizedBox(height: 14), footer!],
        ],
      ),
    );
  }
}

class _AddButtons extends ConsumerWidget {
  const _AddButtons({required this.primary});

  /// Whether adding files is the main thing to do right now.
  final bool primary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.read(fileWorkProvider.notifier);
    final staged = ref.read(stagedFilesProvider.notifier);
    final busy = ref.watch(fileWorkProvider) != FileWork.none;
    Future<void> add(Future<List<StagedFile>> Function() pick) async {
      try {
        await work.run(FileWork.adding, () async => staged.add(await pick()));
      } catch (e) {
        if (context.mounted) showNotice(context, describeError(e));
      }
    }

    void files() => add(_pickFiles);
    void folder() => add(() async {
      final uri = await FilePicker.pickDirectory();
      if (uri == null) return const [];
      if (uri.isScheme('file')) {
        return [StagedFile.path(uri.toFilePath(), isFolder: true)];
      }
      final location = '$uri';
      final name = await ref.read(shareIntentShimProvider).folderName(location);
      return [
        StagedFile(location: location, name: name ?? 'Folder', isFolder: true),
      ];
    });
    const fileIcon = Icon(AppIcons.stageFiles, size: 18);

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        if (primary)
          FilledButton.icon(
            onPressed: busy ? null : files,
            icon: fileIcon,
            label: const Text('Add files'),
          )
        else
          OutlinedButton.icon(
            onPressed: busy ? null : files,
            icon: fileIcon,
            label: const Text('Add files'),
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : folder,
          icon: const Icon(AppIcons.folder, size: 18),
          label: const Text('Add folder'),
        ),
      ],
    );
  }
}

class _DeviceList extends StatelessWidget {
  const _DeviceList({required this.peers, required this.onSend});

  final List<Peer> peers;

  /// Null while files are being added or prepared.
  final ValueChanged<Peer>? onSend;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final send = onSend;
    if (peers.isEmpty) {
      return Panel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const MotionClip(
              assetPath: AppAssets.animRadar,
              width: 52,
              height: 52,
              restProgress: 0.4,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Looking for devices', style: text.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Open Near Share on the other device and join the same '
                    'Wi-Fi. No Wi-Fi? Pair them directly.',
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 6),
                  Transform.translate(
                    offset: const Offset(-16, 0),
                    child: TextButton(
                      onPressed: () => context.push('/pair'),
                      child: const Text('Pair a device'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          peers.length == 1 ? '1 device' : '${peers.length} devices',
        ),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              for (final peer in peers)
                Padding(
                  key: ValueKey(peer.id),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      IconDisc(
                        background: context.colors.inset,
                        size: 48,
                        child: ThemedSvg.device(peer.model),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(peer.name, style: text.titleSmall),
                            const SizedBox(height: 4),
                            if (peer.trusted)
                              StatusTag.trusted(context)
                            else
                              Text(
                                formatDeviceModel(peer.model),
                                style: text.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Semantics(
                        label: 'Send to ${peer.name}',
                        excludeSemantics: true,
                        button: true,
                        enabled: send != null,
                        onTap: send == null ? null : () => send(peer),
                        child: FilledButton(
                          onPressed: send == null ? null : () => send(peer),
                          child: const Text('Send'),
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

/// Bluetooth and NFC discovery, on devices that have them.
class _ProximityControls extends ConsumerStatefulWidget {
  const _ProximityControls();

  @override
  ConsumerState<_ProximityControls> createState() => _ProximityControlsState();
}

class _ProximityControlsState extends ConsumerState<_ProximityControls> {
  late final ProximityShim _shim;
  ProximityCapabilities _caps = const ProximityCapabilities.none();
  bool _searching = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _shim = ref.read(proximityShimProvider)
      ..onBleScanStopped = () {
        if (mounted) setState(() => _searching = false);
      }
      ..onPeerDiscovered = (name) {
        if (mounted) showNotice(context, 'Found $name');
      }
      ..onNfcRead = _askAboutNfc;
    _loadCaps();
  }

  @override
  void dispose() {
    _shim
      ..onBleScanStopped = null
      ..onPeerDiscovered = null
      ..onNfcRead = null;
    if (_searching) _shim.stopBleProximity();
    super.dispose();
  }

  Future<void> _loadCaps() async {
    final caps = await _shim.capabilities();
    if (mounted) setState(() => _caps = caps);
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showNotice(context, describeError(e));
    }
  }

  Future<void> _toggleBluetooth() => _run(() async {
    final start = !_searching;
    await (start ? _shim.startBleProximity() : _shim.stopBleProximity());
    if (mounted) setState(() => _searching = start);
  });

  /// Pairs with what was tapped only if the user recognises it.
  Future<void> _askAboutNfc(Uint8List cbor) async {
    if (!mounted || _asking) return;
    _asking = true;
    try {
      await _run(() async {
        final repo = ref.read(engineRepositoryProvider);
        final preview = await repo.previewProximityBootstrap(cbor);
        if (!mounted) return;
        final agreed = await showDialog<bool>(
          context: context,
          builder: (_) => PairLinkDialog(preview: preview, viaNfc: true),
        );
        if (agreed != true) return;
        final outcome = await repo.ingestProximityBootstrap(
          cbor: cbor,
          trust: true,
        );
        ref.invalidate(knownDevicesProvider);
        if (mounted) showNotice(context, 'Paired with ${outcome.peer.name}');
      });
    } finally {
      _asking = false;
    }
  }

  Future<void> _tapNfc() => _run(() async {
    await _shim.startNfcRead();
    if (mounted) showNotice(context, 'Hold the two devices back to back');
  });

  @override
  Widget build(BuildContext context) {
    if (!_caps.hasAny) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle('Right next to you?'),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (_caps.supportsBle)
                OutlinedButton.icon(
                  onPressed: _toggleBluetooth,
                  icon: Icon(
                    _searching ? AppIcons.bleScanning : AppIcons.ble,
                    size: 18,
                  ),
                  label: Text(
                    _searching ? 'Stop searching' : 'Search with Bluetooth',
                  ),
                ),
              if (_caps.supportsNfcRead)
                OutlinedButton.icon(
                  onPressed: _tapNfc,
                  icon: const Icon(AppIcons.nfc, size: 18),
                  label: const Text('Tap to pair'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
