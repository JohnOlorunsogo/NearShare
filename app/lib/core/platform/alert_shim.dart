import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// The app's alert sounds. Each name matches a file in `assets/sounds` and, on
/// Android, in `res/raw`.
enum AlertSound { incoming, complete, failed }

/// What the user did with a notification.
enum AlertAction { open, accept, decline, cancel, stopVisible }

typedef AlertActionHandler = void Function(AlertAction action, String id);

const _portName = 'near_share_alert_actions';

/// Runs in its own isolate when a notification button is pressed without
/// opening the app, so it passes the press on to the app's main isolate.
@pragma('vm:entry-point')
void _onBackgroundResponse(NotificationResponse response) {
  IsolateNameServer.lookupPortByName(_portName)
      ?.send([response.actionId, response.payload]);
}

/// Shows system notifications and plays sounds. Alerts are never worth
/// breaking a transfer for, so failures are only logged.
class AlertShim {
  static const _serviceId = 1;
  static const _minServiceTime = Duration(seconds: 3);

  final _log = Logger('AlertShim');
  final _plugin = FlutterLocalNotificationsPlugin();
  final _ids = <String, int>{};
  AudioPlayer? _player;
  AlertActionHandler? _onAction;
  ReceivePort? _port;
  DateTime? _serviceSince;
  bool _progressWanted = false;
  bool _progressShown = false;

  /// The name to stay visible under, or null to only run during transfers.
  String? _visibleAs;
  Timer? _stopTimer;
  Future<void>? _ready;

  AndroidFlutterLocalNotificationsPlugin? get _android => Platform.isAndroid
      ? _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
      : null;

  /// Prepares notifications and asks for permission to show them.
  Future<void> start(AlertActionHandler onAction) async {
    _onAction = onAction;
    if (_ready != null) return;
    // The question can stay open for long, so nothing waits for its answer.
    await (_ready = _guard(_start));
    await _guard(_askPermission);
  }

