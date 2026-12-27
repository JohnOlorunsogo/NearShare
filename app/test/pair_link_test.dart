import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:near_share/core/engine/engine_models.dart';
import 'package:near_share/core/engine/engine_providers.dart';
import 'package:near_share/core/platform/save_folder_shim.dart';
import 'package:near_share/core/engine/fake_engine_repository.dart';
import 'package:near_share/core/platform/alert_shim.dart';
import 'package:near_share/core/platform/direct_link_shim.dart';
import 'package:near_share/core/platform/system_shim.dart';
import 'package:near_share/features/pairing/presentation/scan_screen.dart';
import 'package:near_share/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _link = 'nearshare://pair?v=1&d=abc';

void main() {
  late _Repository repo;
  late _System system;
  late _Camera camera;

  setUp(() {
    SharedPreferences.setMockInitialValues({'device_name': 'Test'});
    MobileScannerController.resetPlatformSessionOwner();
    MobileScannerPlatform.instance = camera = _Camera();
    repo = _Repository();
    system = _System();
  });

  Future<void> start(
    WidgetTester tester, {
    bool canScan = true,
    bool joinsWifi = false,
    Future<EngineStartInfo>? engine,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          engineRepositoryProvider.overrideWithValue(repo),
          alertShimProvider.overrideWithValue(_QuietAlerts()),
          systemShimProvider.overrideWithValue(system),
          canScanProvider.overrideWithValue(canScan),
          directLinkShimProvider.overrideWithValue(_DirectLink(joinsWifi)),
          engineBootstrapProvider.overrideWith(
            (ref) =>
                engine ??
                Future.value(
                  const EngineStartInfo(
                    deviceId: 'local',
                    pubkeyHex: 'aa',
                    port: 1,
                  ),
                ),
          ),
          appSettingsProvider.overrideWith(_Settings.new),
        ],
        child: const NearShareApp(),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String link) async {
    system.open(link);
    await tester.pumpAndSettle();
  }

  group('A link opened from outside', () {
    testWidgets('asks first, then pairs', (tester) async {
      await start(tester);
      await open(tester, _link);
      expect(find.text('Pair with QR Peer?'), findsOneWidget);
      expect(repo.paired, isEmpty);

      await tester.tap(find.text('Pair and trust'));
      // The radar sweeps for longer than the message stays.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(repo.paired, [(_link, true)]);
      expect(find.text('Paired with QR Peer'), findsOneWidget);
      expect(find.text('Pair a device'), findsNothing);
    });

    testWidgets('does nothing when cancelled or dismissed', (tester) async {
      await start(tester);
      await open(tester, _link);
      await tapText(tester, 'Cancel');
      expect(find.text('Pair a device'), findsOneWidget);

      await open(tester, _link);
      expect(find.text('Pair with QR Peer?'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Pair with QR Peer?'), findsNothing);
      expect(repo.paired, isEmpty);
    });

    testWidgets('waits for the engine when it launched the app', (
      tester,
    ) async {
      system.launchLink = _link;
      final engine = Completer<EngineStartInfo>();
      // Spinners run until the engine is up, so this cannot settle yet.
      await start(tester, engine: engine.future, settle: false);
      for (var n = 0; n < 10; n++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Pair with QR Peer?'), findsOneWidget);
      await tester.tap(find.text('Pair and trust'));
      await tester.pump(const Duration(seconds: 1));
      expect(repo.paired, isEmpty);

      engine.complete(
        const EngineStartInfo(deviceId: 'local', pubkeyHex: 'aa', port: 1),
      );
      await tester.pumpAndSettle();
      expect(repo.paired, [(_link, true)]);
    });

    testWidgets('that is broken shows an error, not a question', (
      tester,
    ) async {
      repo.previewError = Exception('pairing QR code has expired');
      await start(tester);
      await open(tester, _link);
      expect(find.textContaining('has expired'), findsOneWidget);
      expect(find.text('Pair and trust'), findsNothing);
      expect(repo.paired, isEmpty);
    });

    testWidgets('that arrives during a question is asked about next', (
      tester,
    ) async {
      await start(tester);
      await open(tester, _link);
      repo.preview = const PairingPreview(
        id: 'b',
        name: 'Second',
        model: 'ios',
      );
      await open(tester, '$_link-2');
      expect(find.text('Pair with QR Peer?'), findsOneWidget);
      expect(find.text('Pair with Second?'), findsNothing);

      await tapText(tester, 'Pair and trust');
      expect(repo.paired, [(_link, true)]);
      expect(find.text('Pair with Second?'), findsOneWidget);
      await tapText(tester, 'Pair and trust');
      expect(repo.paired, [(_link, true), ('$_link-2', true)]);
      expect(find.text('Pair a device'), findsNothing);
    });

    testWidgets('closes the scanner before asking', (tester) async {
      await start(tester);
      await tapText(tester, 'Pair');
      await tapText(tester, 'Scan code');
      await open(tester, _link);
      expect(find.byType(ScanScreen), findsNothing);
      expect(find.text('Pair with QR Peer?'), findsOneWidget);
    });

    testWidgets('says which Wi-Fi it joins and cleans up names', (
      tester,
    ) async {
      repo.preview = PairingPreview(
        id: 'a',
        name: 'Mum\u202E\n\nphone${'x' * 80}',
        model: 'android',
        hotspotSsid: 'Cafe',
      );
      await start(tester, joinsWifi: true);
      await open(tester, _link);
      expect(find.textContaining('join the Wi-Fi network "Cafe"'), findsOne);
      final title = tester.widget<Text>(find.textContaining('Pair with Mum'));
      expect(title.data, startsWith('Pair with Mum phonex'));
      expect(title.data!.length, lessThan(60));
    });
  });

  group('Scanning', () {
    Future<void> openScanner(WidgetTester tester) async {
      await start(tester);
      await tapText(tester, 'Pair');
      await tapText(tester, 'Scan code');
      expect(find.byType(ScanScreen), findsOneWidget);
    }

    testWidgets('pairs with a scanned code', (tester) async {
      await openScanner(tester);
      camera.show(_link);
      await tester.pump();
      // Closes both screens. The radar sweeps for longer than the message stays.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(repo.paired, [(_link, true)]);
      expect(find.text('Paired with QR Peer'), findsOneWidget);
      expect(find.byType(ScanScreen), findsNothing);
    });

    testWidgets('keeps going after an unrelated code', (tester) async {
      await openScanner(tester);
      camera.show('https://example.com');
      await tester.pumpAndSettle();
      expect(find.textContaining("isn't a Near Share code"), findsOneWidget);

      camera.show('WIFI:T:WPA;S:Net;P:secret;;');
      await tester.pumpAndSettle();
      expect(find.textContaining('only joins the Wi-Fi'), findsOneWidget);
      expect(repo.paired, isEmpty);

      camera.show(_link);
      await tester.pumpAndSettle();
      expect(repo.paired, [(_link, true)]);
    });

    testWidgets('explains a denied camera and recovers from settings', (
      tester,
    ) async {
      camera.denied = true;
      await openScanner(tester);
      expect(find.text('Camera access is off'), findsOneWidget);

      // Coming back without visiting settings must not ask again.
      Future<void> leaveAndReturn() async {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
      }

      await leaveAndReturn();
      expect(camera.starts, 1);

      await tapText(tester, 'Open settings');
      expect(system.settingsOpened, 1);
      camera.denied = false;
      await leaveAndReturn();
      expect(camera.starts, 2);
      expect(find.text('Camera access is off'), findsNothing);

      camera.show(_link);
      await tester.pumpAndSettle();
      expect(repo.paired, [(_link, true)]);
    });

    testWidgets(
      'offers to ask again only where that works',
      (tester) async {
        camera.denied = true;
        await openScanner(tester);
        expect(
          find.text('Try again'),
          defaultTargetPlatform == TargetPlatform.android
              ? findsOneWidget
              : findsNothing,
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('is hidden on devices that cannot scan', (tester) async {
      await start(tester, canScan: false);
      await tapText(tester, 'Pair');
      expect(find.text('Scan code'), findsNothing);
      expect(find.text('Pairing link'), findsOneWidget);
    });
  });

  test('recognises pairing links', () {
    expect(isPairingLink(' $_link '), isTrue);
    for (final other in [
      'https://pair?v=1',
      'nearshare://other?v=1',
      'WIFI:S:a;;',
      '',
    ]) {
      expect(isPairingLink(other), isFalse, reason: other);
    }
  });

  testWidgets('the platform channel delivers each link once', (tester) async {
    const channel = MethodChannel('dev.nearshare.app/system');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? waiting = 'first';
    messenger.setMockMethodCallHandler(channel, (call) async {
      final link = waiting;
      waiting = null;
      return call.method == 'takePairLink' ? link : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final links = <String>[];
    SystemShim().listenForPairLinks(links.add);
    await tester.pump();
    expect(links, ['first']);

    Future<void> notify() => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('onPairLink')),
      (_) {},
    );
    waiting = 'second';
    await notify();
    await notify();
    expect(links, ['first', 'second']);
  });
}

class _Repository extends FakeEngineRepository {
  final paired = <(String, bool)>[];
  Exception? previewError;
  PairingPreview? preview;

  @override
  Future<PairingPreview> previewPairingLink(String uri) async {
    if (previewError case final error?) throw error;
    return preview ?? await super.previewPairingLink(uri);
  }

  @override
  Future<QrPairOutcome> pairFromQrDetailed({
    required String uri,
    bool trust = true,
  }) {
    paired.add((uri, trust));
    return super.pairFromQrDetailed(uri: uri, trust: trust);
  }
}

class _System extends SystemShim {
  String? launchLink;
  int settingsOpened = 0;
  late void Function(String) open;

  @override
  void listenForPairLinks(void Function(String link) onLink) {
    open = onLink;
    if (launchLink case final link?) scheduleMicrotask(() => onLink(link));
  }

  @override
  Future<void> openAppSettings() async => settingsOpened++;
}

class _DirectLink extends DirectLinkShim {
  _DirectLink(this.joins);

  final bool joins;

  @override
  Future<DirectLinkCapabilities> capabilities() async => DirectLinkCapabilities(
    canHostHotspot: false,
    canHostWifiDirect: false,
    canJoinHotspot: joins,
    supportsAwdl: false,
  );
}

class _Settings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings(
    deviceName: 'Test',
    autoAcceptTrusted: false,
    saveFolder: SaveFolder(label: '/tmp/NearShare', path: '/tmp/NearShare'),
  );
}

/// A camera that sees whatever [show] is given.
class _Camera extends MobileScannerPlatform {
  final _codes = StreamController<BarcodeCapture?>.broadcast();
  bool denied = false;
  int starts = 0;

  void show(String text) =>
      _codes.add(BarcodeCapture(barcodes: [Barcode(rawValue: text)]));

  @override
  Stream<BarcodeCapture?> get barcodesStream => _codes.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    starts++;
    if (denied) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.permissionDenied,
      );
    }
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(1280, 720),
    );
  }

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class _QuietAlerts extends AlertShim {
  @override
  Future<void> start(AlertActionHandler onAction) async {}

  @override
  Future<void> play(AlertSound sound) async {}
}
