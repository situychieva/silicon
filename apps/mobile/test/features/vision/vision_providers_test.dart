import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/app/env.dart';
import 'package:packcheck/features/vision/application/vision_providers.dart';
import 'package:packcheck/features/vision/data/api_key_store.dart';
import 'package:packcheck/features/vision/data/openai_vision_client.dart';
import 'package:packcheck/features/vision/data/scripted_vision_client.dart';
import 'package:packcheck/features/vision/domain/vision_client.dart';

const _key = 'sk-test-0123456789abcdefghij';

ProviderContainer container(
  ApiMode mode, {
  ApiKeyStore? store,
  String? savedKey,
  String builtInKey = '',
}) => ProviderContainer(
  overrides: [
    envProvider.overrideWithValue(
      Env(apiMode: mode, apiBaseUrl: Uri.parse('http://localhost:8000')),
    ),
    apiKeyStoreProvider.overrideWithValue(store ?? MemoryApiKeyStore()),
    savedApiKeyProvider.overrideWithValue(savedKey),
    builtInApiKeyProvider.overrideWithValue(builtInKey),
  ],
);

/// Lets queued store writes and deletes finish.
Future<void> settle() => Future<void>.delayed(Duration.zero);

class _BrokenStore implements ApiKeyStore {
  @override
  Future<String?> read() => throw StateError('keychain locked');
  @override
  Future<void> write(String key) => throw StateError('keychain locked');
  @override
  Future<void> delete() => throw StateError('keychain locked');
}

void main() {
  test('fake mode uses the scripted client, live mode the direct one', () {
    final fake = container(ApiMode.fake);
    final live = container(ApiMode.live);
    addTearDown(fake.dispose);
    addTearDown(live.dispose);
    expect(fake.read(visionClientProvider), isA<ScriptedVisionClient>());
    expect(live.read(visionClientProvider), isA<OpenAiVisionClient>());
  });

  test('the key is validated, used by the client and can be cleared', () {
    final c = container(ApiMode.live);
    addTearDown(c.dispose);
    final keys = c.read(apiKeyProvider.notifier);

    expect(keys.set('  short '), isFalse);
    expect(c.read(apiKeyProvider).hasKey, isFalse);

    expect(keys.set(' $_key '), isTrue);
    expect(c.read(apiKeyProvider).hasKey, isTrue);
    expect(keys.read(), _key);
    final client = c.read(visionClientProvider) as OpenAiVisionClient;
    expect(client.readKey(), _key);

    client.onKeyRejected!();
    expect(keys.read(), isNull);
    expect(c.read(apiKeyProvider).rejected, isTrue);

    keys
      ..set(_key)
      ..clear();
    expect(keys.read(), isNull);
    expect(c.read(apiKeyProvider).hasKey, isFalse);
  });

  test('an entered key is saved and comes back after relaunch', () async {
    final store = MemoryApiKeyStore();
    final first = container(ApiMode.live, store: store);
    addTearDown(first.dispose);
    first.read(apiKeyProvider.notifier).set(_key);
    expect(first.read(apiKeyProvider).saved, isFalse);
    await settle();
    expect(store.value, _key);
    expect(first.read(apiKeyProvider).saved, isTrue);

    final relaunched = container(
      ApiMode.live,
      store: store,
      savedKey: await loadSavedApiKey(store),
    );
    addTearDown(relaunched.dispose);
    expect(relaunched.read(apiKeyProvider).hasKey, isTrue);
    expect(relaunched.read(apiKeyProvider).saved, isTrue);
    expect(relaunched.read(apiKeyProvider.notifier).read(), _key);
  });

  test('clear and a rejected key delete the saved copy', () async {
    final store = MemoryApiKeyStore(_key);
    final c = container(ApiMode.live, store: store, savedKey: _key);
    addTearDown(c.dispose);
    final keys = c.read(apiKeyProvider.notifier);

    keys.clear();
    await settle();
    expect(store.value, isNull);

    keys.set(_key);
    await settle();
    expect(store.value, _key);
    keys.rejected();
    await settle();
    expect(store.value, isNull);
  });

  test('set then clear in quick succession leaves nothing saved', () async {
    final store = MemoryApiKeyStore();
    final c = container(ApiMode.live, store: store);
    addTearDown(c.dispose);
    c.read(apiKeyProvider.notifier)
      ..set(_key)
      ..clear();
    await settle();
    expect(store.value, isNull);
    expect(c.read(apiKeyProvider).saved, isFalse);
  });

  test('a failing store keeps the key usable for this session', () async {
    expect(await loadSavedApiKey(_BrokenStore()), isNull);
    final c = container(ApiMode.live, store: _BrokenStore());
    addTearDown(c.dispose);
    expect(c.read(apiKeyProvider.notifier).set(_key), isTrue);
    await settle();
    expect(c.read(apiKeyProvider).hasKey, isTrue);
    expect(c.read(apiKeyProvider).saved, isFalse);
    expect(c.read(apiKeyProvider.notifier).read(), _key);
  });

  test('a malformed saved value is ignored at launch', () async {
    expect(await loadSavedApiKey(MemoryApiKeyStore('not a key')), isNull);
  });

  test('a built-in key is used at launch and wins over a saved one', () {
    const builtIn = 'sk-proj-builtin-0123456789abcdef';
    final c = container(
      ApiMode.live,
      store: MemoryApiKeyStore(_key),
      savedKey: _key,
      builtInKey: builtIn,
    );
    addTearDown(c.dispose);
    expect(c.read(apiKeyProvider).hasKey, isTrue);
    expect(c.read(apiKeyProvider).builtIn, isTrue);
    final client = c.read(visionClientProvider) as OpenAiVisionClient;
    expect(client.readKey(), builtIn);
  });

  test('scripted client replays frames and failures in order', () async {
    final client = ScriptedVisionClient(
      frames: [
        const FrameReport(itemsInHands: [7]),
        const VisionFailure(VisionFailureKind.timeout),
      ],
    );
    final jpeg = Uint8List(0);
    expect(
      (await client.observeFrame(
        jpeg: jpeg,
        references: const [],
      )).value.itemsInHands,
      [7],
    );
    await expectLater(
      client.observeFrame(jpeg: jpeg, references: const []),
      throwsA(isA<VisionFailure>()),
    );
    expect(
      (await client.observeFrame(
        jpeg: jpeg,
        references: const [],
      )).value.itemsInHands,
      isEmpty,
    );
    expect(client.calls['frame'], 3);
  });
}
