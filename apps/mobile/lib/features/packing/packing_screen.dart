import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';

/// Placeholder for the landscape packing layout. Lets us check the chest
/// mount's orientation and screen visibility early. The camera arrives in PR #8.
class PackingScreen extends StatelessWidget {
  const PackingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Row(
          children: [
            const Expanded(
              child: Center(
                child: Text(
                  'LIVE CAMERA',
                  style: TextStyle(color: Colors.white54, fontSize: 24),
                ),
              ),
            ),
            Expanded(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'REMAINING',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const Spacer(),
                    OutlinedButton(
                      key: const Key('exit-packing'),
                      onPressed: () => context.go(Routes.home),
                      child: const Text('Exit packing mode'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
