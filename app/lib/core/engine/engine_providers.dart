import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/network_shim.dart';
import '../platform/proximity_shim.dart';
import '../platform/save_folder_shim.dart';
import '../platform/share_intent_shim.dart';
import '../platform/system_shim.dart';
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
    required this.saveFolder,
    this.missingFolder,
    this.themeMode = ThemeMode.system,
    this.sounds = true,
    this.stayVisible = false,
  });

  /// Human-readable device name broadcast on the local network.
  final String deviceName;

  /// Whether incoming offers from trusted devices bypass confirmation.
  final bool autoAcceptTrusted;

  /// Where received files are saved.
  final SaveFolder saveFolder;

  /// The name of a chosen folder that cannot be reached, so that [saveFolder]
  /// is the standard one for now.
  final String? missingFolder;

  /// Preferred light, dark, or system appearance mode.
  final ThemeMode themeMode;

  /// Whether alerts make a sound.
  final bool sounds;

  /// Whether the app keeps running in the background so that others can find
  /// it. Android only.
  final bool stayVisible;

  /// Returns a copy with selectively updated fields.
  AppSettings copyWith({
    String? deviceName,
    bool? autoAcceptTrusted,
    ThemeMode? themeMode,
    bool? sounds,
    bool? stayVisible,
  }) {
    return AppSettings(
      deviceName: deviceName ?? this.deviceName,
      autoAcceptTrusted: autoAcceptTrusted ?? this.autoAcceptTrusted,
      saveFolder: saveFolder,
      missingFolder: missingFolder,
      themeMode: themeMode ?? this.themeMode,
      sounds: sounds ?? this.sounds,
      stayVisible: stayVisible ?? this.stayVisible,
    );
  }

  /// Returns a copy that saves received files in [folder].
  AppSettings withSaveFolder(SaveFolder folder) => AppSettings(
    deviceName: deviceName,
    autoAcceptTrusted: autoAcceptTrusted,
    saveFolder: folder,
    themeMode: themeMode,
    sounds: sounds,
    stayVisible: stayVisible,
  );
}

