import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/env.dart';
import '../data/api_key_store.dart';
import '../data/openai_vision_client.dart';
import '../data/scripted_vision_client.dart';
import '../domain/vision_client.dart';

/// What the UI may know about the OpenAI key. The key itself never leaves
/// [ApiKeyController].
class ApiKeyState {
  const ApiKeyState({
    this.hasKey = false,
    this.saved = false,
    this.rejected = false,
    this.builtIn = false,
  });

  final bool hasKey;

  /// The key is in the phone's Keychain and will be there after relaunch.
  final bool saved;

  /// The last request returned 401/403. Ask for private re-entry.
  final bool rejected;

  /// The key came from the build (`OPENAI_API_KEY`) and returns on every
  /// launch.
  final bool builtIn;
}

/// Key compiled into a private demo build with
/// `--dart-define-from-file=dart_defines.local.json`. Empty in normal builds.
/// Anyone with the app binary can extract it: demo phones only.
final builtInApiKeyProvider = Provider<String>(
  (ref) => const String.fromEnvironment('OPENAI_API_KEY'),
);

/// Where the key is kept between launches. Tests override this.
final apiKeyStoreProvider = Provider<ApiKeyStore>(
  (ref) => const SecureApiKeyStore(),
);

/// The key found in the store at launch. `main` reads it once before the
/// first frame, so the app never starts in a "no key" state that flips a
/// moment later.
final savedApiKeyProvider = Provider<String?>((ref) => null);

/// Reads the saved key at launch. A storage failure means "no saved key":
/// the packer can still enter one.
Future<String?> loadSavedApiKey(ApiKeyStore store) async {
  try {
    final key = await store.read().timeout(const Duration(seconds: 3));
    return key == null || !ApiKeyController.looksValid(key) ? null : key;
  } catch (_) {
    return null;
  }
}

/// Holds the OpenAI key for calls and keeps it in the phone's secure store
/// (Keychain on iOS) so it survives relaunch. Never written to SQLite,
/// preferences, logs or crash reports. Clear and 401/403 delete it.
class ApiKeyController extends Notifier<ApiKeyState> {
  String? _key;
  Future<void> _storeQueue = Future.value();

  static bool looksValid(String key) =>
      key.length >= 20 && !key.contains(RegExp(r'\s'));

  /// A built-in key wins over one saved on the phone, so rebuilding with a
  /// new key replaces an old one without touching the phone.
  @override
  ApiKeyState build() {
    final builtIn = ref.read(builtInApiKeyProvider).trim();
    if (looksValid(builtIn)) {
      _key = builtIn;
      return const ApiKeyState(hasKey: true, builtIn: true);
    }
    _key = ref.read(savedApiKeyProvider);
    return ApiKeyState(hasKey: _key != null, saved: _key != null);
  }

  /// Returns false for an obviously malformed entry. The key is usable at
  /// once; [ApiKeyState.saved] turns true when the store confirms it.
  bool set(String raw) {
    final key = raw.trim();
    if (!looksValid(key)) return false;
    _key = key;
    state = const ApiKeyState(hasKey: true);
    _persist(
      (store) => store.write(key),
      onSaved: () {
        if (_key == key) state = const ApiKeyState(hasKey: true, saved: true);
      },
    );
    return true;
  }

  void clear() {
    _key = null;
    state = const ApiKeyState();
    _persist((store) => store.delete());
  }

  /// Called by the client on 401/403: drop the key and ask for re-entry.
  void rejected() {
    _key = null;
    state = const ApiKeyState(rejected: true);
    _persist((store) => store.delete());
  }

  String? read() => _key;

  /// Store operations run one at a time in call order, so a quick
  /// set-then-clear cannot leave the old key behind.
  void _persist(
    Future<void> Function(ApiKeyStore store) op, {
    void Function()? onSaved,
  }) {
    final store = ref.read(apiKeyStoreProvider);
    _storeQueue = _storeQueue.then((_) async {
      try {
        await op(store);
        if (ref.mounted) onSaved?.call();
      } catch (_) {
        // Keep the in-memory key working; the status shows it is not saved.
        // The error is not logged: it could echo the value.
      }
    });
  }
}

final apiKeyProvider = NotifierProvider<ApiKeyController, ApiKeyState>(
  ApiKeyController.new,
);

/// `API_MODE=fake` (default): scripted, offline. `API_MODE=live`: local
/// receipts and direct OpenAI calls for frames, labels and menus.
/// A failed live run never falls back to the script.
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
