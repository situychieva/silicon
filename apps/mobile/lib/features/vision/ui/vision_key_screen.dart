import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/env.dart';
import '../application/vision_providers.dart';

/// Private demo-phone setup (plan item 1): enter the temporary OpenAI key in
/// a masked field. The field is cleared on submit and the key is saved in the
/// phone's Keychain until cleared. Stop mirroring and recording before typing
/// it.
class VisionKeyScreen extends ConsumerStatefulWidget {
  const VisionKeyScreen({super.key});

  @override
  ConsumerState<VisionKeyScreen> createState() => _VisionKeyScreenState();
}

class _VisionKeyScreenState extends ConsumerState<VisionKeyScreen> {
  final _field = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _field.clear();
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final ok = ref.read(apiKeyProvider.notifier).set(_field.text);
    _field.clear();
    setState(() => _error = ok ? null : 'That does not look like an API key.');
  }

  @override
  Widget build(BuildContext context) {
    final env = ref.watch(envProvider);
    final key = ref.watch(apiKeyProvider);
    final text = Theme.of(context).textTheme;
    final live = env.apiMode == ApiMode.live;
    final status = switch (key) {
      ApiKeyState(hasKey: true, builtIn: true) => 'Key built into this app.',
      ApiKeyState(hasKey: true, saved: true) => 'Key saved on this phone.',
      ApiKeyState(hasKey: true) =>
        'Key entered for this session. Not saved yet.',
      ApiKeyState(rejected: true) => 'The key was rejected. Enter it again.',
      _ => 'No key. Receipt scans still work on this device.',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Vision key')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!live)
            Text(
              'This build uses scripted vision (API_MODE=fake). Rebuild with '
              '--dart-define=API_MODE=live to call OpenAI.',
              key: const Key('fake-mode-note'),
              style: text.bodyMedium,
            ),
          if (live) ...[
            Text(
              'Stop screen mirroring and recording before entering the key. '
              'It is saved in this phone\'s Keychain and stays after the app '
              'closes. Use Clear key to remove it.',
              style: text.bodyMedium,
            ),
            const SizedBox(height: 16),
            Text(status, key: const Key('key-status'), style: text.titleSmall),
            const SizedBox(height: 16),
            TextField(
              key: const Key('key-field'),
              controller: _field,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.visiblePassword,
              decoration: InputDecoration(
                labelText: 'OpenAI API key',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('key-save'),
              onPressed: _submit,
              child: const Text('Use key'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('key-clear'),
              onPressed: key.hasKey
                  ? () => ref.read(apiKeyProvider.notifier).clear()
                  : null,
              child: const Text('Clear key'),
            ),
          ],
        ],
      ),
    );
  }
}
