import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/network_shim.dart';
import '../platform/share_intent_shim.dart';
import '../security/identity_seed_store.dart';
import 'engine_models.dart';
import 'engine_repository.dart';
import 'rust_engine_repository.dart';

final _log = Logger('EngineProviders');

/// Provides the active `EngineRepository`. Overridden in widget tests with
/// `FakeEngineRepository`.
final engineRepositoryProvider = Provider<EngineRepository>((ref) {
  return RustEngineRepository();
});

/// User-configurable settings persisted in `SharedPreferences`.
@immutable
class AppSettings {
  /// Creates an [AppSettings] value.
  const AppSettings({
    required this.deviceName,
    required this.autoAcceptTrusted,
    required this.downloadDir,
    this.themeMode = ThemeMode.system,
  });

  /// Human-readable device name broadcast on the local network.
  final String deviceName;

  /// Whether incoming offers from trusted devices bypass confirmation.
  final bool autoAcceptTrusted;

  /// Local filesystem directory where received files are saved.
  final String downloadDir;

  /// Preferred light, dark, or system appearance mode.
  final ThemeMode themeMode;

  /// Returns a copy with selectively updated fields.
  AppSettings copyWith({
    String? deviceName,
    bool? autoAcceptTrusted,
    String? downloadDir,
    ThemeMode? themeMode,
  }) {
    return AppSettings(
      deviceName: deviceName ?? this.deviceName,
      autoAcceptTrusted: autoAcceptTrusted ?? this.autoAcceptTrusted,
      downloadDir: downloadDir ?? this.downloadDir,
      themeMode: themeMode ?? this.themeMode,
    );
  }
}

/// Manages persisted [AppSettings] and synchronizes engine preferences.
class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  static const _nameKey = 'device_name';
  static const _autoAcceptKey = 'auto_accept_trusted';
  static const _themeModeKey = 'theme_mode';

  @override
  Future<AppSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    final defaultName = _defaultDeviceName();
    final downloads = await _defaultDownloadDir();
    final storedTheme = prefs.getString(_themeModeKey);
    return AppSettings(
      deviceName: prefs.getString(_nameKey) ?? defaultName,
      autoAcceptTrusted: prefs.getBool(_autoAcceptKey) ?? false,
      downloadDir: downloads,
      themeMode: _parseThemeMode(storedTheme),
    );
  }

  /// Persists and broadcasts a new [name] for this device.
  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nameKey, trimmed);
    await ref.read(engineRepositoryProvider).setDeviceName(trimmed);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(deviceName: trimmed));
    }
  }

  /// Enables or disables automatic file acceptance for trusted peers.
  Future<void> setAutoAcceptTrusted(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoAcceptKey, enabled);
    await ref.read(engineRepositoryProvider).setAutoAcceptTrusted(enabled);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(autoAcceptTrusted: enabled));
    }
  }

  /// Updates and persists the application [ThemeMode].
  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode.name);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(themeMode: mode));
    }
  }

  static ThemeMode _parseThemeMode(String? raw) {
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  String _defaultDeviceName() {
    try {
      final host = Platform.localHostname;
      if (host.isNotEmpty) return host.split('.').first;
    } catch (_) {}
    return 'Near Share Device';
  }

  Future<String> _defaultDownloadDir() async {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) return '${dl.path}${Platform.pathSeparator}NearShare';
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}${Platform.pathSeparator}NearShare';
  }
}

final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
    );

/// Starts the Rust engine once on boot and returns `EngineStartInfo`.
final engineBootstrapProvider = FutureProvider<EngineStartInfo>((ref) async {
  final repo = ref.watch(engineRepositoryProvider);
  final settings = await ref.watch(appSettingsProvider.future);
  final seed = await IdentitySeedStore().loadOrCreateSeed();
  final supportDir = await getApplicationSupportDirectory();

  final info = await repo.start(
    seed: seed,
    deviceName: settings.deviceName,
    deviceModel: Platform.operatingSystem,
    dataDir: supportDir.path,
    downloadDir: settings.downloadDir,
    // On iOS, native Bonjour shim handles discovery to avoid restricted multicast entitlement.
    enableMdns: !Platform.isIOS,
    autoAcceptTrusted: settings.autoAcceptTrusted,
  );

  final shim = NetworkShim(repo);
  await shim.start(
    deviceId: info.deviceId,
    pubkeyHex: info.pubkeyHex,
    deviceName: settings.deviceName,
    deviceModel: Platform.operatingSystem,
    port: info.port,
  );

  ref.onDispose(() {
    unawaited(shim.stop());
  });
  _log.info('Engine ready: ${info.deviceId} on port ${info.port}');
  return info;
});

