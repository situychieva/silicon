import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/env.dart';
import '../../../app/router.dart';
import '../../../app/theme.dart';
import '../data/demo_packing_script.dart';
import '../domain/packing_view.dart';
import 'checklist_screen.dart';
import 'packing_parts.dart';
import 'scan_screen.dart';
import 'status_screen.dart';

/// Landscape packing mode for the phone on the chest mount.
///
/// It renders [packingViewProvider] and needs no touch while packing. In fake
/// mode, tap the right side to step through the demo and the left side to go
/// back. Long-press anywhere to leave packing mode.
class PackingScreen extends ConsumerWidget {
  const PackingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(packingViewProvider);
    final isFake = ref.watch(envProvider).apiMode == ApiMode.fake;

    return Scaffold(
      backgroundColor: PackColors.surface,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final scale = packScaleFor(constraints.biggest);
          return GestureDetector(
            key: const Key('packing-surface'),
            behavior: HitTestBehavior.opaque,
            onTapUp: isFake
                ? (details) {
                    final demo = ref.read(demoStepProvider.notifier);
                    if (details.localPosition.dx < constraints.maxWidth / 3) {
                      demo.previous();
                    } else {
                      demo.next();
                    }
                  }
                : null,
            onLongPress: () => context.go(Routes.home),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: KeyedSubtree(
                // Same kind of screen updates in place. A different kind
                // cross-fades, so alerts appear and clear smoothly.
                key: ValueKey(view.runtimeType),
                child: _viewFor(view, scale),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _viewFor(PackingView view, double scale) => switch (view) {
    ScanView() => ScanScreen(view: view, scale: scale),
    ChecklistView() => ChecklistScreen(view: view, scale: scale),
    AlertView() => StatusScreen.alert(view, scale: scale),
    FinalCheckView() => StatusScreen.finalCheck(view, scale: scale),
    VerifiedView() => StatusScreen.verified(view, scale: scale),
  };
}