/// Manages persisted [AppSettings] and synchronizes engine preferences.
class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  static const _nameKey = 'device_name';
  static const _autoAcceptKey = 'auto_accept_trusted';
  static const _themeModeKey = 'theme_mode';
  static const _soundsKey = 'sounds';
  static const _stayVisibleKey = 'stay_visible';
  static const _folderKey = 'save_folder';
  static const _folderLabelKey = 'save_folder_label';

  @override
  Future<AppSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    final (folder, missing) = await _loadSaveFolder(prefs);
    final storedTheme = prefs.getString(_themeModeKey);
    return AppSettings(
      deviceName: prefs.getString(_nameKey) ?? await _defaultDeviceName(),
      autoAcceptTrusted: prefs.getBool(_autoAcceptKey) ?? false,
      saveFolder: folder,
      missingFolder: missing,
      themeMode: _parseThemeMode(storedTheme),
      sounds: prefs.getBool(_soundsKey) ?? true,
      stayVisible: prefs.getBool(_stayVisibleKey) ?? false,
    );
  }

  /// Persists and broadcasts a new [name] for this device.
  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nameKey, trimmed);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(deviceName: trimmed));
    }
    await _pushToEngine(() async {
      await ref.read(engineRepositoryProvider).setDeviceName(trimmed);
      await ref.read(networkShimProvider).updateDeviceName(trimmed);
    });
  }

  /// Applies a saved preference to the running engine. If the engine is not
  /// running, the preference is picked up the next time it starts.
  Future<void> _pushToEngine(Future<void> Function() apply) async {
    if (!ref.read(engineBootstrapProvider).hasValue) return;
    try {
      await apply();
    } catch (e) {
      _log.warning('Could not apply setting to the engine: $e');
    }
  }

  /// Enables or disables automatic file acceptance for trusted peers.
  Future<void> setAutoAcceptTrusted(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoAcceptKey, enabled);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(autoAcceptTrusted: enabled));
    }
    await _pushToEngine(
      () => ref.read(engineRepositoryProvider).setAutoAcceptTrusted(enabled),
    );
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

  /// Turns alert sounds on or off.
  Future<void> setSounds(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_soundsKey, enabled);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(sounds: enabled));
    }
  }

  /// Turns staying visible in the background on or off.
  Future<void> setStayVisible(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_stayVisibleKey, enabled);
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(stayVisible: enabled));
    }
  }

  /// The chosen folder, or the standard one with the name of the chosen folder
  /// if that cannot be used now, such as on a removed SD card.
  Future<(SaveFolder, String?)> _loadSaveFolder(SharedPreferences prefs) async {
    final shim = ref.read(saveFolderShimProvider);
    final token = prefs.getString(_folderKey);
    if (token == null) return (await shim.standard(), null);
    final folder = await shim.open(token);
    if (folder == null) {
      return (await shim.standard(), prefs.getString(_folderLabelKey));
    }
    // The system may hand out a new token for the same folder.
    await prefs.setString(_folderKey, folder.token!);
    return (folder, null);
  }

  /// Lets the user pick where received files go. Returns `false` if they
  /// changed their mind. Throws if the folder cannot be used.
  Future<bool> chooseSaveFolder() async {
    final folder = await ref.read(saveFolderShimProvider).choose();
    if (folder == null) return false;
    await _useSaveFolder(folder);
    return true;
  }

  /// Goes back to the standard folder for received files.
  Future<void> resetSaveFolder() async =>
      _useSaveFolder(await ref.read(saveFolderShimProvider).standard());

  Future<void> _useSaveFolder(SaveFolder folder) async {
    // Transfers that are already running keep their folder.
    if (ref.read(engineBootstrapProvider).hasValue) {
      await ref.read(engineRepositoryProvider).setDownloadDir(folder.path);
    }
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_folderKey);
    final token = folder.token;
    if (token == null) {
      await prefs.remove(_folderKey);
      await prefs.remove(_folderLabelKey);
    } else {
      await prefs.setString(_folderKey, token);
      await prefs.setString(_folderLabelKey, folder.label);
    }
    final current = state.value;
    if (current != null) state = AsyncData(current.withSaveFolder(folder));
    if (previous != null && previous != token) {
      await ref.read(saveFolderShimProvider).release(previous);
    }
  }

  static ThemeMode _parseThemeMode(String? raw) {
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<String> _defaultDeviceName() async {
    // The host name is "localhost" on every Android phone.
    final name = await ref.read(systemShimProvider).deviceName();
    if (name != null) return name;
    try {
      final host = Platform.localHostname.split('.').first;
      if (host.isNotEmpty && host != 'localhost') return host;
    } catch (_) {}
    return 'Near Share Device';
  }
}

final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
    );

/// Native discovery bridge, shared so a renamed device can be re-announced.
final networkShimProvider = Provider<NetworkShim>(
  (ref) => NetworkShim(ref.watch(engineRepositoryProvider)),
);

/// Starts the Rust engine once and returns `EngineStartInfo`.
///
/// Settings are read, not watched: restarting the engine because a preference
/// changed would drop every running transfer. `AppSettingsNotifier` pushes
/// changes to the live engine instead. Invalidate this provider to retry.
final engineBootstrapProvider = FutureProvider<EngineStartInfo>((ref) async {
  final repo = ref.watch(engineRepositoryProvider);
  final settings = await ref.read(appSettingsProvider.future);
  final seed = await IdentitySeedStore().loadOrCreateSeed();
  final supportDir = await getApplicationSupportDirectory();

  final shim = ref.read(networkShimProvider);
  await shim.prepare();

  final info = await repo.start(
    seed: seed,
    deviceName: settings.deviceName,
    deviceModel: Platform.operatingSystem,
    dataDir: supportDir.path,
    downloadDir: settings.saveFolder.path,
    // On iOS, native Bonjour shim handles discovery to avoid restricted multicast entitlement.
    enableMdns: !Platform.isIOS,
    autoAcceptTrusted: settings.autoAcceptTrusted,
  );

  // Thermal readings arrive whether or not a Bluetooth scan was ever started.
  ref.read(proximityShimProvider).attachHandlers();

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
  // Files that a closed app did not get to move.
  unawaited(
    _exportReceived(ref).then(
      (_) {},
      onError: (Object e) {
        _log.warning('Could not move received files: $e');
      },
    ),
  );
  _log.info('Engine ready: ${info.deviceId} on port ${info.port}');
  return info;
});

