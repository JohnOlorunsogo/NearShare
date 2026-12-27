// Renders the screenshots in docs/screenshots from the real app with sample
// data. Run it with scripts/export_screenshots.sh. Needs macOS for its fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:near_share/core/engine/engine_models.dart';
import 'package:near_share/core/engine/engine_providers.dart';
import 'package:near_share/core/engine/fake_engine_repository.dart';
import 'package:near_share/core/platform/alert_shim.dart';
import 'package:near_share/core/platform/save_folder_shim.dart';
import 'package:near_share/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mb = 1024 * 1024;

Peer _peer(String name, String model, {bool trusted = false}) => Peer(
  id: name,
  pubkeyHex: 'aa',
  name: name,
  model: model,
  addrs: const ['192.168.1.20:52188'],
  trusted: trusted,
);

final _peers = [
  _peer('Pixel 9 Pro', 'android', trusted: true),
  _peer('Studio Mac', 'macos'),
  _peer("Ada's iPhone", 'ios'),
];

TransferRecord _record(
  String peer,
  Map<String, int> files, {
  required DateTime at,
  bool sent = true,
  String status = 'completed',
}) => TransferRecord(
  id: '$peer-$at',
  peerId: peer,
  peerName: peer,
  direction: sent ? 'send' : 'receive',
  status: status,
  createdAtEpochSec: at.millisecondsSinceEpoch ~/ 1000,
  totalBytes: files.values.fold(0, (a, b) => a + b),
  files: [
    for (final (i, MapEntry(key: name, value: size)) in files.entries.indexed)
      TransferFile(
        transferId: '$peer-$at',
        fileId: i,
        name: name,
        size: size,
        path: '/tmp/$name',
        bytesDone: status == 'completed' ? size : 0,
        status: status,
      ),
  ],
);

List<TransferRecord> _history() {
  final now = DateTime.now();
  DateTime day(int ago, int hour, int minute) =>
      DateTime(now.year, now.month, now.day - ago, hour, minute);
  return [
    _record(
      'Studio Mac',
      {'Holiday.mov': 700 * _mb, 'Notes.pdf': 4 * _mb},
      at: day(1, 14, 24),
      sent: false,
    ),
    _record('Pixel 9 Pro', {'Contract.pdf': 2 * _mb}, at: day(2, 13, 34)),
    _record(
      "Ada's iPhone",
      {'Archive.zip': 90 * _mb},
      at: day(6, 7, 1),
      status: 'failed',
    ),
  ];
}

class _Settings extends AppSettingsNotifier {
  _Settings(this.theme, this.name);

  final ThemeMode theme;
  final String name;

  @override
  Future<AppSettings> build() async => AppSettings(
    deviceName: name,
    autoAcceptTrusted: false,
    saveFolder: const SaveFolder(label: 'Downloads', path: '/downloads'),
    themeMode: theme,
  );
}

class _Folders extends SaveFolderShim {
  @override
  Future<SaveFolder> standard() async =>
      const SaveFolder(label: 'Downloads', path: '/downloads');
}

class _Alerts extends AlertShim {
  @override
  Future<void> setStayVisible(String? name) async {}
  @override
  Future<void> start(AlertActionHandler onAction) async {}
  @override
  Future<void> show({
    required String id,
    required String title,
    required String body,
    required AlertSound sound,
    bool silent = false,
    bool isOffer = false,
  }) async {}
  @override
  Future<void> dismiss(String id) async {}
  @override
  Future<void> showProgress({
    required String title,
    required String body,
    required int? percent,
    String? cancelId,
  }) async {}
  @override
  void hideProgress() {}
  @override
  Future<void> play(AlertSound sound) async {}
}

/// Tests draw every letter as a box unless real fonts are loaded.
Future<void> _loadFonts() async {
  final bundled = json.decode(await rootBundle.loadString('FontManifest.json'));
  for (final family in bundled as List) {
    final loader = FontLoader(family['family'] as String);
    for (final font in family['fonts'] as List) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  Future<void> system(String file, List<String> families) async {
    final data = File('/System/Library/Fonts/$file').readAsBytesSync();
    for (final family in families) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(data)));
      await loader.load();
    }
  }

  await system('SFNS.ttf', [
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.AppleSystemUIFont',
  ]);
  await system('SFNSMono.ttf', ['SF Mono']);
}

