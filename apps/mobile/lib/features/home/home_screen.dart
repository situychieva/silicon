import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';
import '../packing/application/providers.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final announce = ref.watch(announceItemsProvider);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            shrinkWrap: true,
            children: [
              const SizedBox(height: 16),
              const Center(child: PackLogoBadge(size: 72)),
              const SizedBox(height: 14),
              Text.rich(
                TextSpan(
                  style: text.displaySmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.0,
                    color: PackColors.ink,
                  ),
                  children: const [
                    TextSpan(text: 'Pack'),
                    TextSpan(
                      text: 'Check',
                      style: TextStyle(color: PackColors.brand),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'AI packing assistant for HoReCa',
                style: text.titleMedium?.copyWith(color: PackColors.muted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                key: const Key('open-packing'),
                onPressed: () => context.go(Routes.packing),
                icon: const Icon(Icons.screen_rotation),
                label: const Text('Start packing'),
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
              ListTile(
                leading: const Icon(Icons.video_library_outlined),
                title: const Text('Replay packing photos'),
                onTap: () => context.go(Routes.replay),
              ),
              SwitchListTile(
                key: const Key('announce-items'),
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Say item names'),
                subtitle: const Text('Speak each item as it goes in the bag'),
                value: announce.value ?? true,
                onChanged: announce.hasValue
                    ? ref.read(announceItemsProvider.notifier).set
                    : null,
              ),
              const SizedBox(height: 16),
              Text(
                'Receipts, menus and package labels are read on this device. Confirm each item as you pack.',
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