/// Moves received files on to where the user wants them, if they are still in
/// the app's own storage. Returns the name of the folder they could not go to,
/// or `null` if all went well.
Future<String?> _exportReceived(Ref ref) async {
  final shim = ref.read(saveFolderShimProvider);
  if (!shim.exports) return null;
  final folder = (await ref.read(appSettingsProvider.future)).saveFolder;
  final fallback = folder.isStaged ? await shim.standard() : folder;
  return await shim.export(folder, fallback) ? null : folder.label;
}

/// Aggregated live UI state driven by `EngineRepository.events()`.
@immutable
class EngineUiState {
  const EngineUiState({
    this.peers = const {},
    this.activeTransfers = const {},
    this.sasQueue = const [],
    this.offerQueue = const [],
    this.lastPaired,
  });

  final Map<String, Peer> peers;
  final Map<String, ActiveTransfer> activeTransfers;

  /// Security codes waiting for an answer, oldest first.
  final List<SasPrompt> sasQueue;

  /// Incoming offers waiting for an answer, oldest first.
  final List<IncomingOffer> offerQueue;

  /// The most recent pairing event. A new instance is emitted every time.
  final PeerPairedEvent? lastPaired;

  SasPrompt? get pendingSas => sasQueue.firstOrNull;
  IncomingOffer? get pendingOffer => offerQueue.firstOrNull;

  List<Peer> get peerList => peers.values.toList(growable: false);

  /// Transfers of this session, newest first.
  List<ActiveTransfer> get transferList =>
      activeTransfers.values.toList(growable: false).reversed.toList();

  EngineUiState copyWith({
    Map<String, Peer>? peers,
    Map<String, ActiveTransfer>? activeTransfers,
    List<SasPrompt>? sasQueue,
    List<IncomingOffer>? offerQueue,
    PeerPairedEvent? lastPaired,
  }) {
    return EngineUiState(
      peers: peers ?? this.peers,
      activeTransfers: activeTransfers ?? this.activeTransfers,
      sasQueue: sasQueue ?? this.sasQueue,
      offerQueue: offerQueue ?? this.offerQueue,
      lastPaired: lastPaired ?? this.lastPaired,
    );
  }
}

class EngineUiNotifier extends Notifier<EngineUiState> {
  /// Finish events that arrived before `send…` returned the transfer's ID.
  final Map<String, TransferFinishedEvent> _earlyFinishes = {};

  final Set<String> _answeredHere = {};
  final Set<String> _cancelledHere = {};
  final Set<String> _outgoing = {};

  /// What each send of this session was made of, so it can be tried again.
  final Map<String, ({Peer peer, List<StagedFile> files})> _sources = {};

  /// Whether the user answered this offer, so the other device did not
  /// withdraw it.
  bool wasAnsweredHere(String id) => _answeredHere.contains(id);

  /// Whether [resume] can continue this transfer.
  bool canResume(ActiveTransfer t) =>
      t.status == 'failed' && _sources.containsKey(t.transferId);

  /// Whether this device, rather than the other one, cancelled a transfer.
  bool wasCancelledHere(String id) => _cancelledHere.contains(id);

  @override
  EngineUiState build() {
    final repo = ref.watch(engineRepositoryProvider);
    final ready = ref.watch(engineBootstrapProvider.select((b) => b.hasValue));
    _earlyFinishes.clear();
    if (ready) {
      final sub = repo.events().listen(
        _onEvent,
        onError: (Object e) => _log.warning('Engine event stream error: $e'),
      );
      ref.onDispose(sub.cancel);
      unawaited(_loadInitialPeers(repo));
    }
    return const EngineUiState();
  }

