import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/env.dart';
import '../../app/router.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = ref.watch(envProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            shrinkWrap: true,
            children: [
              const SizedBox(height: 22),
              Text(
                'PackCheck',
                style: text.displaySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'AI packing assistant',
                style: text.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                key: const Key('open-packing'),
                onPressed: () => context.go(Routes.packing),
                icon: const Icon(Icons.screen_rotation),
                label: Text(
                  env.apiMode == ApiMode.live
                      ? 'Start packing'
                      : 'Packing mode (preview)',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('open-matching-lab'),
                onPressed: () => context.go(Routes.matchingLab),
                icon: const Icon(Icons.science_outlined),
                label: const Text('On-device matching (test)'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('open-vision-key'),
                onPressed: () => context.push(Routes.visionKey),
                icon: const Icon(Icons.key_outlined),
                label: const Text('Vision key'),
              ),
              const Divider(height: 28),
              ListTile(
                leading: const Icon(Icons.restaurant_menu),
                title: const Text('Restaurant & menu'),
                onTap: () => context.push(Routes.inventory),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Order history'),
                onTap: () => context.push(Routes.history),
              ),
              if (env.apiMode == ApiMode.live)
                ListTile(
                  leading: const Icon(Icons.video_library_outlined),
                  title: const Text('Replay packing photos'),
                  onTap: () => context.go(Routes.replay),
                ),
              const SizedBox(height: 16),
              Text(
                env.apiMode == ApiMode.live
                    ? 'Private demo · Camera images go to OpenAI'
                    : 'API: ${env.apiMode.name} · ${env.apiBaseUrl}',
                key: const Key('env-label'),
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
