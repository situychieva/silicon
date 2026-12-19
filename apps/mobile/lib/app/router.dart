import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/home/home_screen.dart';
import '../features/local_matching/ui/live_matching_screen.dart';
import '../features/local_matching/ui/matching_lab_screen.dart';
import '../features/packing/ui/packing_screen.dart';
import '../features/vision/ui/vision_key_screen.dart';
import 'orientation_lock.dart';

abstract final class Routes {
  static const home = '/';
  static const packing = '/packing';

  /// On-device catalog matching trial (mobile plan item 16).
  static const matchingLab = '/matching-lab';
  static const matchingLive = '/matching-lab/live';

  /// Private demo-phone key entry (v0 plan item 1).
  static const visionKey = '/vision-key';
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
      GoRoute(
        path: Routes.matchingLab,
        builder: (context, state) =>
            const OrientationLock.portrait(child: MatchingLabScreen()),
      ),
      GoRoute(
        path: Routes.matchingLive,
        builder: (context, state) =>
            const OrientationLock.landscape(child: LiveMatchingScreen()),
      ),
      GoRoute(
        path: Routes.visionKey,
        builder: (context, state) =>
            const OrientationLock.portrait(child: VisionKeyScreen()),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