  Future<void> _loadInitialPeers(EngineRepository repo) async {
    try {
      final initial = await repo.nearbyPeers();
      if (!ref.mounted || initial.isEmpty) return;
      // Events that arrived meanwhile are newer than this snapshot.
      state = state.copyWith(
        peers: {for (final p in initial) p.id: p, ...state.peers},
      );
    } catch (e) {
      _log.warning('Could not load nearby peers: $e');
    }
  }

  void _putTransfer(ActiveTransfer transfer) {
    state = state.copyWith(
      activeTransfers: {
        ...state.activeTransfers,
        transfer.transferId: transfer,
      },
    );
  }

  void _onEvent(EngineEvent event) {
    switch (event) {
      case PeerFoundEvent(:final peer):
        state = state.copyWith(peers: {...state.peers, peer.id: peer});
      case PeerLostEvent(:final peerId):
        state = state.copyWith(peers: {...state.peers}..remove(peerId));
      case SasRequiredEvent(:final prompt):
        state = state.copyWith(sasQueue: [...state.sasQueue, prompt]);
      case IncomingOfferEvent(:final offer):
        state = state.copyWith(offerQueue: [...state.offerQueue, offer]);
      case TransferStartedEvent():
        _onStarted(event);
      case TransferProgressEvent():
        _onProgress(event);
      case TransferFinishedEvent():
        _onFinished(event);
      case PeerPairedEvent():
        state = state.copyWith(lastPaired: event);
        ref.invalidate(knownDevicesProvider);
    }
  }

  /// Only this, or the user resuming it, brings an ended transfer back to life.
  void _onStarted(TransferStartedEvent event) {
    final id = event.transferId;
    final prev = state.activeTransfers[id];
    if (prev != null && !prev.isTerminal) {
      _putTransfer(prev.copyWith(peerName: event.peerName));
      return;
    }
    _cancelledHere.remove(id);
    final transfer = prev ?? ActiveTransfer.unknown(id);
    _putTransfer(
      transfer
          .copyWith(peerName: event.peerName, isSend: event.isSend)
          .restarted(),
    );
  }

  void _onProgress(TransferProgressEvent event) {
    final prev = state.activeTransfers[event.transferId];
    // A late tick must not bring a finished transfer back to life.
    if (prev != null && (prev.isTerminal || prev.isSaving)) return;
    final samples = [...?prev?.speedSamples, event.speedBps.toDouble()];
    final base = prev ?? ActiveTransfer.unknown(event.transferId);
    _putTransfer(
      base.copyWith(
        bytesDone: event.bytesDone,
        totalBytes: event.totalBytes,
        filesDone: event.filesDone,
        totalFiles: event.totalFiles,
        speedBps: event.speedBps,
        speedSamples: samples.length > 40
            ? samples.sublist(samples.length - 40)
            : samples,
        status: 'in_progress',
      ),
    );
  }

  void _onFinished(TransferFinishedEvent event) {
    final id = event.transferId;
    // The peer may have given up while we were still being asked.
    state = state.copyWith(
      sasQueue: [
        for (final p in state.sasQueue)
          if (p.sessionId != id) p,
      ],
      offerQueue: [
        for (final o in state.offerQueue)
          if (o.transferId != id) o,
      ],
    );
    if (event.status == 'completed' &&
        !_outgoing.contains(id) &&
        ref.read(saveFolderShimProvider).exports) {
      unawaited(_saveThenEnd(event));
    } else {
      _end(event);
    }
  }

  /// A received file counts as done once it is where the user wants it.
  Future<void> _saveThenEnd(TransferFinishedEvent event) async {
    final prev = state.activeTransfers[event.transferId];
    if (prev != null) {
      _putTransfer(
        prev.copyWith(
          status: ActiveTransfer.saving,
          bytesDone: prev.totalBytes,
          filesDone: prev.totalFiles,
          speedBps: 0,
        ),
      );
    }
    String? problem;
    try {
      final missed = await _exportReceived(ref);
      if (missed != null) {
        problem = 'Could not save to "$missed", so look in Downloads.';
      }
    } catch (e) {
      _log.warning('Could not move received files: $e');
      problem =
          'Received, but could not be saved to your folder. Near Share tries '
          'again the next time it starts.';
    }
    if (!ref.mounted) return;
    _end(
      TransferFinishedEvent(
        transferId: event.transferId,
        status: event.status,
        error: problem,
      ),
    );
  }

