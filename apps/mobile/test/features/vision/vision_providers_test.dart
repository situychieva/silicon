import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/app/env.dart';
import 'package:packcheck/features/vision/application/vision_providers.dart';
import 'package:packcheck/features/vision/data/openai_vision_client.dart';
import 'package:packcheck/features/vision/data/scripted_vision_client.dart';
import 'package:packcheck/features/vision/domain/vision_client.dart';

ProviderContainer container(ApiMode mode) => ProviderContainer(
  overrides: [
    envProvider.overrideWithValue(
      Env(apiMode: mode, apiBaseUrl: Uri.parse('http://localhost:8000')),
    ),
  ],
);

void main() {
  test('fake mode uses the scripted client, live mode the direct one', () {
    final fake = container(ApiMode.fake);
    final live = container(ApiMode.live);
    addTearDown(fake.dispose);
    addTearDown(live.dispose);
    expect(fake.read(visionClientProvider), isA<ScriptedVisionClient>());
    expect(live.read(visionClientProvider), isA<OpenAiVisionClient>());
  });

  test('the key lives only in the controller and can be cleared', () {
    final c = container(ApiMode.live);
    addTearDown(c.dispose);
    final keys = c.read(apiKeyProvider.notifier);

    expect(keys.set('  short '), isFalse);
    expect(c.read(apiKeyProvider).hasKey, isFalse);

    expect(keys.set(' sk-test-0123456789abcdefghij '), isTrue);
    expect(c.read(apiKeyProvider).hasKey, isTrue);
    expect(keys.read(), 'sk-test-0123456789abcdefghij');
    final client = c.read(visionClientProvider) as OpenAiVisionClient;
    expect(client.readKey(), 'sk-test-0123456789abcdefghij');

    client.onKeyRejected!();
    expect(keys.read(), isNull);
    expect(c.read(apiKeyProvider).rejected, isTrue);

    keys
      ..set('sk-test-0123456789abcdefghij')
      ..clear();
    expect(keys.read(), isNull);
    expect(c.read(apiKeyProvider).hasKey, isFalse);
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
