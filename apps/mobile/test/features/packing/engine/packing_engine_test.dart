import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/engine/observation.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';

import 'script.dart';

void main() {
  group('P0 clips (README §11)', () {
    test('1: five distinct products, verified only after the fifth', () {
      final run = Run(order1042());
      for (final p in [cheeseburger, nuggets, pie, cola]) {
        run.pack(p);
      }
      expect(run.of<ItemAdded>(), hasLength(4));
      expect(run.engine.status, OrderStatus.packing);
      expect(run.of<OrderVerified>(), isEmpty);

      run.pack(fries);
      expect(run.of<ItemAdded>(), hasLength(5));
      expect(run.of<OrderVerified>(), hasLength(1));
      expect(run.engine.status, OrderStatus.verified);
      expect(run.open(), isEmpty);
    });

    test('2: wrong drink moved to the bag, then withdrawn', () {
      final run = Run(order1042());
      run.frames(2, hands: [sprite]);
      run.frame(hands: [sprite], overBag: true);
      final wrong = run.open(DiscrepancyKind.wrong);
      expect(wrong, hasLength(1));
      expect(wrong.single.message, 'Sprite 0.5 L is not on this order');

      run.frame(hands: [sprite]); // pulled back from the bag
      run.frames(2); // set aside on the counter

      expect(run.open(), isEmpty);
      expect(run.of<AlertCleared>(), hasLength(1));
      expect(run.of<ItemAdded>(), isEmpty);
    });

    test('3: wrong drink dropped in, then taken out', () {
      final run = Run(order1042());
      run.pack(sprite);
      expect(run.open(DiscrepancyKind.wrong), hasLength(1));
      expect(run.engine.snapshot.extras, {sprite: 1});

      run.frames(2, hands: [sprite], overBag: true); // taken out of the bag
      run.frame(hands: [sprite]); // carried away
      run.frames(2); // set down on the counter
      expect(run.of<ItemRemoved>().single.productId, sprite);
      expect(run.open(), isEmpty);
      expect(run.engine.snapshot.extras, isEmpty);
    });

    test('4: fries forgotten, the packer pauses: reminded once', () {
      final run = Run(order1042());
      for (final p in [cheeseburger, nuggets, pie, cola]) {
        run.pack(p);
      }
      run.wait(const Duration(seconds: 7));
      expect(run.of<MissingReminder>(), isEmpty);
      run.wait(const Duration(seconds: 2));
      expect(
        run.of<MissingReminder>().single.message,
        'French fries still missing',
      );
      run.wait(const Duration(seconds: 20));
      expect(run.of<MissingReminder>(), hasLength(1), reason: 'once per pause');

      run.pack(fries);
      expect(run.engine.status, OrderStatus.verified);
    });

    test('5: an item carried across the bag without going in', () {
      final run = Run(order1042());
      run.frames(2, hands: [cola]);
      run.frame(hands: [cola], overBag: true);
      run.frames(2, hands: [cola]); // past the bag, still held
      run.frames(2); // put down away from the bag
      expect(run.of<ItemAdded>(), isEmpty);
      expect(run.packed(5), 0);
    });

    test('6: the view is blocked for a few seconds: no verification', () {
      final run = Run(order1042());
      for (final p in [cheeseburger, nuggets, pie, cola]) {
        run.pack(p);
      }
      for (var i = 0; i < 8; i++) {
        run.frame(blocked: true);
      }
      final gap = run.open(DiscrepancyKind.visibilityGap);
      expect(gap, hasLength(1));

      run.pack(fries);
      expect(run.engine.status, OrderStatus.blocked);
      expect(run.of<OrderVerified>(), isEmpty);

      run.effects.addAll(run.engine.dismiss(gap.single.id, run.now));
      expect(run.engine.status, OrderStatus.verified);
    });

    test('7: a second Coca-Cola goes in: extra alert', () {
      final run = Run(order1042());
      run.pack(cola);
      expect(run.packed(5), 1);
      // A second bottle from the counter, carried over the bag.
      run.frames(2, hands: [cola]);
      expect(run.packed(5), 1, reason: 'picked up away from the bag');
      run.frame(hands: [cola], overBag: true);
      final extra = run.open(DiscrepancyKind.extra);
      expect(extra, hasLength(1), reason: 'alert before the drop');
      run.frames(2); // dropped in anyway
      expect(run.packed(5), 1);
      expect(run.engine.snapshot.extras, {cola: 1});
      expect(extra.single.lineId, 5);
    });

    test('8: Fanta with a visible label is read once and added after the '
        'drop', () {
      final run = Run(order1044());
      run.frames(2, hands: []);
      run.frame(unknown: true);
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      expect(request.seqs, [run.seq - 1, run.seq]);
      expect(run.engine.status, OrderStatus.blocked, reason: 'check pending');

      run.effects.addAll(
        run.engine.labelResult(
          request.pickupId,
          const LabelMatchedLine(5),
          run.now,
        ),
      );
      expect(run.packed(5), 0, reason: 'a label match alone never counts');

      run.frames(2); // let go over the bag
      expect(run.packed(5), 1);
      expect(run.of<LabelCheckRequested>(), hasLength(1));
    });

    test('8b: the drop happens while the label read is still running', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      run.frames(2); // dropped before the reply
      expect(run.packed(5), 0);
      run.effects.addAll(
        run.engine.labelResult(
          request.pickupId,
          const LabelMatchedLine(5),
          run.now,
        ),
      );
      expect(run.packed(5), 1);
    });

    test('9: size covered: ask the packer, no automatic credit', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      run.effects.addAll(
        run.engine.labelResult(request.pickupId, const LabelUnclear(), run.now),
      );
      run.frames(2);
      final check = run.open(DiscrepancyKind.unknown).single;
      expect(check.message, 'Check the package. Which item did you pack?');
      expect(run.packed(5), 0);
      expect(run.engine.status, OrderStatus.blocked);

      run.effects.addAll(
        run.engine.confirmAdded(check.id, lineId: 5, now: run.now),
      );
      expect(run.packed(5), 1);
      expect(run.open(), isEmpty);
    });

    test('10: Fanta 1 L offered for the 0.5 L line, then withdrawn', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      run.effects.addAll(
        run.engine.labelResult(
          request.pickupId,
          const LabelNotOnOrder('Fanta Orange 1 L'),
          run.now,
        ),
      );
      expect(
        run.open(DiscrepancyKind.wrong).single.message,
        'Fanta Orange 1 L is not on this order',
      );
      run.frame(unknown: true); // pulled back
      run.frames(2);
      expect(run.open(), isEmpty);
      expect(run.packed(5), 0);
    });

    test('11: catalog Sprite on #1044 warns at once, with no second pass', () {
      final run = Run(order1044());
      run.frames(2, hands: [sprite]);
      run.frame(hands: [sprite], overBag: true);
      expect(run.open(DiscrepancyKind.wrong), hasLength(1));
      expect(run.of<LabelCheckRequested>(), isEmpty);
    });
  });

  group('evidence and timing', () {
    test('one frame in hand is not a pickup', () {
      final run = Run(order1042());
      run.frame(hands: [cola], overBag: true);
      run.frames(2);
      expect(run.packed(5), 0);
    });

    test('a failed frame breaks consecutive evidence and never counts as '
        'empty hands', () {
      final run = Run(order1042());
      run.frame(hands: [cola]);
      run.failed();
      run.frame(hands: [cola], overBag: true);
      run.frames(2);
      expect(run.packed(5), 0, reason: 'never two frames in a row in hand');

      run.frames(2, hands: [cola]);
      run.frame(hands: [cola], overBag: true);
      run.failed();
      run.failed();
      expect(run.packed(5), 0, reason: 'timeouts are not a drop');
      run.frames(2);
      expect(run.packed(5), 1);
    });

    test('a late label reply after the four-second deadline is ignored', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      run.wait(const Duration(seconds: 5));
      expect(run.open(DiscrepancyKind.unknown), hasLength(1));
      run.effects.addAll(
        run.engine.labelResult(
          request.pickupId,
          const LabelMatchedLine(5),
          run.now,
        ),
      );
      run.frames(2);
      expect(run.packed(5), 0);
    });

    test('an unknown item with no off-catalog line asks at once', () {
      final run = Run(order1042());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      expect(run.of<LabelCheckRequested>(), isEmpty);
      expect(run.open(DiscrepancyKind.unknown), hasLength(1));
    });

    test('the bag out of sight for over three seconds is a gap', () {
      final run = Run(order1042());
      for (var i = 0; i < 7; i++) {
        run.frame(bagVisible: false);
      }
      expect(run.open(DiscrepancyKind.visibilityGap), isEmpty);
      run.frame(bagVisible: false);
      expect(run.open(DiscrepancyKind.visibilityGap), hasLength(1));
    });

    test('a removed item counts down and is reminded again', () {
      final run = Run(order1042());
      run.pack(cheeseburger);
      run.frames(2, hands: [cheeseburger], overBag: true);
      expect(run.packed(1), 0);
      expect(run.of<ItemRemoved>().single.line?.lineId, 1);
    });
  });

  group('finish and corrections', () {
    test('Finish reports missing lines and blocks verification', () {
      final run = Run(order1042());
      for (final p in [cheeseburger, nuggets, pie, cola]) {
        run.pack(p);
      }
      run.effects.addAll(run.engine.finish(run.now));
      final missing = run.open(DiscrepancyKind.missing).single;
      expect(missing.lineId, 2);
      expect(run.engine.status, OrderStatus.blocked);

      expect(
        () => run.engine.confirmAdded(missing.id, lineId: 1, now: run.now),
        throwsA(isA<CorrectionRejected>()),
        reason: 'a missing check only credits its own line',
      );
      run.effects.addAll(
        run.engine.confirmAdded(missing.id, lineId: 2, now: run.now),
      );
      expect(run.engine.status, OrderStatus.verified);
    });

    test('Finish turns a pending label read into a manual check', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      run.frames(2);
      run.effects.addAll(run.engine.finish(run.now));
      expect(run.open(DiscrepancyKind.unknown), hasLength(1));
      expect(run.engine.hasPendingCheck, isFalse);
    });

    test('“Nothing added” leaves counts unchanged; a check resolves once', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      run.wait(const Duration(seconds: 5));
      final check = run.open(DiscrepancyKind.unknown).single;
      run.effects.addAll(run.engine.confirmNotAdded(check.id, run.now));
      expect(run.packed(5), 0);
      expect(
        () => run.engine.confirmAdded(check.id, lineId: 5, now: run.now),
        throwsA(isA<CorrectionConflict>()),
      );
    });

    test('item checks cannot be dismissed; complete lines cannot be '
        'credited', () {
      final run = Run(order1042());
      run.pack(cola);
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final check = run.open(DiscrepancyKind.unknown).single;
      expect(
        () => run.engine.dismiss(check.id, run.now),
        throwsA(isA<CorrectionRejected>()),
      );
      expect(
        () => run.engine.confirmAdded(check.id, lineId: 5, now: run.now),
        throwsA(isA<CorrectionRejected>()),
      );
    });
  });

  group('restart and interruption', () {
    test('a snapshot round-trips through JSON and resumes counting', () {
      final run = Run(order1044());
      run.pack(cheeseburger);
      run.pack(sprite);
      final json = run.engine.snapshot.toJson();

      final restored = PackingEngine(
        snapshot: EngineSnapshot.fromJson(json),
        catalog: demoCatalog,
        startedAt: run.now,
      );
      expect(restored.lines.first.packed, 1);
      expect(restored.lines.last.productId, isNull);
      expect(restored.openDiscrepancies.single.kind, DiscrepancyKind.wrong);

      // Taking the Sprite out still clears the restored alert.
      var t = run.now;
      // Out of the bag (two frames), carried away, then set down.
      for (var i = 0; i < 5; i++) {
        t = t.add(const Duration(milliseconds: 500));
        restored.observe(
          FrameObservation(
            seq: 100 + i,
            capturedAt: t,
            itemsInHands: i < 3 ? [sprite] : [],
            handOverBag: i < 2,
          ),
        );
      }
      expect(restored.openDiscrepancies, isEmpty);
    });

    test('an interrupted pickup needs a check and a long stop is a gap', () {
      final run = Run(order1042());
      run.frames(2, hands: [cola]);
      run.frame(hands: [cola], overBag: true);
      run.engine.interrupted(run.now);
      expect(
        run.engine.tick(run.now.add(const Duration(seconds: 30))),
        isEmpty,
      );
      final effects = run.engine.resumed(
        run.now.add(const Duration(seconds: 10)),
      );
      final raised = effects.whereType<AlertRaised>().map((a) => a.discrepancy);
      expect(raised.map((d) => d.kind), [
        DiscrepancyKind.unknown,
        DiscrepancyKind.visibilityGap,
      ]);
      expect(run.packed(5), 0, reason: 'partial evidence is discarded');
    });

    test('a late label reply after an interruption is ignored', () {
      final run = Run(order1044());
      run.frame(unknown: true, overBag: true);
      run.frame(unknown: true, overBag: true);
      final request = run.of<LabelCheckRequested>().single;
      run.engine.interrupted(run.now);
      run.engine.resumed(run.now.add(const Duration(seconds: 1)));
      run.engine.labelResult(
        request.pickupId,
        const LabelMatchedLine(5),
        run.now,
      );
      expect(run.packed(5), 0);
      expect(run.open(DiscrepancyKind.unknown), hasLength(1));
    });
  });

  test('missing messages name up to two lines', () {
    OrderLine l(String n) =>
        OrderLine(lineId: 0, productId: 1, name: n, expected: 1);
    expect(
      missingMessage([l('Fries'), l('Pie')]),
      'Fries and Pie still missing',
    );
    expect(
      missingMessage([l('Fries'), l('Pie'), l('Cola'), l('Nuggets')]),
      'Fries, Pie and 2 more still missing',
    );
  });
}