  void _end(TransferFinishedEvent event) {
    final id = event.transferId;
    final prev = state.activeTransfers[id];
    if (prev != null) {
      _putTransfer(prev.copyWith(status: event.status, error: event.error));
      if (event.status != 'failed') _sources.remove(id);
    } else {
      _earlyFinishes[id] = event;
    }
    ref
      ..invalidate(historyProvider)
      ..invalidate(knownDevicesProvider);
  }

  /// Registers an outgoing transfer, keeping anything the engine already
  /// reported about it while the call to start it was still in flight.
  void _registerOutgoing(
    String id,
    Peer peer, {
    required int files,
    required int bytes,
  }) {
    _outgoing.add(id);
    final early = _earlyFinishes.remove(id);
    final existing =
        state.activeTransfers[id] ?? ActiveTransfer.unknown(id).restarted();
    final transfer = existing.copyWith(
      peerName: peer.name,
      isSend: true,
      totalBytes: math.max(existing.totalBytes, bytes),
      totalFiles: math.max(existing.totalFiles, files),
    );
    _putTransfer(
      early == null
          ? transfer
          : transfer.copyWith(status: early.status, error: early.error),
    );
  }

  /// Sends files the user picked. They stay staged for other peers.
  Future<String> sendStaged(Peer peer, List<StagedFile> files) =>
      _send(peer, files);

  Future<String> sendFiles(Peer peer, List<String> paths) =>
      _send(peer, [for (final p in paths) StagedFile.path(p)]);

  /// Continues a failed send where it stopped. See [canResume].
  Future<void> resume(String transferId) async {
    final failed = state.activeTransfers[transferId];
    final source = _sources[transferId];
    if (failed == null || source == null || !canResume(failed)) return;
    _putTransfer(failed.restarted());
    try {
      await _send(source.peer, source.files, resumeId: transferId);
    } catch (e) {
      _failLocally(transferId, '$e');
    }
  }

  Future<String> _send(
    Peer peer,
    List<StagedFile> files, {
    String? resumeId,
  }) async {
    final repo = ref.read(engineRepositoryProvider);
    final locations = [for (final f in files) f.location];
    final String id;
    var count = files.length;
    var bytes = 0;
    if (files.any((f) => f.isContentUri)) {
      final shim = ref.read(shareIntentShimProvider);
      final fds = await shim.openFiles(locations);
      count = fds.length;
      bytes = fds.fold<int>(0, (sum, f) => sum + f.size);
      try {
        id = await repo.sendFds(peerId: peer.id, fds: fds, resumeId: resumeId);
      } catch (_) {
        // The engine only takes over the descriptors once a transfer starts.
        await shim.closeFds(fds);
        rethrow;
      }
    } else {
      id = await repo.sendFiles(
        peerId: peer.id,
        filePaths: locations,
        resumeId: resumeId,
      );
    }
    _sources[id] = (peer: peer, files: files);
    _registerOutgoing(id, peer, files: count, bytes: bytes);
    return id;
  }

  /// Answers one specific security prompt.
  Future<void> confirmSas(
    String sessionId, {
    required bool matches,
    required bool trust,
  }) async {
    if (!state.sasQueue.any((p) => p.sessionId == sessionId)) return;
    state = state.copyWith(
      sasQueue: [
        for (final p in state.sasQueue)
          if (p.sessionId != sessionId) p,
      ],
    );
    try {
      await ref
          .read(engineRepositoryProvider)
          .confirmSas(sessionId: sessionId, matches: matches, trust: trust);
    } catch (e) {
      _log.warning('Security prompt is no longer active: $e');
    }
    if (trust) ref.invalidate(knownDevicesProvider);
  }

