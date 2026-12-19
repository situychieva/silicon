import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/env.dart';
import '../data/openai_vision_client.dart';
import '../data/scripted_vision_client.dart';
import '../domain/vision_client.dart';

/// What the UI may know about the temporary key. The key itself never
/// leaves [ApiKeyController].
class ApiKeyState {
  const ApiKeyState({this.hasKey = false, this.rejected = false});

  final bool hasKey;

  /// The last request returned 401/403. Ask for private re-entry.
  final bool rejected;
}

/// Holds the temporary OpenAI key in memory only (plan item 1). Never
/// written to SQLite, preferences, logs or crash reports; gone on relaunch.
class ApiKeyController extends Notifier<ApiKeyState> {
  String? _key;

  @override
  ApiKeyState build() => const ApiKeyState();

  /// Returns false for an obviously malformed entry.
  bool set(String raw) {
    final key = raw.trim();
    if (key.length < 20 || key.contains(RegExp(r'\s'))) return false;
    _key = key;
    state = const ApiKeyState(hasKey: true);
    return true;
  }

  void clear() {
    _key = null;
    state = const ApiKeyState();
  }

  /// Called by the client on 401/403: drop the key and ask for re-entry.
  void rejected() {
    _key = null;
    state = const ApiKeyState(rejected: true);
  }

  String? read() => _key;
}

final apiKeyProvider = NotifierProvider<ApiKeyController, ApiKeyState>(
  ApiKeyController.new,
);

/// `API_MODE=fake` (default): scripted, offline. `API_MODE=live`: direct
/// OpenAI calls with the memory-only key. A failed live run never falls back
/// to the script.
final visionClientProvider = Provider<VisionClient>((ref) {
  final env = ref.watch(envProvider);
  switch (env.apiMode) {
    case ApiMode.fake:
      return ScriptedVisionClient();
    case ApiMode.live:
      final keys = ref.read(apiKeyProvider.notifier);
      return OpenAiVisionClient(
        readKey: keys.read,
        onKeyRejected: keys.rejected,
      );
  }
});
