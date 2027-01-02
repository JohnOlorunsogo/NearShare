import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:near_share/core/engine/engine_models.dart';
import 'package:near_share/core/engine/engine_providers.dart';
import 'package:near_share/core/platform/save_folder_shim.dart';
import 'package:near_share/core/engine/fake_engine_repository.dart';
import 'package:near_share/core/platform/alert_shim.dart';
import 'package:near_share/core/platform/direct_link_shim.dart';
import 'package:near_share/core/platform/proximity_shim.dart';
import 'package:near_share/core/ui/app_components.dart';
import 'package:near_share/core/ui/app_icons.dart';
import 'package:near_share/core/ui/app_layout.dart';
import 'package:near_share/core/ui/app_motion.dart';
import 'package:near_share/core/ui/radar_link.dart';
import 'package:near_share/core/ui/radar_scope.dart';
import 'package:near_share/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pixel = Peer(
  id: 'peer1',
  pubkeyHex: 'bb',
  name: 'Pixel 9 Pro',
  model: 'android',
  addrs: ['192.168.1.20:52188'],
  trusted: true,
);
const _studio = Peer(
  id: 'peer2',
  pubkeyHex: 'cc',
  name: 'Studio Mac',
  model: 'macos',
  addrs: ['192.168.1.21:52188'],
  trusted: false,
);

const _record = TransferRecord(
  id: 'hist-1',
  peerId: 'peer-1',
  peerName: 'Studio Mac',
  direction: 'receive',
  status: 'completed',
  createdAtEpochSec: 1700000000,
  totalBytes: 6 * 1024 * 1024,
  files: [
    TransferFile(
      transferId: 'hist-1',
      fileId: 0,
      name: 'clip.mp4',
      size: 5 * 1024 * 1024,
      path: '/tmp/clip.mp4',
      bytesDone: 5 * 1024 * 1024,
      status: 'completed',
    ),
    TransferFile(
      transferId: 'hist-1',
      fileId: 1,
      name: 'notes.pdf',
      size: 1024 * 1024,
      path: '/tmp/notes.pdf',
      bytesDone: 1024 * 1024,
      status: 'completed',
    ),
  ],
);

const _knownStudio = KnownDevice(
  id: 'abcdef123456',
  pubkeyHex: 'cc99aa11bb223344556677889900ff11',
  name: 'Studio Mac',
  model: 'macos',
  trusted: true,
  lastSeenEpochSec: 1700000000,
);

SasRequiredEvent _sas(String id, String peer) => SasRequiredEvent(
  SasPrompt(
    sessionId: id,
    peerId: 'id-$peer',
    peerName: peer,
    sasCode: '482 910',
    isInitiator: true,
  ),
);

IncomingOfferEvent _offer(String id, String peer) => IncomingOfferEvent(
  IncomingOffer(
    transferId: id,
    peerId: 'id-$peer',
    peerName: peer,
    files: const [FileOfferItem(id: 0, name: 'slides.pdf', size: 2 << 20)],
    totalBytes: 2 << 20,
    peerTrusted: true,
  ),
);