  /// Accepts or declines one specific offer.
  Future<void> respondOffer(String transferId, {required bool accept}) async {
    final offer = state.offerQueue
        .where((o) => o.transferId == transferId)
        .firstOrNull;
    if (offer == null) return;
    _answeredHere.add(transferId);
    state = state.copyWith(
      offerQueue: [
        for (final o in state.offerQueue)
          if (o.transferId != transferId) o,
      ],
    );
    if (accept) {
      _putTransfer(
        ActiveTransfer(
          transferId: offer.transferId,
          peerName: offer.peerName,
          isSend: false,
          bytesDone: 0,
          totalBytes: offer.totalBytes,
          filesDone: 0,
          totalFiles: offer.files.length,
          speedBps: 0,
          status: 'in_progress',
        ),
      );
    }
    try {
      await ref
          .read(engineRepositoryProvider)
          .respondOffer(transferId: transferId, accept: accept);
    } catch (e) {
      _failLocally(transferId, 'The sender is no longer connected.');
      _log.warning('Could not respond to offer: $e');
    }
  }

  Future<void> cancelTransfer(String transferId) async {
    _cancelledHere.add(transferId);
    try {
      await ref.read(engineRepositoryProvider).cancelTransfer(transferId);
    } catch (e) {
      // The engine no longer knows this transfer, so nothing else will end it.
      _failLocally(transferId, 'This transfer had already stopped.');
    }
  }

  void _failLocally(String transferId, String message) {
    final current = state.activeTransfers[transferId];
    if (current == null || current.isTerminal || current.isSaving) return;
    _putTransfer(current.copyWith(status: 'failed', error: message));
  }

  /// Removes finished transfers from this session's list. History keeps them.
  void clearFinished() {
    _sources.removeWhere(
      (id, _) => state.activeTransfers[id]?.isTerminal ?? true,
    );
    state = state.copyWith(
      activeTransfers: {
        for (final e in state.activeTransfers.entries)
          if (!e.value.isTerminal) e.key: e.value,
      },
    );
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

/// Files shared into Near Share from another app, waiting for a device.
class PendingShareNotifier extends Notifier<List<StagedFile>> {
  @override
  List<StagedFile> build() {
    ref.watch(shareIntentShimProvider).listen((files) {
      if (ref.mounted) state = files;
    });
    return const [];
  }

  void clear() => state = const [];
}

final pendingShareItemsProvider =
    NotifierProvider<PendingShareNotifier, List<StagedFile>>(
      PendingShareNotifier.new,
    );

/// Files and folders chosen by the user, kept so they can go to several peers.
class StagedFilesNotifier extends Notifier<List<StagedFile>> {
  @override
  List<StagedFile> build() => const [];

  /// Adds [files], skipping any that are already staged.
  void add(List<StagedFile> files) =>
      state = List.unmodifiable({...state, ...files});

  /// Removes a single staged file.
  void remove(StagedFile file) =>
      state = List.unmodifiable(state.where((f) => f != file));

  /// Clears all staged files.
  void clear() => state = const [];
}

/// Provides locally staged files on the Nearby workspace.
final stagedFilesProvider =
    NotifierProvider<StagedFilesNotifier, List<StagedFile>>(
      StagedFilesNotifier.new,
    );

/// What the app is doing with the user's files before a transfer starts.
enum FileWork { none, adding, preparing }

/// Lets one file task run at a time, so taps during it cannot start another.
class FileWorkNotifier extends Notifier<FileWork> {
  @override
  FileWork build() => FileWork.none;

  /// Runs [task], or does nothing if another one is still running.
  Future<void> run(FileWork work, Future<void> Function() task) async {
    if (state != FileWork.none) return;
    state = work;
    try {
      await task();
    } finally {
      if (ref.mounted) state = FileWork.none;
    }
  }

  /// Moves the running task on to its next step.
  void advance(FileWork work) => state = work;
}

final fileWorkProvider = NotifierProvider<FileWorkNotifier, FileWork>(
  FileWorkNotifier.new,
);
