import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:near_share/core/engine/engine_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const system = MethodChannel('dev.nearshare.app/system');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<String> nameWith(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    messenger
      ..setMockMethodCallHandler(
        system,
        (call) async => call.method == 'deviceName' ? 'Redmi Note 13' : null,
      )
      ..setMockMethodCallHandler(paths, (_) async => '/tmp');
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(system, null)
        ..setMockMethodCallHandler(paths, null);
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return (await container.read(appSettingsProvider.future)).deviceName;
  }

  test('a fresh install uses the name the system gives the device', () async {
    expect(await nameWith({}), 'Redmi Note 13');
  });

  test('a name chosen in the app wins', () async {
    expect(await nameWith({'device_name': 'My phone'}), 'My phone');
  });
}