TransferProgressEvent _progress(String id, {int done = 1 << 20}) =>
    TransferProgressEvent(
      transferId: id,
      bytesDone: done,
      totalBytes: 2 << 20,
      filesDone: 0,
      totalFiles: 1,
      speedBps: 256 << 10,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'device_name': 'MacBook Test',
      'auto_accept_trusted': false,
    });
  });

  Widget app(
    FakeEngineRepository fake, {
    DirectLinkShim? directLink,
    ProximityShim? proximity,
    ThemeMode theme = ThemeMode.light,
    FutureOr<EngineStartInfo> Function(Ref ref)? bootstrap,
    _FakeAlerts? alerts,
    _FakeFolders? folders,
  }) {
    return ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        engineRepositoryProvider.overrideWithValue(fake),
        alertShimProvider.overrideWithValue(alerts ?? _FakeAlerts()),
        saveFolderShimProvider.overrideWithValue(folders ?? _FakeFolders()),
        if (directLink != null)
          directLinkShimProvider.overrideWithValue(directLink),
        if (proximity != null)
          proximityShimProvider.overrideWithValue(proximity),
        engineBootstrapProvider.overrideWith(
          bootstrap ??
              (ref) async => const EngineStartInfo(
                deviceId: 'localdevice1234',
                pubkeyHex: 'aa11bb22cc33dd44ee55ff6677889900',
                port: 52188,
              ),
        ),
        appSettingsProvider.overrideWith(() => _FakeSettings(theme)),
      ],
      child: const NearShareApp(),
    );
  }

  Future<void> start(WidgetTester tester, Widget widget, {Size? size}) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(widget);
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(NearShareApp)));

  const phone = Size(390, 844);
  const desktop = Size(1280, 840);

  group('Assets', () {
    testWidgets('animations parse', (tester) async {
      for (final path in const [
        AppAssets.animTransferBeam,
        AppAssets.animShieldLock,
        AppAssets.animHotspotBeacon,
      ]) {
        final data = await rootBundle.load(path);
        final composition = await LottieComposition.fromByteData(data);
        expect(composition.duration.inMilliseconds, greaterThan(0));
        expect(composition.warnings, isEmpty, reason: path);
      }
    });

    testWidgets('drawings use palette keys the theme can replace', (
      tester,
    ) async {
      for (final path in [
        AppAssets.illustRadar,
        AppAssets.illustTransfer,
        AppAssets.illustHistory,
        AppAssets.illustVault,
        AppAssets.badgeBlake3,
        AppAssets.badgeQuic,
        AppAssets.badgeMesh,
        for (final m in ['ios', 'ipad', 'android', 'macos', 'windows', 'linux'])
          AppAssets.deviceSvgForModel(m),
        for (final f in ['a.png', 'a.mp4', 'a.mp3', 'a.zip', 'a.dart', 'a.pdf'])
          AppAssets.fileSvgForName(f),
      ]) {
        final raw = await rootBundle.loadString(path);
        final colors = RegExp('#[0-9A-Fa-f]{6}')
            .allMatches(raw)
            .map((m) => m[0])
            .toSet();
        expect(colors, isNotEmpty, reason: path);
        expect(
          const {'#4FB3FF', '#FF9A62', '#DCE9F2', '#16293A', '#6FE3A5'},
          containsAll(colors),
          reason: path,
        );
      }
    });

    test('a Darwin device gets the Mac icon, not the Windows one', () {
      expect(AppAssets.deviceSvgForModel('darwin'), contains('device_mac'));
      expect(AppAssets.deviceSvgForModel('ipados'), contains('device_ipad'));
      expect(AppAssets.deviceSvgForModel('Win32'), contains('device_windows'));
    });
  });

  group('Layout', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final (name, size) in [('phone', phone), ('desktop', desktop)]) {
        testWidgets('every tab is accessible, ${mode.name} $name', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          // Tests draw shadows as solid shapes, which skews contrast readings.
          debugDisableShadows = false;
          final fake = FakeEngineRepository(
            initialPeers: const [_pixel, _studio],
            initialHistory: const [_record],
            initialDevices: const [_knownStudio],
          );
          await start(tester, app(fake, theme: mode), size: size);

          for (final tab in [
            'Nearby',
            'Transfers',
            'History',
            'Devices',
            'Settings',
          ]) {
            await tester.tap(
              find.descendant(
                of: find.byType(InkWell),
                matching: find.text(tab),
              ),
            );
            await tester.pumpAndSettle();
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
              reason: tab,
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
              reason: tab,
            );
            await expectLater(
              tester,
              meetsGuideline(textContrastGuideline),
              reason: tab,
            );
          }
          debugDisableShadows = true;
          handle.dispose();
        });
      }
    }

    testWidgets('dock on phones, rail on wide windows', (tester) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      final dockY = tester.getCenter(find.text('Settings')).dy;
      expect(dockY, tester.getCenter(find.text('History')).dy);
      expect(dockY, greaterThan(700));

      tester.view.physicalSize = desktop;
      await tester.pumpAndSettle();
      final settings = tester.getCenter(find.text('Settings'));
      final history = tester.getCenter(find.text('History'));
      expect(settings.dx, moreOrLessEquals(history.dx, epsilon: 1));
      expect(settings.dy, greaterThan(history.dy));
      expect(tester.getSize(find.byType(RadarScope)).height, greaterThan(600));
    });

    testWidgets('large text, small screens, and reduced motion fit', (
      tester,
    ) async {
      final fake = FakeEngineRepository(
        initialPeers: const [_pixel, _studio],
        initialHistory: const [_record],
        initialDevices: const [_knownStudio],
      );
      tester.platformDispatcher
        ..textScaleFactorTestValue = 2
        ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
          disableAnimations: true,
        );
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await start(tester, app(fake), size: const Size(360, 560));

      for (final tab in ['Transfers', 'History', 'Devices', 'Settings']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
    });

    testWidgets('empty screens scroll instead of overflowing', (tester) async {
      await start(
        tester,
        app(FakeEngineRepository()),
        size: const Size(740, 340),
      );
      for (final tab in ['Transfers', 'History', 'Devices']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(find.byType(EmptyState), findsOneWidget, reason: tab);
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  });

  group('Alerts', () {
    void leaveApp(WidgetTester tester) {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
    }

    testWidgets('on screen, prompts and endings only make a sound', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      final alerts = _FakeAlerts();
      await start(tester, app(fake, alerts: alerts), size: phone);
      fake.emit(_offer('t1', 'Pixel'));
      await tester.pumpAndSettle();
      expect(alerts.log, ['play incoming']);

      await tapText(tester, 'Accept');
      fake.emit(
        const TransferFinishedEvent(transferId: 't1', status: 'completed'),
      );
      await tester.pumpAndSettle();
      expect(alerts.log, [
        'play incoming',
        'progress Receiving from Pixel null',
        'play complete',
        'hide progress',
      ]);
    });

    testWidgets('in the background, files are accepted from a notification', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      final alerts = _FakeAlerts();
      await start(tester, app(fake, alerts: alerts), size: phone);
      leaveApp(tester);
      fake.emit(_offer('t1', 'Pixel'));
      await tester.pump();
      expect(alerts.log, ['show t1 Pixel wants to send you files']);
      alerts.log.clear();

      alerts.onAction!(AlertAction.accept, 't1');
      await tester.pump();
      expect(fake.offerResponses, {'t1': true});
      expect(alerts.log, contains('dismiss t1'));
      fake.emit(_progress('t1'));
      await tester.pump(const Duration(seconds: 1));
      expect(alerts.log.last, 'progress Receiving from Pixel 50');

      fake.emit(
        const TransferFinishedEvent(transferId: 't1', status: 'cancelled'),
      );
      await tester.pump();
      expect(alerts.log, contains('hide progress'));
      expect(alerts.log, contains('show t1 Transfer with Pixel was cancelled'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Pixel cancelled'), findsNothing);
      expect(find.text('Accept'), findsNothing);
    });

    testWidgets('staying visible is a choice, also from its notification', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      final alerts = _FakeAlerts();
      await start(tester, app(fake, alerts: alerts), size: phone);
      expect(alerts.visibleAs, isNull);

      await tapText(tester, 'Settings');
      await tapText(tester, 'Stay visible in the background');
      expect(alerts.visibleAs, 'MacBook Test');

      alerts.onAction!(AlertAction.stopVisible, '');
      await tester.pumpAndSettle();
      expect(alerts.visibleAs, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('stay_visible'), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('each of several waiting offers takes one answer', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      for (final id in ['t1', 't2', 't3']) {
        fake.emit(_offer(id, 'Pixel $id'));
      }
      await tester.pumpAndSettle();
      for (final id in ['t1', 't2', 't3']) {
        expect(find.textContaining('Pixel $id'), findsOneWidget);
        await tester.tap(find.text('Decline').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // The next sheet is open while this one still slides away. Anything
        // may make the leaving one build again.
        tester.element(find.textContaining('Pixel $id')).visitAncestorElements((
          e,
        ) {
          e.markNeedsBuild();
          return e.widget is! BottomSheet;
        });
        await tester.pumpAndSettle();
        expect(find.textContaining('Pixel $id'), findsNothing);
      }
    });

    testWidgets('an unanswered prompt moves between app and notification', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      final alerts = _FakeAlerts();
      await start(tester, app(fake, alerts: alerts), size: phone);
      fake.emit(_sas('s1', 'Pixel'));
      await tester.pumpAndSettle();
      alerts.log.clear();
      leaveApp(tester);
      // It already made its sound once.
      expect(alerts.log, ['show s1 Check the code with Pixel (silent)']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(alerts.log.last, 'dismiss s1');
      await tester.pumpAndSettle();
    });
  });

  group('Save folder', () {
    const trips = SaveFolder(
      label: 'Pictures › Trips',
      path: '/staging',
      token: 'tree:trips',
      isStaged: true,
    );

    testWidgets('can be chosen and reset', (tester) async {
      final fake = FakeEngineRepository();
      final folders = _FakeFolders();
      await start(tester, app(fake, folders: folders), size: phone);
      await tapText(tester, 'Settings');
      expect(find.text('Use default'), findsNothing);

      // Closing the picker changes nothing.
      await tapText(tester, 'Change folder');
      expect(fake.downloadDir, isNull);

      folders.next = trips;
      await tapText(tester, 'Change folder');
      expect(find.text('Pictures › Trips'), findsOneWidget);
      expect(fake.downloadDir, '/staging');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('save_folder'), 'tree:trips');

      await tapText(tester, 'Use default');
      expect(find.text('Downloads'), findsOneWidget);
      expect(fake.downloadDir, '/downloads');
      expect(prefs.getString('save_folder'), isNull);
      expect(folders.released, ['tree:trips']);
    });

    test('is found again, or replaced while it is missing', () async {
      SharedPreferences.setMockInitialValues({
        'device_name': 'Test',
        'save_folder': 'tree:trips',
        'save_folder_label': 'Pictures › Trips',
      });
      final folders = _FakeFolders();
      Future<AppSettings> load() async {
        final container = ProviderContainer(
          overrides: [saveFolderShimProvider.overrideWithValue(folders)],
        );
        addTearDown(container.dispose);
        return container.read(appSettingsProvider.future);
      }

      var settings = await load();
      expect(settings.saveFolder.path, '/downloads');
      expect(settings.missingFolder, 'Pictures › Trips');

      folders.available['tree:trips'] = trips;
      settings = await load();
      expect(settings.saveFolder.path, '/staging');
      expect(settings.missingFolder, isNull);
    });

    testWidgets('gets the files before a transfer counts as done', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      final folders = _FakeFolders(exports: true);
      await start(tester, app(fake, folders: folders), size: phone);
      fake.emit(_offer('t1', 'Pixel'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Accept');
      fake
        ..emit(_progress('t1'))
        ..emit(
          const TransferFinishedEvent(transferId: 't1', status: 'completed'),
        );
      await tester.pumpAndSettle();
      expect(find.text('Saving to your folder'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);

      folders.moving!.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      expect(find.textContaining('Could not save to'), findsOneWidget);
    });
  });

  group('Sending', () {
    testWidgets('a picked folder keeps its structure', (tester) async {
      const share = MethodChannel('dev.nearshare.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        share,
        (call) async => call.method != 'openFiles'
            ? null
            : [
                {
                  'fd': 7,
                  'name': 'a.jpg',
                  'size': 10,
                  'relPath': 'Trip/day 1/a.jpg',
                },
              ],
      );
      addTearDown(() => messenger.setMockMethodCallHandler(share, null));
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      container(tester).read(stagedFilesProvider.notifier).add([
        const StagedFile(
          location: 'content://docs/tree/primary%3ATrip',
          name: 'Trip',
          isFolder: true,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Trip'), findsOneWidget);
      await tapText(tester, 'Send');
      expect(fake.sentFds.single.relPath, 'Trip/day 1/a.jpg');
    });

    testWidgets('staged files go to the chosen device', (tester) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      expect(find.byType(RadarScope), findsOneWidget);

      container(tester).read(stagedFilesProvider.notifier).add([
        for (final path in ['/tmp/a.png', '/tmp/a.png', '/tmp/b.zip'])
          StagedFile.path(path),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('2 items ready'), findsOneWidget);

      await tapText(tester, 'Send');
      expect(find.text('Sending to Pixel 9 Pro'), findsOneWidget);
      expect(find.byType(RadarLink), findsOneWidget);
      // Progress that beat the reply to `sendFiles` is kept.
      expect(find.text('50%'), findsOneWidget);
    });

    testWidgets('big picked files are opened in place, one tap at a time', (
      tester,
    ) async {
      const share = MethodChannel('dev.nearshare.app/share');
      final opening = Completer<List<Map<String, Object>>>();
      final opened = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(share, (
        call,
      ) async {
        if (call.method != 'openFiles') return null;
        opened.add((call.arguments as Map)['locations']);
        return opening.future;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          share,
          null,
        ),
      );
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      container(tester).read(stagedFilesProvider.notifier).add([
        const StagedFile(
          location: 'content://media/42',
          name: 'film.mkv',
          size: 5 << 30,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('film.mkv'), findsOneWidget);

      final send = find.widgetWithText(FilledButton, 'Send');
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pump();
      expect(find.text('Getting files ready to send…'), findsOneWidget);
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.tap(send, warnIfMissed: false);
      await tester.pump();
      expect(opened, [
        ['content://media/42'],
      ]);

      opening.complete([
        {'fd': 7, 'name': 'film.mkv', 'size': 5 << 30},
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Sending to Pixel 9 Pro'), findsOneWidget);
      expect(container(tester).read(fileWorkProvider), FileWork.none);
    });

    testWidgets('adding files shows progress and ignores more taps', (
      tester,
    ) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      final work = container(tester).read(fileWorkProvider.notifier);
      final picking = Completer<void>();
      final first = work.run(FileWork.adding, () => picking.future);
      await tester.pump();
      expect(find.text('Adding files…'), findsOneWidget);
      final add = find.widgetWithText(FilledButton, 'Add files');
      expect(tester.widget<FilledButton>(add).onPressed, isNull);

      var ranAgain = false;
      await work.run(FileWork.adding, () async => ranAgain = true);
      expect(ranAgain, isFalse);

      picking.complete();
      await first;
      await tester.pumpAndSettle();
      expect(find.text('Adding files…'), findsNothing);
      expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
    });

    testWidgets('a transfer that finishes early is not left running', (
      tester,
    ) async {
      final fake = _InstantRepository();
      await start(tester, app(fake), size: phone);
      final notifier = container(tester).read(engineUiProvider.notifier);
      await notifier.sendFiles(_pixel, ['/tmp/a']);
      fake.emit(_progress('instant'));
      await tester.pumpAndSettle();

      final transfer = container(tester)
          .read(engineUiProvider)
          .activeTransfers['instant']!;
      expect(transfer.status, 'completed');
      expect(transfer.peerName, 'Pixel 9 Pro');
    });

    testWidgets('running transfers can be cancelled, then cleared', (
      tester,
    ) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      await container(tester)
          .read(engineUiProvider.notifier)
          .sendFiles(_pixel, ['/tmp/a']);
      await tester.pumpAndSettle();
      await tapText(tester, 'Transfers');

      await tapText(tester, 'Cancel');
      expect(fake.cancelledTransferIds, ['transfer-fake-1']);
      expect(find.text('Cancelled'), findsOneWidget);

      await tapText(tester, 'Clear');
      expect(find.text('Nothing is moving'), findsOneWidget);
    });
  });

  group('Prompts', () {
    testWidgets('matching codes trust the device', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake));
      fake.emit(_sas('sas-1', 'iPhone 16'));
      await tester.pumpAndSettle();

      expect(find.text('Do these codes match?'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Security code 4 8 2 9 1 0'),
        findsOneWidget,
      );
      await tapText(tester, 'Codes match');
      expect(fake.sasResponses['sas-1'], (matches: true, trust: true));
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('the back button cannot leave a prompt unanswered', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake));
      fake
        ..emit(_sas('sas-1', 'iPhone 16'))
        ..emit(_offer('offer-1', 'ThinkPad'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Do these codes match?'), findsOneWidget);

      await tapText(tester, 'Codes are different');
      expect(fake.sasResponses['sas-1'], (matches: false, trust: false));
      expect(find.textContaining('ThinkPad wants to send you'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.textContaining('ThinkPad wants to send you'), findsOneWidget);
    });

    testWidgets('two offers at once are each answered', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      fake
        ..emit(_offer('offer-1', 'ThinkPad'))
        ..emit(_offer('offer-2', 'Galaxy'));
      await tester.pumpAndSettle();

      expect(find.text('ThinkPad wants to send you 1 file'), findsOneWidget);
      await tapText(tester, 'Decline');
      expect(find.text('Galaxy wants to send you 1 file'), findsOneWidget);
      await tapText(tester, 'Accept');

      expect(fake.offerResponses, {'offer-1': false, 'offer-2': true});
      expect(find.text('Receiving from Galaxy'), findsOneWidget);

      fake.emit(_progress('offer-2'));
      await tester.pump(const Duration(milliseconds: 100));
      fake.emit(_progress('offer-2', done: 3 << 19));
      await tester.pumpAndSettle();
      expect(find.byType(SpeedTrace), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('2 s left'), findsOneWidget);
    });

    testWidgets('a prompt closes when the sender gives up', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      fake.emit(_offer('offer-1', 'ThinkPad'));
      await tester.pumpAndSettle();
      fake.emit(
        const TransferFinishedEvent(transferId: 'offer-1', status: 'cancelled'),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('wants to send you'), findsNothing);
      expect(find.text('ThinkPad cancelled'), findsOneWidget);
      expect(fake.offerResponses, isEmpty);
    });

    testWidgets('prompts appear over the pairing screen', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'Pair');
      fake.emit(_sas('sas-1', 'iPhone 16'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Codes match');
      expect(find.text('Pair a device'), findsOneWidget);
    });
  });

  testWidgets('a prompt that ends before it is drawn does not stay', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await start(tester, app(fake), size: phone);
    fake
      ..emit(_sas('s1', 'Pixel 9 Pro'))
      ..emit(
        const TransferFinishedEvent(transferId: 's1', status: 'cancelled'),
      );
    await tester.pumpAndSettle();
    expect(find.text('Do these codes match?'), findsNothing);

    // The next one still opens.
    fake.emit(_sas('s2', 'Pixel 9 Pro'));
    await tester.pumpAndSettle();
    expect(find.text('Do these codes match?'), findsOneWidget);
  });

  testWidgets('the radar sweeps, rests, and sweeps again on request', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(FakeEngineRepository(initialPeers: const [_pixel])),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Send out a new signal'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  group('Resuming', () {
    TransferFinishedEvent failed(String id) => TransferFinishedEvent(
      transferId: id,
      status: 'failed',
      error: 'network transport error: connection lost',
    );

    testWidgets('a failed send continues under the same ID', (tester) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      await container(tester)
          .read(engineUiProvider.notifier)
          .sendFiles(_pixel, ['/tmp/a']);
      await tapText(tester, 'Transfers');
      expect(find.text('Resume'), findsNothing);
      fake.emit(failed('transfer-fake-1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('connection was lost'), findsOneWidget);

      // A tick that comes late does not bring it back.
      fake.emit(_progress('transfer-fake-1'));
      await tester.pumpAndSettle();
      expect(find.text('Failed'), findsOneWidget);

      await tapText(tester, 'Resume');
      expect(fake.resumedIds, [null, 'transfer-fake-1']);
      expect(find.text('Sending to Pixel 9 Pro'), findsOneWidget);
      expect(find.text('Failed'), findsNothing);
      expect(find.textContaining('connection was lost'), findsNothing);
    });

    testWidgets('only failed sends offer it, until they are cleared', (
      tester,
    ) async {
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      final notifier = container(tester).read(engineUiProvider.notifier);
      await notifier.sendFiles(_pixel, ['/tmp/a']);
      fake
        ..emit(
          const TransferStartedEvent(
            transferId: 'in',
            peerName: 'Studio Mac',
            isSend: false,
          ),
        )
        ..emit(failed('in'))
        ..emit(failed('transfer-fake-1'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Transfers');
      expect(find.text('Failed'), findsNWidgets(2));
      expect(find.text('Resume'), findsOneWidget);

      await tapText(tester, 'Clear');
      await notifier.resume('transfer-fake-1');
      expect(fake.resumedIds, [null]);
    });

    testWidgets('a receiver sees a resumed transfer move again', (
      tester,
    ) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      const started = TransferStartedEvent(
        transferId: 'in',
        peerName: 'Studio Mac',
        isSend: false,
      );
      fake
        ..emit(started)
        ..emit(_progress('in'))
        ..emit(failed('in'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Transfers');
      expect(find.text('From Studio Mac'), findsOneWidget);

      fake
        ..emit(started)
        ..emit(_progress('in'));
      await tester.pumpAndSettle();
      expect(find.text('Receiving from Studio Mac'), findsOneWidget);
      expect(find.text('Failed'), findsNothing);
    });

    testWidgets('files shared on Android are opened when sent, each time', (
      tester,
    ) async {
      const share = MethodChannel('dev.nearshare.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(share, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'takeShared' => [
            {'location': 'content://cloud/1', 'name': 'a.pdf', 'size': null},
          ],
          'openFiles' => [
            {'fd': 7, 'name': 'a.pdf', 'size': 10},
          ],
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(share, null));
      final fake = FakeEngineRepository(initialPeers: const [_pixel]);
      await start(tester, app(fake), size: phone);
      expect(find.text('1 item ready'), findsOneWidget);
      expect(calls, ['takeShared']);

      await tapText(tester, 'Send');
      fake.emit(failed('transfer-fd-1'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Resume');
      expect(calls.where((c) => c == 'openFiles'), hasLength(2));
      expect(fake.resumedIds, [null, 'transfer-fd-1']);
      expect(container(tester).read(pendingShareItemsProvider), isEmpty);
    });
  });

  testWidgets('the device stays awake only while files move', (tester) async {
    const system = MethodChannel('dev.nearshare.app/system');
    final messenger = tester.binding.defaultBinaryMessenger;
    final awake = <Object?>[];
    messenger.setMockMethodCallHandler(system, (call) async {
      if (call.method == 'setTransferring') {
        awake.add((call.arguments as Map)['on']);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(system, null));
    final fake = FakeEngineRepository();
    await start(tester, app(fake), size: phone);
    fake
      ..emit(_progress('a'))
      ..emit(_progress('b'));
    await tester.pump();
    expect(awake, [true]);
    fake.emit(
      const TransferFinishedEvent(transferId: 'a', status: 'completed'),
    );
    await tester.pump();
    expect(awake, [true]);
    fake.emit(const TransferFinishedEvent(transferId: 'b', status: 'failed'));
    await tester.pumpAndSettle();
    expect(awake, [true, false]);
  });

  group('History and devices', () {
    testWidgets('history is cleared only after asking', (tester) async {
      final fake = FakeEngineRepository(initialHistory: const [_record]);
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'History');
      await tapText(tester, 'Clear');
      await tapText(tester, 'Cancel');
      expect(find.text('From Studio Mac'), findsOneWidget);

      await tapText(tester, 'Clear');
      await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
      await tester.pumpAndSettle();
      expect(find.text('No transfers yet'), findsOneWidget);
      expect(find.text('Clear'), findsNothing);
    });

    testWidgets('long file lists are cut short', (tester) async {
      final fake = FakeEngineRepository(
        initialHistory: [
          TransferRecord(
            id: 'big',
            peerId: 'peer-1',
            peerName: 'Studio Mac',
            direction: 'send',
            status: 'completed',
            createdAtEpochSec: 1700000000,
            totalBytes: 0,
            files: [
              for (var i = 0; i < 250; i++)
                TransferFile(
                  transferId: 'big',
                  fileId: i,
                  name: 'photo $i.jpg',
                  size: 0,
                  path: '/tmp/$i',
                  bytesDone: 0,
                  status: 'completed',
                ),
            ],
          ),
        ],
      );
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'History');
      await tapText(tester, 'To Studio Mac');
      expect(find.text('photo 99.jpg'), findsOneWidget);
      expect(find.text('photo 100.jpg'), findsNothing);
      expect(find.text('and 150 more'), findsOneWidget);
    });

    testWidgets('a device is forgotten only after asking', (tester) async {
      final fake = FakeEngineRepository(initialDevices: const [_knownStudio]);
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'Devices');
      final options = find.byTooltip('Options for Studio Mac');
      await tester.tap(options);
      await tester.pumpAndSettle();
      await tapText(tester, 'Forget');
      await tapText(tester, 'Cancel');
      expect(find.text('Studio Mac'), findsOneWidget);

      await tester.tap(options);
      await tester.pumpAndSettle();
      await tapText(tester, 'Forget');
      await tapText(tester, 'Forget');
      expect(find.text('No devices yet'), findsOneWidget);
    });

    testWidgets('history filters, searches, and opens', (tester) async {
      final fake = FakeEngineRepository(initialHistory: const [_record]);
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'History');

      expect(find.text('From Studio Mac'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      await tapText(tester, 'From Studio Mac');
      expect(find.text('clip.mp4'), findsOneWidget);

      await tapText(tester, 'Sent');
      expect(find.text('No matches'), findsOneWidget);
      await tapText(tester, 'All');
      await tester.enterText(find.byType(TextField), 'notes');
      await tester.pumpAndSettle();
      expect(find.text('From Studio Mac'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'nothing');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets('devices can be renamed and distrusted', (tester) async {
      final fake = FakeEngineRepository(initialDevices: const [_knownStudio]);
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'Devices');
      expect(find.text('cc99aa…00ff11'), findsOneWidget);

      await tester.tap(find.byTooltip('Options for Studio Mac'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'Edit bay');
      await tester.pump();
      await tapText(tester, 'Rename');
      expect(find.text('Edit bay'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Not trusted'), findsOneWidget);
    });

    testWidgets('dates read naturally', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final now = DateTime(2026, 3, 9, 0, 30);
      int at(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
      expect(
        formatWhen(context, at(DateTime(2026, 3, 9, 0, 5)), now: now),
        'Today, 12:05 AM',
      );
      expect(
        formatWhen(context, at(DateTime(2026, 3, 8, 23, 50)), now: now),
        'Yesterday, 11:50 PM',
      );
      expect(
        formatWhen(context, at(DateTime(2026, 3, 1, 9)), now: now),
        startsWith('Mar 1'),
      );
    });
  });

  group('Settings', () {
    testWidgets('changing settings never restarts the engine', (tester) async {
      var starts = 0;
      await start(
        tester,
        app(
          FakeEngineRepository(),
          bootstrap: (ref) async {
            starts++;
            await ref.read(appSettingsProvider.future);
            return const EngineStartInfo(
              deviceId: 'd',
              pubkeyHex: 'aa',
              port: 1,
            );
          },
        ),
        size: phone,
      );
      await tapText(tester, 'Settings');
      await tapText(tester, 'Dark');
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      await tapText(tester, 'Accept files from trusted devices');
      expect(starts, 1);
    });

    testWidgets('an empty name cannot be saved', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'Settings');
      FilledButton save() =>
          tester.widget(find.widgetWithText(FilledButton, 'Save'));

      await tester.enterText(find.byType(TextField), '  ');
      await tester.pump();
      expect(save().onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'Desk Mac');
      await tester.pump();
      await tapText(tester, 'Save');
      expect(fake.deviceName, 'Desk Mac');
    });

    testWidgets('technical details open', (tester) async {
      await start(tester, app(FakeEngineRepository()), size: phone);
      await tapText(tester, 'Settings');
      await tapText(tester, 'Technical details');
      expect(find.text('BLAKE3'), findsOneWidget);
      expect(find.text('ns_core 0.1.0-fake'), findsOneWidget);
    });

    testWidgets('a failed start can be retried', (tester) async {
      var attempts = 0;
      await start(
        tester,
        app(
          FakeEngineRepository(initialPeers: const [_pixel]),
          bootstrap: (ref) async {
            if (attempts++ == 0) throw Exception('port in use');
            return const EngineStartInfo(
              deviceId: 'd',
              pubkeyHex: 'aa',
              port: 1,
            );
          },
        ),
        size: phone,
      );
      expect(find.textContaining("couldn't start"), findsOneWidget);
      await tapText(tester, 'Try again');
      expect(find.textContaining("couldn't start"), findsNothing);
      expect(find.text('1 device'), findsOneWidget);
    });
  });

  group('Pairing', () {
    testWidgets('shows a QR code and creates a PIN', (tester) async {
      final fake = FakeEngineRepository();
      await start(tester, app(fake), size: phone);
      await tapText(tester, 'Pair');
      expect(find.text('Pair a device'), findsOneWidget);
      expect(find.text('Copy link'), findsOneWidget);

      await tapText(tester, 'PIN');
      await tapText(tester, 'Create PIN');
      expect(find.byType(CodeDigits), findsOneWidget);

      // Someone else enters it: the PIN is used up and the screen closes.
      fake.emit(const PeerPairedEvent(peerId: 'x', peerName: 'Galaxy'));
      await tester.pumpAndSettle();
      expect(find.text('Paired with Galaxy'), findsOneWidget);
      expect(find.text('Create PIN'), findsNothing);
    });

    testWidgets('hosts a hotspot and stops it on leaving', (tester) async {
      final shim = _FakeDirectLink();
      await start(
        tester,
        app(FakeEngineRepository(), directLink: shim),
        size: phone,
      );
      await tapText(tester, 'Pair');
      await tapText(tester, 'No Wi-Fi');
      await tapText(tester, 'Start hotspot');
      expect(find.text('AndroidShare_Test'), findsOneWidget);
      expect(find.text('Show pairing code'), findsOneWidget);
      expect(find.bySemanticsLabel('Wi-Fi QR code'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(shim.stops, 1);
    });

    testWidgets('a hotspot that starts after leaving is stopped', (
      tester,
    ) async {
      final shim = _FakeDirectLink()..gate = Completer<void>();
      await start(
        tester,
        app(FakeEngineRepository(), directLink: shim),
        size: phone,
      );
      await tapText(tester, 'Pair');
      await tapText(tester, 'No Wi-Fi');
      await tapText(tester, 'Start hotspot');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(shim.stops, 0);

      shim.gate!.complete();
      await tester.pumpAndSettle();
      expect(shim.stops, 1);
    });

    testWidgets('an NFC tap pairs only after asking', (tester) async {
      final fake = FakeEngineRepository();
      final proximity = _FakeProximity(fake);
      await start(tester, app(fake, proximity: proximity), size: phone);
      proximity.attachHandlers();
      Future<void> tap() async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'dev.nearshare.app/proximity',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('onBootstrapReceived', {
              'cbor': Uint8List.fromList([1, 2]),
              'source': 'nfc',
            }),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await tap();
      expect(find.text('Pair with BLE Peer?'), findsOneWidget);
      expect(find.textContaining('You tapped an NFC tag'), findsOneWidget);
      await tapText(tester, 'Cancel');
      expect(fake.proximityTrust, isEmpty);

      await tap();
      await tester.tap(find.text('Pair and trust'));
      // The radar sweeps for longer than the message stays.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(fake.proximityTrust, [true]);
      expect(find.text('Paired with BLE Peer'), findsOneWidget);
    });

    testWidgets('Bluetooth search toggles', (tester) async {
      final fake = FakeEngineRepository();
      await start(
        tester,
        app(fake, proximity: _FakeProximity(fake)),
        size: phone,
      );
      expect(find.text('Tap to pair'), findsOneWidget);
      await tapText(tester, 'Search with Bluetooth');
      expect(find.text('Stop searching'), findsOneWidget);
    });
  });

  test('errors are explained in plain language', () {
    for (final (raw, expected) in [
      ('AnyhowException(pairing QR code has expired)', 'expired'),
      ('AnyhowException(SAS verification failed or rejected)', "didn't match"),
      ('AnyhowException(network transport error: timed out)', "Couldn't reach"),
      ('AnyhowException(peer not found: abc)', 'no longer nearby'),
      ('peer stopped the transfer: Busy', 'busy'),
      ('peer stopped the transfer: IoError', "couldn't read or save"),
      ('peer stopped the transfer: SasMismatch', "didn't match"),
      ('peer stopped the transfer: HashMismatch', 'damaged'),
      ('I/O error: file changed while sending: a.txt', 'changed'),
      ('pairing failed: nobody confirmed the codes in time', 'Nobody'),
      ('protocol error: this transfer cannot be resumed', "can't be resumed"),
      ('protocol error: invalid offer: too many files, the limit', 'too many'),
      ('Exception: disk on fire', 'disk on fire'),
    ]) {
      expect(describeError(raw), contains(expected));
      expect(describeError(raw), isNot(contains('Exception')));
    }
  });

  testWidgets('progress bars announce their value', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: TransferBar(value: 0.4, isSend: true, semanticLabel: 'Sending'),
      ),
    );
    expect(
      tester.getSemantics(find.byType(TransferBar)),
      matchesSemantics(label: 'Sending', value: '40%'),
    );
    handle.dispose();
  });
}

/// Finishes a transfer before `sendFiles` returns its ID.
class _InstantRepository extends FakeEngineRepository {
  @override
  Future<String> sendFiles({
    required String peerId,
    required List<String> filePaths,
    String? resumeId,
  }) async {
    emit(
      const TransferFinishedEvent(transferId: 'instant', status: 'completed'),
    );
    await Future<void>.value();
    await Future<void>.value();
    return 'instant';
  }
}

class _FakeProximity extends ProximityShim {
  _FakeProximity(super.repo);

  @override
  Future<ProximityCapabilities> capabilities() async =>
      const ProximityCapabilities(
        supportsBle: true,
        supportsNfcRead: true,
        supportsNfcHce: true,
      );

  @override
  Future<void> startBleProximity() async {}

  @override
  Future<void> stopBleProximity() async {}

  @override
  Future<void> startNfcRead() async {}
}

class _FakeDirectLink extends DirectLinkShim {
  int stops = 0;
  Completer<void>? gate;

  @override
  Future<DirectLinkCapabilities> capabilities() async =>
      const DirectLinkCapabilities(
        canHostHotspot: true,
        canHostWifiDirect: true,
        canJoinHotspot: true,
        supportsAwdl: false,
      );

  @override
  Future<DirectLinkHostSession> startLocalHotspot() async {
    await gate?.future;
    return const DirectLinkHostSession(
      mode: 'hotspot',
      ssid: 'AndroidShare_Test',
      psk: 'test-pass-1234',
      gateway: '192.168.43.1',
    );
  }

  @override
  Future<void> stopLocalHotspot() async => stops++;
}

class _FakeSettings extends AppSettingsNotifier {
  _FakeSettings(this.theme);

  final ThemeMode theme;

  @override
  Future<AppSettings> build() async => AppSettings(
    deviceName: 'MacBook Test',
    autoAcceptTrusted: false,
    saveFolder: SaveFolder(label: '/tmp/NearShare', path: '/tmp/NearShare'),
    themeMode: theme,
  );
}

/// Stands in for the system's folder picker.
class _FakeFolders extends SaveFolderShim {
  _FakeFolders({this.exports = false});

  @override
  final bool exports;
  SaveFolder? next;
  final available = <String, SaveFolder>{};
  final released = <String>[];
  Completer<bool>? moving;

  @override
  Future<SaveFolder> standard() async =>
      const SaveFolder(label: 'Downloads', path: '/downloads');

  @override
  Future<SaveFolder?> choose() async => next;

  @override
  Future<SaveFolder?> open(String token) async => available[token];

  @override
  Future<void> release(String token) async => released.add(token);

  @override
  Future<bool> export(SaveFolder folder, SaveFolder fallback) =>
      (moving = Completer<bool>()).future;
}

/// Records alerts instead of involving the system.
class _FakeAlerts extends AlertShim {
  final log = <String>[];
  AlertActionHandler? onAction;
  String? visibleAs;

  @override
  Future<void> setStayVisible(String? name) async => visibleAs = name;

  @override
  Future<void> start(AlertActionHandler onAction) async =>
      this.onAction = onAction;

  @override
  Future<void> show({
    required String id,
    required String title,
    required String body,
    required AlertSound sound,
    bool silent = false,
    bool isOffer = false,
  }) async => log.add('show $id $title${silent ? ' (silent)' : ''}');

  @override
  Future<void> dismiss(String id) async => log.add('dismiss $id');

  @override
  Future<void> showProgress({
    required String title,
    required String body,
    required int? percent,
    String? cancelId,
  }) async => log.add('progress $title $percent');

  @override
  void hideProgress() => log.add('hide progress');

  @override
  Future<void> play(AlertSound sound) async => log.add('play ${sound.name}');
}
