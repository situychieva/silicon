import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/home/home_screen.dart';
import '../features/packing/ui/packing_screen.dart';
import 'orientation_lock.dart';

abstract final class Routes {
  static const home = '/';
  static const packing = '/packing';
}

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: Routes.home,
    routes: [
      // Merchant mode: portrait.
      GoRoute(
        path: Routes.home,
        builder: (context, state) =>
            const OrientationLock.portrait(child: HomeScreen()),
      ),
      // Packing mode: landscape, phone worn on the chest mount.
      GoRoute(
        path: Routes.packing,
        builder: (context, state) =>
            const OrientationLock.landscape(child: PackingScreen()),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
