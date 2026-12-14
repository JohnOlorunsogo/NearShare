import 'package:go_router/go_router.dart';

import '../features/devices/presentation/devices_screen.dart';
import '../features/history/presentation/history_screen.dart';
import '../features/nearby/presentation/nearby_screen.dart';
import '../features/pairing/presentation/pair_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/transfer/presentation/transfers_screen.dart';
import 'shell.dart';

/// Declarative `go_router` configuration with persistent bottom/rail tabs.
GoRouter createRouter() {
  return GoRouter(
    initialLocation: '/nearby',
    routes: [
      GoRoute(path: '/pair', builder: (_, _) => const PairScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/nearby', builder: (_, _) => const NearbyScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/transfers',
                builder: (_, _) => const TransfersScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/history',
                builder: (_, _) => const HistoryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/devices',
                builder: (_, _) => const DevicesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
