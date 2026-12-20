import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:near_share/core/engine/engine_models.dart';
import 'package:near_share/core/engine/engine_providers.dart';
import 'package:near_share/core/engine/fake_engine_repository.dart';
import 'package:near_share/core/platform/direct_link_shim.dart';
import 'package:near_share/core/platform/proximity_shim.dart';
import 'package:near_share/core/ui/app_components.dart';
import 'package:near_share/core/ui/app_icons.dart';
import 'package:near_share/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'device_name': 'MacBook Test',
      'auto_accept_trusted': false,
    });
  });

  Widget buildTestApp(
    FakeEngineRepository fake, {
    DirectLinkShim? directLink,
    ProximityShim? proximity,
    ThemeMode initialTheme = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [
        engineRepositoryProvider.overrideWithValue(fake),
        if (directLink != null)
          directLinkShimProvider.overrideWithValue(directLink),
        if (proximity != null)
          proximityShimProvider.overrideWithValue(proximity),
        engineBootstrapProvider.overrideWith(
          (ref) async => const EngineStartInfo(
            deviceId: 'localdevice1234',
            pubkeyHex: 'aa11bb22cc33dd44ee55ff6677889900',
            port: 52188,
          ),
        ),
        appSettingsProvider.overrideWith(
          () => _FakeSettingsNotifier(initialTheme: initialTheme),
        ),
      ],
      child: const NearShareApp(),
    );
  }

  testWidgets('Bundled Lottie animations and SVG assets parse cleanly', (
    tester,
  ) async {
    const lottiePaths = [
      AppAssets.animRadar,
      AppAssets.animTransferBeam,
      AppAssets.animShieldLock,
      AppAssets.animHotspotBeacon,
    ];
    for (final path in lottiePaths) {
      final data = await rootBundle.load(path);
      final comp = await LottieComposition.fromByteData(data);
      expect(comp.duration.inMilliseconds, greaterThan(0));
    }

    const svgPaths = [
      AppAssets.brandLogoSvg,
      AppAssets.illustRadar,
      AppAssets.illustTransfer,
      AppAssets.illustHistory,
      AppAssets.illustVault,
      AppAssets.badgeBlake3,
      AppAssets.badgeQuic,
      AppAssets.badgeMesh,
    ];
    for (final path in svgPaths) {
      final raw = await rootBundle.loadString(path);
      expect(raw, contains('#FFFFFF'));
    }
  });

  testWidgets(
    'Nearby screen shows peers and passes WCAG guidelines in light & dark mode',
    (tester) async {
      final handle = tester.ensureSemantics();
      final fake = FakeEngineRepository(
        initialPeers: const [
          Peer(
            id: 'peer1',
            pubkeyHex: 'bb',
            name: 'Pixel 9 Pro',
            model: 'android',
            addrs: ['192.168.1.20:52188'],
            trusted: true,
          ),
        ],
      );

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await tester.pumpWidget(buildTestApp(fake, initialTheme: mode));
        await tester.pumpAndSettle();

        expect(find.text('Pixel 9 Pro'), findsOneWidget);
        expect(find.text('Send'), findsOneWidget);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }
      handle.dispose();
    },
  );

  testWidgets(
    'Adaptive layout switches between compact bar and enterprise sidebar',
    (tester) async {
      final fake = FakeEngineRepository(
        initialPeers: const [
          Peer(
            id: 'peer1',
            pubkeyHex: 'bb',
            name: 'Pixel 9 Pro',
            model: 'android',
            addrs: ['192.168.1.20:52188'],
            trusted: true,
          ),
          Peer(
            id: 'peer2',
            pubkeyHex: 'cc',
            name: 'Studio Display Mac',
            model: 'macos',
            addrs: ['192.168.1.21:52188'],
            trusted: false,
          ),
        ],
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildTestApp(fake));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('WORKSPACE'), findsNothing);

      tester.view.physicalSize = const Size(1280, 840);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('WORKSPACE'), findsOneWidget);
      expect(find.text('Near Share'), findsOneWidget);
    },
  );

  testWidgets('SAS ceremony renders 6 keycaps and trusts device', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(buildTestApp(fake));
    await tester.pumpAndSettle();

    fake.emit(
      const SasRequiredEvent(
        SasPrompt(
          sessionId: 'sas-1',
          peerId: 'peer-x',
          peerName: 'iPhone 16',
          sasCode: '482 910',
          isInitiator: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Verify security code'), findsOneWidget);
    expect(find.byType(CryptoDigitKeycaps), findsOneWidget);
    expect(find.text('482 910'), findsOneWidget);

    await tester.tap(find.text('Codes match'));
    await tester.pumpAndSettle();

    expect(fake.sasResponses['sas-1'], (matches: true, trust: true));
  });

  testWidgets(
    'Incoming offer sheet accepts files and telemetry deck renders sparkline',
    (tester) async {
      final fake = FakeEngineRepository();
      await tester.pumpWidget(buildTestApp(fake));
      await tester.pumpAndSettle();

      fake.emit(
        const IncomingOfferEvent(
          IncomingOffer(
            transferId: 'offer-1',
            peerId: 'peer-y',
            peerName: 'ThinkPad',
            files: [
              FileOfferItem(id: 0, name: 'slides.pdf', size: 2048 * 1024),
            ],
            totalBytes: 2048 * 1024,
            peerTrusted: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ThinkPad wants to share'), findsOneWidget);
      expect(find.text('slides.pdf'), findsOneWidget);

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      expect(fake.offerResponses['offer-1'], isTrue);
      expect(find.text('BLAKE3'), findsOneWidget);

      fake.emit(
        const TransferProgressEvent(
          transferId: 'offer-1',
          bytesDone: 1024 * 1024,
          totalBytes: 2048 * 1024,
          filesDone: 0,
          totalFiles: 1,
          speedBps: 12 * 1024 * 1024,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ThroughputSparkline), findsOneWidget);
    },
  );

  testWidgets('History filters, expands file manifest, and Vault pins keys', (
    tester,
  ) async {
    final fake = FakeEngineRepository(
      initialHistory: const [
        TransferRecord(
          id: 'hist-1',
          peerId: 'peer-1',
          peerName: 'Studio Mac',
          direction: 'receive',
          status: 'completed',
          createdAtEpochSec: 1700000000,
          totalBytes: 5 * 1024 * 1024,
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
          ],
        ),
      ],
      initialDevices: const [
        KnownDevice(
          id: 'abcdef123456',
          pubkeyHex: 'cc99aa11bb223344556677889900ff11',
          name: 'Studio Mac',
          model: 'macos',
          trusted: true,
          lastSeenEpochSec: 1700000000,
        ),
      ],
    );

    await tester.pumpWidget(buildTestApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Received from Studio Mac'), findsOneWidget);

    await tester.tap(find.text('Received from Studio Mac'));
    await tester.pumpAndSettle();
    expect(find.text('clip.mp4'), findsOneWidget);

    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(find.text('Studio Mac'), findsOneWidget);
    expect(find.textContaining('ed25519:cc99'), findsOneWidget);
  });

  testWidgets('Settings switches visual theme cards and expands diagnostics', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(buildTestApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.themeMode, ThemeMode.dark);

    await tester.scrollUntilVisible(
      find.text('Engine & thermal diagnostics'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Engine & thermal diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('Thermal backpressure guardrail'), findsOneWidget);
  });

  testWidgets(
    'Nearby screen handles 2.0x text scaling & reduced motion cleanly',
    (tester) async {
      final fake = FakeEngineRepository(
        initialPeers: const [
          Peer(
            id: 'peer1',
            pubkeyHex: 'bb',
            name: 'Pixel 9 Pro',
            model: 'android',
            addrs: ['192.168.1.20:52188'],
            trusted: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            textScaler: TextScaler.linear(2.0),
            disableAnimations: true,
          ),
          child: buildTestApp(fake),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pixel 9 Pro'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Connection Studio renders QR pass and generates 6-keycap PIN', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(buildTestApp(fake));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Pair via QR or PIN'));
    await tester.pumpAndSettle();

    expect(find.text('Pair device'), findsOneWidget);
    expect(find.text('Copy URI'), findsOneWidget);

    await tester.tap(find.text('6-Digit PIN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Generate 6-digit PIN'));
    await tester.pumpAndSettle();

    expect(find.text('731 592'), findsOneWidget);
    expect(find.text('Stop PIN window'), findsOneWidget);
  });

  testWidgets('No Router tab hosts LocalOnlyHotspot and renders hotspot QR', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(
      buildTestApp(fake, directLink: _FakeAndroidDirectLinkShim()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Pair via QR or PIN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('No Router'));
    await tester.pumpAndSettle();

    expect(find.text('Start Local Hotspot'), findsOneWidget);
    await tester.tap(find.text('Start Local Hotspot'));
    await tester.pumpAndSettle();

    expect(find.textContaining('AndroidShare_Test'), findsOneWidget);
    expect(find.text('Show Wi-Fi Join QR'), findsOneWidget);
    expect(find.text('Stop Hotspot'), findsOneWidget);
  });

  testWidgets('Nearby screen toggles BLE proximity scan and shows NFC button', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(
      buildTestApp(fake, proximity: _FakeProximityShim(fake)),
    );
    await tester.pumpAndSettle();

    expect(find.text('BLE Proximity (30s)'), findsOneWidget);
    expect(find.text('Tap NFC'), findsOneWidget);

    await tester.tap(find.text('BLE Proximity (30s)'));
    await tester.pumpAndSettle();
    expect(find.text('Stop BLE Scan'), findsOneWidget);
  });
}

class _FakeProximityShim extends ProximityShim {
  _FakeProximityShim(super.repo);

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

class _FakeAndroidDirectLinkShim extends DirectLinkShim {
  @override
  Future<DirectLinkCapabilities> capabilities() async =>
      const DirectLinkCapabilities(
        canHostHotspot: true,
        canHostWifiDirect: true,
        canJoinHotspot: true,
        supportsAwdl: false,
      );

  @override
  Future<DirectLinkHostSession> startLocalHotspot() async =>
      const DirectLinkHostSession(
        mode: 'hotspot',
        ssid: 'AndroidShare_Test',
        psk: 'test-pass-1234',
        gateway: '192.168.43.1',
      );

  @override
  Future<void> stopLocalHotspot() async {}
}

class _FakeSettingsNotifier extends AppSettingsNotifier {
  _FakeSettingsNotifier({this.initialTheme = ThemeMode.light});

  final ThemeMode initialTheme;

  @override
  Future<AppSettings> build() async => AppSettings(
    deviceName: 'MacBook Test',
    autoAcceptTrusted: false,
    downloadDir: '/tmp/NearShare',
    themeMode: initialTheme,
  );
}
