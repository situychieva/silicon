import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/application/speech_queue.dart';

class _FakeSpeaker implements Speaker {
  final log = <String>[];
  @override
  Future<void> speak(String words) async => log.add(words);
  @override
  Future<void> stop() async => log.add('<stop>');
}

void main() {
  late _FakeSpeaker speaker;
  late SpeechQueue queue;
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    speaker = _FakeSpeaker();
    queue = SpeechQueue(
      () async => speaker,
      startTimeout: const Duration(milliseconds: 50),
      perCharacter: Duration.zero,
    );
  });
  tearDown(() => queue.close());

  Future<void> finish() async {
    queue
      ..started()
      ..ended();
    await settle();
  }

  test('a warning cuts off an item name at once', () async {
    queue.add(Cue.added, 'Cola, 1 of 2', null);
    await settle();
    queue.started();
    queue.add(Cue.warning, 'Wrong item. Take it out.', null);
    await settle();
    expect(speaker.log, ['Cola, 1 of 2', '<stop>', 'Wrong item. Take it out.']);
    expect(queue.current, Cue.warning);
  });

  test(
    'an item name waits for a warning and only the newest is said',
    () async {
      queue.add(Cue.warning, 'Wrong item.', null);
      await settle();
      queue.started();
      queue.add(Cue.added, 'Cola, 1 of 2', null);
      queue.add(Cue.added, 'Cola, 2 of 2', null);
      await settle();
      expect(speaker.log, ['Wrong item.']);
      await finish();
      expect(speaker.log, ['Wrong item.', 'Cola, 2 of 2']);
    },
  );

  test('the late cancel of a cut-off phrase does not end the next', () async {
    queue.add(Cue.added, 'Cola', null);
    await settle();
    queue.started();
    queue.add(Cue.warning, 'Wrong item.', null);
    queue.add(Cue.speech, 'Fries is missing', null);
    await settle();
    queue.ended(); // The cancel for "Cola" arrives after the warning was sent.
    await settle();
    expect(queue.current, Cue.warning);
    expect(speaker.log.last, 'Wrong item.');
    await finish();
    expect(speaker.log.last, 'Fries is missing');
  });

  test('order verified drops stale warnings and cuts in', () async {
    queue.add(Cue.warning, 'Extra Cola.', null);
    await settle();
    queue.started();
    queue.add(Cue.speech, 'Fries is missing', null);
    queue.add(Cue.speech, 'Fries is missing', null);
    expect(queue.waiting, 1);
    queue.add(Cue.verified, 'Order verified. Seal the bag.', null);
    await settle();
    expect(speaker.log, [
      'Extra Cola.',
      '<stop>',
      'Order verified. Seal the bag.',
    ]);
    expect(queue.waiting, 0);
  });

  test('a phrase that never starts is skipped after the timeout', () async {
    queue.add(Cue.speech, 'Order 7. One item.', null);
    queue.add(Cue.speech, 'Fries is missing', null);
    await settle();
    expect(speaker.log, ['Order 7. One item.']);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(speaker.log, ['Order 7. One item.', 'Fries is missing']);
  });

  test('the engine is opened once even when phrases arrive together', () async {
    var opened = 0;
    queue = SpeechQueue(() async {
      opened++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return speaker;
    }, startTimeout: const Duration(milliseconds: 1));
    queue.add(Cue.speech, 'One', null);
    queue.add(Cue.warning, 'Two', null);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(opened, 1);
  });
}