/// Aggregated live UI state driven by `EngineRepository.events()`.
class EngineUiState {
  const EngineUiState({
    this.peers = const {},
    this.activeTransfers = const {},
    this.pendingSas,
    this.pendingOffer,
  });

  final Map<String, Peer> peers;
  final Map<String, ActiveTransfer> activeTransfers;
  final SasPrompt? pendingSas;
  final IncomingOffer? pendingOffer;

  List<Peer> get peerList => peers.values.toList(growable: false);
  List<ActiveTransfer> get transferList =>
      activeTransfers.values.toList(growable: false);

  EngineUiState copyWith({
    Map<String, Peer>? peers,
    Map<String, ActiveTransfer>? activeTransfers,
    SasPrompt? Function()? pendingSas,
    IncomingOffer? Function()? pendingOffer,
  }) {
    return EngineUiState(
      peers: peers ?? this.peers,
      activeTransfers: activeTransfers ?? this.activeTransfers,
      pendingSas: pendingSas != null ? pendingSas() : this.pendingSas,
      pendingOffer: pendingOffer != null ? pendingOffer() : this.pendingOffer,
    );
  }
}

class EngineUiNotifier extends Notifier<EngineUiState> {
  StreamSubscription<EngineEvent>? _sub;

  @override
  EngineUiState build() {
    final repo = ref.watch(engineRepositoryProvider);
    final boot = ref.watch(engineBootstrapProvider);
    if (boot.hasValue) {
      _sub?.cancel();
      _sub = repo.events().listen(_onEvent);
      ref.onDispose(() => _sub?.cancel());
      unawaited(_loadInitialPeers(repo));
    }
    return const EngineUiState();
  }

  Future<void> _loadInitialPeers(EngineRepository repo) async {
    final initial = await repo.nearbyPeers();
    if (initial.isEmpty) return;
    final updated = Map<String, Peer>.from(state.peers);
    for (final p in initial) {
      updated[p.id] = p;
    }
    state = state.copyWith(peers: updated);
  }

  void _onEvent(EngineEvent event) {
    switch (event) {
      case PeerFoundEvent(:final peer):
        final next = Map<String, Peer>.from(state.peers)..[peer.id] = peer;
        state = state.copyWith(peers: next);
      case PeerLostEvent(:final peerId):
        final next = Map<String, Peer>.from(state.peers)..remove(peerId);
        state = state.copyWith(peers: next);
      case SasRequiredEvent(:final prompt):
        state = state.copyWith(pendingSas: () => prompt);
      case IncomingOfferEvent(:final offer):
        state = state.copyWith(pendingOffer: () => offer);
      case TransferProgressEvent(
        :final transferId,
        :final bytesDone,
        :final totalBytes,
        :final filesDone,
        :final totalFiles,
        :final speedBps,
      ):
        final next = Map<String, ActiveTransfer>.from(state.activeTransfers);
        final prev = next[transferId];
        final updatedSamples = <double>[
          ...?prev?.speedSamples,
          speedBps.toDouble(),
        ];
        final cappedSamples = updatedSamples.length > 24
            ? updatedSamples.sublist(updatedSamples.length - 24)
            : updatedSamples;
        next[transferId] =
            (prev ??
                    ActiveTransfer(
                      transferId: transferId,
                      peerName: 'Peer',
                      bytesDone: 0,
                      totalBytes: totalBytes,
                      filesDone: 0,
                      totalFiles: totalFiles,
                      speedBps: 0,
                      status: 'in_progress',
                    ))
                .copyWith(
                  bytesDone: bytesDone,
                  totalBytes: totalBytes,
                  filesDone: filesDone,
                  totalFiles: totalFiles,
                  speedBps: speedBps,
                  speedSamples: cappedSamples,
                  status: 'in_progress',
                );
        state = state.copyWith(activeTransfers: next);
      case TransferFinishedEvent(
        :final transferId,
        :final status,
        :final error,
      ):
        final next = Map<String, ActiveTransfer>.from(state.activeTransfers);
        final prev = next[transferId];
        if (prev != null) {
          next[transferId] = prev.copyWith(status: status, error: error);
        }
        state = state.copyWith(activeTransfers: next);
        ref.invalidate(historyProvider);
        ref.invalidate(knownDevicesProvider);
      case PeerPairedEvent():
        ref.invalidate(knownDevicesProvider);
    }
  }