  Future<void> _start() async {
    final port = _port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((message) {
      final [actionId, payload] = message as List;
      _dispatch(actionId as String?, payload as String?);
    });

    final darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestSoundPermission: false,
      requestBadgePermission: false,
      notificationCategories: [
        DarwinNotificationCategory(
          'offer',
          actions: [
            DarwinNotificationAction.plain('accept', 'Accept'),
            DarwinNotificationAction.plain('decline', 'Decline'),
          ],
        ),
      ],
    );
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_notification'),
        iOS: darwin,
        macOS: darwin,
        linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
        windows: const WindowsInitializationSettings(
          appName: 'Near Share',
          appUserModelId: 'dev.nearshare.NearShare',
          guid: '5b0c3f0e-6a5e-4c55-9d0e-2f6f3f1f7a41',
        ),
      ),
      onDidReceiveNotificationResponse: (r) => _dispatch(r.actionId, r.payload),
      onDidReceiveBackgroundNotificationResponse: _onBackgroundResponse,
    );
    // Whatever an earlier run left behind can no longer be answered.
    await _plugin.cancelAll();

    if (Platform.isIOS || Platform.isMacOS) await _installDarwinSounds();
  }

  Future<void> _askPermission() async {
    await _android?.requestNotificationsPermission();
    if (Platform.isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    } else if (Platform.isMacOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    }
  }

  /// Apple systems look for notification sounds in the app's Library folder.
  Future<void> _installDarwinSounds() async {
    final library = await getLibraryDirectory();
    final folder = Directory('${library.path}/Sounds');
    await folder.create(recursive: true);
    for (final sound in AlertSound.values) {
      final data = await rootBundle.load('assets/sounds/${sound.name}.wav');
      await File('${folder.path}/${sound.name}.wav')
          .writeAsBytes(Uint8List.sublistView(data));
    }
  }

  /// Payloads and Windows buttons read `action|id`. Elsewhere a button only
  /// has its action, and the ID comes from the payload.
  void _dispatch(String? actionId, String? payload) {
    final id = payload?.split('|').last ?? '';
    final [name, target] = actionId != null && !actionId.contains('|')
        ? [actionId, id]
        : (actionId ?? payload ?? 'open|').split('|');
    final action = AlertAction.values.asNameMap()[name] ?? AlertAction.open;
    _onAction?.call(action, target);
  }

  /// Shows or replaces the notification about [id].
  Future<void> show({
    required String id,
    required String title,
    required String body,
    required AlertSound sound,
    bool silent = false,
    bool isOffer = false,
  }) => _guard(() async {
    await _ready;
    final (channel, channelName) = switch (sound) {
      AlertSound.incoming => ('requests', 'Incoming files'),
      AlertSound.complete => ('finished', 'Finished transfers'),
      AlertSound.failed => ('problems', 'Failed transfers'),
    };
    final urgent = sound == AlertSound.incoming;
    final darwin = DarwinNotificationDetails(
      categoryIdentifier: isOffer ? 'offer' : null,
      presentSound: !silent,
      sound: silent ? null : '${sound.name}.wav',
    );
    await _plugin.show(
      id: _ids.putIfAbsent(id, () => _ids.length + 2),
      title: title,
      body: body,
      payload: 'open|$id',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          channelName,
          importance: urgent ? Importance.high : Importance.defaultImportance,
          priority: urgent ? Priority.high : Priority.defaultPriority,
          sound: RawResourceAndroidNotificationSound(sound.name),
          silent: silent,
          styleInformation: BigTextStyleInformation(body),
          actions: [
            if (isOffer) ...const [
              AndroidNotificationAction('accept', 'Accept'),
              AndroidNotificationAction('decline', 'Decline'),
            ],
          ],
        ),
        iOS: darwin,
        macOS: darwin,
        linux: LinuxNotificationDetails(
          suppressSound: silent,
          actions: [
            if (isOffer) ...const [
              LinuxNotificationAction(key: 'accept', label: 'Accept'),
              LinuxNotificationAction(key: 'decline', label: 'Decline'),
            ],
          ],
        ),
        windows: WindowsNotificationDetails(
          audio: silent ? WindowsNotificationAudio.silent() : null,
          actions: [
            if (isOffer) ...[
              WindowsAction(content: 'Accept', arguments: 'accept|$id'),
              WindowsAction(content: 'Decline', arguments: 'decline|$id'),
            ],
          ],
        ),
      ),
    );
  });

  Future<void> dismiss(String id) => _guard(() async {
    final number = _ids[id];
    if (number != null) await _plugin.cancel(id: number);
  });

  /// Shows progress and, on Android, keeps the app running while files move.
  /// Other systems have no progress notification. [percent] is null while the
  /// total is unknown. [cancelId] adds a button to cancel that transfer.
  Future<void> showProgress({
    required String title,
    required String body,
    required int? percent,
    String? cancelId,
  }) => _guard(() async {
    final android = _android;
    if (android == null) return;
    _progressWanted = true;
    await _ready;
    if (!_progressWanted) return;
    _progressShown = true;
    final details = AndroidNotificationDetails(
      'progress',
      'Transfers in progress',
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      ongoing: true,
      autoCancel: false,
      showWhen: false,
      category: AndroidNotificationCategory.progress,
      showProgress: true,
      maxProgress: 100,
      progress: percent ?? 0,
      indeterminate: percent == null,
      actions: [
        if (cancelId != null)
          const AndroidNotificationAction(
            'cancel',
            'Cancel',
            cancelNotification: false,
          ),
      ],
    );
    final payload = 'open|${cancelId ?? ''}';
    if (await _startService(title, body, details, payload)) return;
    // Either the service runs already and this replaces its notification, or
    // Android refused it, and a plain notification still shows the progress.
    await android.show(
      id: _serviceId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: payload,
    );
  });

  /// Ends the progress notification, going back to the one for staying visible
  /// if that is on.
  void hideProgress() {
    _progressWanted = false;
    if (!_progressShown) return;
    _progressShown = false;
    unawaited(_visibleAs == null ? _stopService() : _showVisible());
  }

  /// Keeps the app running in the background so that it can be found as
  /// [name], or stops doing so if [name] is null. Android only allows starting
  /// this while the app is on screen, so call it again when the app returns.
  Future<void> setStayVisible(String? name) async {
    if (_android == null) return;
    final changed = name != _visibleAs;
    _visibleAs = name;
    // The progress notification already keeps the app running.
    if (_progressWanted || _progressShown) return;
    if (name == null) {
      if (changed) await _stopService();
    } else if (changed || _serviceSince == null) {
      await _showVisible();
    }
  }

  Future<void> _showVisible() => _guard(() async {
    await _ready;
    final name = _visibleAs;
    final android = _android;
    if (name == null || android == null || _progressWanted) return;
    const title = 'Visible to nearby devices';
    final body = 'Others can send you files as $name.';
    const details = AndroidNotificationDetails(
      'visible',
      'Visible in the background',
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      ongoing: true,
      autoCancel: false,
      showWhen: false,
      category: AndroidNotificationCategory.service,
      actions: [
        AndroidNotificationAction(
          'stopVisible',
          'Turn off',
          cancelNotification: false,
        ),
      ],
    );
    if (await _startService(title, body, details, 'open|')) return;
    if (_serviceSince == null) {
      // Refused. Claiming to be visible would be wrong without the service.
      await _plugin.cancel(id: _serviceId);
      return;
    }
    await android.show(
      id: _serviceId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: 'open|',
    );
  });

  /// Starts the service that keeps the app running. Returns false if it was
  /// running already or Android refused.
  Future<bool> _startService(
    String title,
    String body,
    AndroidNotificationDetails details,
    String payload,
  ) async {
    _stopTimer?.cancel();
    _stopTimer = null;
    if (_serviceSince != null) return false;
    _serviceSince = DateTime.now();
    try {
      await _android!.startForegroundService(
        id: _serviceId,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
        // Sticky services restart without the details they need, and crash.
        startType: AndroidServiceStartType.startNotSticky,
        foregroundServiceTypes: {
          AndroidServiceForegroundType.foregroundServiceTypeConnectedDevice,
        },
      );
      return true;
    } on PlatformException catch (e) {
      _serviceSince = null;
      _log.info('No foreground service: ${e.message}');
      return false;
    }
  }

  /// Stops the service and removes its notification. Android crashes an app
  /// that stops a service before it is fully up, so this may wait a little.
  Future<void> _stopService() async {
    if (_stopTimer != null) return;
    final since = _serviceSince;
    if (since == null) return _guard(() => _plugin.cancel(id: _serviceId));
    final left = _minServiceTime - DateTime.now().difference(since);
    _stopTimer = Timer(left.isNegative ? Duration.zero : left, () {
      _stopTimer = null;
      _serviceSince = null;
      unawaited(
        _guard(() async {
          await _android?.stopForegroundService();
          await _plugin.cancel(id: _serviceId);
        }),
      );
    });
  }

  /// Plays [sound] inside the app. Stays quiet when the phone is on silent and
  /// does not interrupt music.
  Future<void> play(AlertSound sound) => _guard(() async {
    var player = _player;
    if (player == null) {
      player = _player = AudioPlayer();
      if (Platform.isAndroid || Platform.isIOS) {
        await player.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.notificationEvent,
              audioFocus: AndroidAudioFocus.none,
            ),
            iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
          ),
        );
      }
    }
    await player.stop();
    await player.play(AssetSource('sounds/${sound.name}.wav'));
  });

  void dispose() {
    _stopTimer?.cancel();
    _port?.close();
    unawaited(_player?.dispose());
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _log.warning('Alert failed: $e');
    }
  }
}

final alertShimProvider = Provider<AlertShim>((ref) {
  final shim = AlertShim();
  ref.onDispose(shim.dispose);
  return shim;
});