void main() {
  final out = Platform.environment['SCREENSHOT_DIR'];
  if (out == null) throw StateError('Run scripts/export_screenshots.sh');

  const phone = Size(390, 844);
  const desktop = Size(1280, 800);

  /// Lets images and shaders load, which needs real time.
  Future<void> run(WidgetTester tester, int milliseconds) async {
    for (var t = 0; t < milliseconds; t += 50) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  void shot(
    String name, {
    required Size size,
    ThemeMode theme = ThemeMode.dark,
    String? tab,
    void Function(FakeEngineRepository engine)? then,
    int settle = 1500,
  }) {
    testWidgets(name, (tester) async {
      await tester.runAsync(_loadFonts);
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      final isPhone = size == phone;
      debugDefaultTargetPlatformOverride = isPhone
          ? TargetPlatform.iOS
          : TargetPlatform.macOS;
      debugDisableShadows = false;
      tester.view
        ..physicalSize = size * 2
        ..devicePixelRatio = 2;
      if (isPhone) {
        tester.view.padding = const FakeViewPadding(top: 94, bottom: 68);
      }
      addTearDown(tester.view.reset);

      final engine = FakeEngineRepository(
        initialPeers: _peers,
        initialHistory: _history(),
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [
              engineRepositoryProvider.overrideWithValue(engine),
              alertShimProvider.overrideWithValue(_Alerts()),
              saveFolderShimProvider.overrideWithValue(_Folders()),
              engineBootstrapProvider.overrideWith(
                (ref) async => const EngineStartInfo(
                  deviceId: 'local',
                  pubkeyHex: 'aa',
                  port: 52188,
                ),
              ),
              appSettingsProvider.overrideWith(
                () => _Settings(theme, isPhone ? "Sam's phone" : 'MacBook Pro'),
              ),
            ],
            child: const NearShareApp(),
          ),
        ),
      );
      await run(tester, 500);
      if (tab != null) await tester.tap(find.text(tab).last);
      await run(tester, 300);
      then?.call(engine);
      await run(tester, settle);

      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = true;
    });
  }

  void receive(FakeEngineRepository engine) {
    engine.emit(
      const TransferStartedEvent(
        transferId: 't',
        peerName: 'Studio Mac',
        isSend: false,
      ),
    );
    const speeds = [26, 30, 34, 36, 35, 32, 29, 28, 30, 33, 35, 36, 34];
    for (final (i, speed) in speeds.indexed) {
      engine.emit(
        TransferProgressEvent(
          transferId: 't',
          bytesDone: (440 * (i + 1) ~/ speeds.length) * _mb,
          totalBytes: 704 * _mb,
          filesDone: 0,
          totalFiles: 2,
          speedBps: speed * _mb,
        ),
      );
    }
  }

  // The beam has just passed the first device at this point.
  const sweep = 2000;
  shot('phone_nearby', size: phone, settle: sweep);
  shot('desktop_nearby_dark', size: desktop, settle: sweep);
  shot(
    'desktop_nearby_light',
    size: desktop,
    theme: ThemeMode.light,
    settle: sweep,
  );
  shot(
    'phone_pair_code',
    size: phone,
    then: (engine) => engine.emit(
      const SasRequiredEvent(
        SasPrompt(
          sessionId: 's',
          peerId: 'Pixel 9 Pro',
          peerName: 'Pixel 9 Pro',
          sasCode: '482 910',
          isInitiator: true,
        ),
      ),
    ),
  );
  shot('phone_transfer', size: phone, tab: 'Transfers', then: receive);
  shot(
    'phone_history',
    size: phone,
    theme: ThemeMode.light,
    tab: 'History',
    then: receive,
  );
}
