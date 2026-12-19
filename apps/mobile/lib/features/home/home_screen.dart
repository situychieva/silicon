import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/env.dart';
import '../../app/router.dart';

/// Placeholder entry screen. Replaced by restaurant setup in PR #3.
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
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
              const Spacer(),
              FilledButton.icon(
                key: const Key('open-packing'),
                onPressed: () => context.go(Routes.packing),
                icon: const Icon(Icons.screen_rotation),
                label: const Text('Packing mode (preview)'),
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
              const SizedBox(height: 16),
              Text(
                'API: ${env.apiMode.name} · ${env.apiBaseUrl}',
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
