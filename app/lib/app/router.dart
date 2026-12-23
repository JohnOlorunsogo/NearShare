import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../core/ui/app_motion.dart';
import '../features/devices/presentation/devices_screen.dart';
import '../features/history/presentation/history_screen.dart';
import '../features/nearby/presentation/nearby_screen.dart';
import '../features/pairing/presentation/pair_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/transfer/presentation/transfers_screen.dart';
import 'prompt_host.dart';
import 'shell.dart';

/// Lets [PromptHost] show dialogs over whichever screen is open.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Creates the declarative `go_router` configuration with animated modal
/// routes and persistent adaptive navigation branches.
GoRouter createRouter() {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/nearby',
    routes: [
      GoRoute(
        path: '/pair',
        pageBuilder: (context, state) {
          return CustomTransitionPage<void>(
            key: state.pageKey,
            transitionDuration: AppMotion.medium,
            reverseTransitionDuration: AppMotion.exit,
            child: const PairScreen(),
            transitionsBuilder: (context, animation, secondary, child) {
              if (MediaQuery.disableAnimationsOf(context)) {
                return child;
              }
              final curved = CurvedAnimation(
                parent: animation,
                curve: AppMotion.enterCurve,
                reverseCurve: AppMotion.exitCurve,
              );
              return FadeTransition(
                opacity: curved,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.04),
                    end: Offset.zero,
                  ).animate(curved),
                  child: child,
                ),
              );
            },
          );
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AppShell(navigationShell: navigationShell);
        },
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
