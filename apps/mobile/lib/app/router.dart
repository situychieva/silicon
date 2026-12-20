import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/home/home_screen.dart';
import '../features/catalog/catalog_screen.dart';
import '../features/packing/ui/live_screen.dart';
import '../features/splash/splash_screen.dart';
import 'orientation_lock.dart';

abstract final class Routes {
  static const splash = '/splash';
  static const inventory = '/inventory';
  static const history = '/history';
  static const home = '/';
  static const packing = '/packing';
}

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: Routes.splash,
    routes: [
      GoRoute(
        path: Routes.splash,
        builder: (context, state) =>
            const OrientationLock.portrait(child: SplashScreen()),
      ),
      // Merchant mode: portrait.
      GoRoute(
        path: Routes.home,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          transitionDuration: const Duration(milliseconds: 420),
          child: const OrientationLock.portrait(child: HomeScreen()),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutQuart,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.025),
                  end: Offset.zero,
                ).animate(curved),
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.98, end: 1.0).animate(curved),
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
      GoRoute(path: Routes.inventory, builder: (_, _) => const CatalogScreen()),
      GoRoute(path: Routes.history, builder: (_, _) => const HistoryScreen()),
      // Packing mode: landscape on the chest mount, or portrait.
      GoRoute(
        path: Routes.packing,
        builder: (context, state) =>
            const OrientationLock.packing(child: LiveScreen()),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