  Future<String> sendFds(Peer peer, List<SharedFdItem> fds) async {
    final repo = ref.read(engineRepositoryProvider);
    final tid = await repo.sendFds(peerId: peer.id, fds: fds);
    final next = Map<String, ActiveTransfer>.from(state.activeTransfers);
    next[tid] = ActiveTransfer(
      transferId: tid,
      peerName: peer.name,
      bytesDone: 0,
      totalBytes: fds.fold<int>(0, (sum, f) => sum + f.size),
      filesDone: 0,
      totalFiles: fds.length,
      speedBps: 0,
      status: 'pending',
    );
    state = state.copyWith(activeTransfers: next);
    return tid;
  }

  Future<String> sendFiles(Peer peer, List<String> paths) async {
    final repo = ref.read(engineRepositoryProvider);
    final tid = await repo.sendFiles(peerId: peer.id, filePaths: paths);
    final next = Map<String, ActiveTransfer>.from(state.activeTransfers);
    next[tid] = ActiveTransfer(
      transferId: tid,
      peerName: peer.name,
      bytesDone: 0,
      totalBytes: 0,
      filesDone: 0,
      totalFiles: paths.length,
      speedBps: 0,
      status: 'pending',
    );
    state = state.copyWith(activeTransfers: next);
    return tid;
  }

  Future<void> confirmSas({required bool matches, required bool trust}) async {
    final prompt = state.pendingSas;
    if (prompt == null) return;
    state = state.copyWith(pendingSas: () => null);
    await ref
        .read(engineRepositoryProvider)
        .confirmSas(
          sessionId: prompt.sessionId,
          matches: matches,
          trust: trust,
        );
    if (trust) {
      ref.invalidate(knownDevicesProvider);
    }
  }

  Future<void> respondOffer({required bool accept}) async {
    final offer = state.pendingOffer;
    if (offer == null) return;
    state = state.copyWith(pendingOffer: () => null);
    if (accept) {
      final next = Map<String, ActiveTransfer>.from(state.activeTransfers);
      next[offer.transferId] = ActiveTransfer(
        transferId: offer.transferId,
        peerName: offer.peerName,
        bytesDone: 0,
        totalBytes: offer.totalBytes,
        filesDone: 0,
        totalFiles: offer.files.length,
        speedBps: 0,
        status: 'in_progress',
      );
      state = state.copyWith(activeTransfers: next);
    }
    await ref
        .read(engineRepositoryProvider)
        .respondOffer(transferId: offer.transferId, accept: accept);
  }

  Future<void> cancelTransfer(String transferId) async {
    await ref.read(engineRepositoryProvider).cancelTransfer(transferId);
  }
}

final engineUiProvider = NotifierProvider<EngineUiNotifier, EngineUiState>(
  EngineUiNotifier.new,
);

/// Persisted transfer history from Rust SQLite.
final historyProvider = FutureProvider<List<TransferRecord>>((ref) async {
  await ref.watch(engineBootstrapProvider.future);
  return ref.watch(engineRepositoryProvider).getHistory(limit: 50);
});

/// Known and trusted devices from Rust SQLite.
final knownDevicesProvider = FutureProvider<List<KnownDevice>>((ref) async {
  await ref.watch(engineBootstrapProvider.future);
  return ref.watch(engineRepositoryProvider).getDevices();
});

/// Pending files shared into Near Share from another app's Share Sheet.
class PendingShareNotifier extends Notifier<List<SharedFdItem>> {
  final _shim = ShareIntentShim();

  @override
  List<SharedFdItem> build() {
    _shim.listen((items) => state = items);
    unawaited(_loadInitial());
    return const [];
  }

  Future<void> _loadInitial() async {
    final initial = await _shim.consumeInitialSharedFds();
    if (initial.isNotEmpty) {
      state = initial;
    }
  }

  void setItems(List<SharedFdItem> items) => state = items;
  void clear() => state = const [];
}

final pendingShareItemsProvider =
    NotifierProvider<PendingShareNotifier, List<SharedFdItem>>(
      PendingShareNotifier.new,
    );

/// Locally staged file paths chosen by the user for rapid multi-peer beaming.
class StagedFilesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  /// Replaces the currently staged file paths.
  void setPaths(List<String> paths) => state = List.unmodifiable(paths);

  /// Clears all staged file paths.
  void clear() => state = const [];
}

/// Provides locally staged file paths on the Nearby workspace.
final stagedFilesProvider = NotifierProvider<StagedFilesNotifier, List<String>>(
  StagedFilesNotifier.new,
);
