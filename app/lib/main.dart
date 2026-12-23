import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'app/alert_host.dart';
import 'app/prompt_host.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/engine/engine_providers.dart';
import 'core/platform/system_shim.dart';
import 'src/rust/frb_generated.dart';

/// Bootstraps logging, Rust FFI bindings, and the Flutter widget tree.
Future<void> main() async {
  LucideIcons.forceCompileTimeTreeShaking();
  WidgetsFlutterBinding.ensureInitialized();
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen((record) {
    debugPrint(
      '[${record.level.name}] ${record.loggerName}: ${record.message}',
    );
  });

  await RustLib.init();
  runApp(const ProviderScope(child: NearShareApp()));
}

/// Root widget for the Near Share application.
class NearShareApp extends ConsumerStatefulWidget {
  /// Creates the root [NearShareApp].
  const NearShareApp({super.key});

  @override
  ConsumerState<NearShareApp> createState() => _NearShareAppState();
}

class _NearShareAppState extends ConsumerState<NearShareApp> {
  late final _router = createRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  /// Opens the pairing screen, which asks about the link, unless it is
  /// already open.
  void _showPairing() {
    if (!mounted) return;
    final open = _router.routerDelegate.currentConfiguration.matches.any(
      (match) => match.matchedLocation == '/pair',
    );
    if (!open) unawaited(_router.push('/pair'));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingPairLinkProvider, (_, link) {
      if (link == null) return;
      // The router has no screens yet if the link launched the app.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _showPairing())
        ..ensureVisualUpdate();
    });
    final themeMode = ref.watch(
      appSettingsProvider.select(
        (asyncVal) => asyncVal.value?.themeMode ?? ThemeMode.system,
      ),
    );

    return MaterialApp.router(
      title: 'Near Share',
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      themeAnimationDuration: const Duration(milliseconds: 250),
      themeAnimationCurve: Curves.easeOutCubic,
      routerConfig: _router,
      builder: (context, child) => PromptHost(
        navigatorKey: rootNavigatorKey,
        onAccepted: () => _router.go('/transfers'),
        child: AlertHost(
          onOpenTransfers: () => _router.go('/transfers'),
          child: child!,
        ),
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}
