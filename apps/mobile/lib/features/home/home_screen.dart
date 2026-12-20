import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            shrinkWrap: true,
            children: [
              const SizedBox(height: 16),
              const Center(child: PackLogoBadge(size: 72)),
              const SizedBox(height: 18),
              const Center(child: PackLogo(scale: 1.2)),
              const SizedBox(height: 10),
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
              const SizedBox(height: 16),
              Text(
                const bool.fromEnvironment('MOBILECLIP')
                    ? 'Receipts and menus are read on this device. Center one photographed item at a time for MobileCLIP. Tap Review for other items.'
                    : 'Receipts and menus are read on this device. Tap Review to confirm each packed item.',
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
