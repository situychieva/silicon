import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';

import '../../../support/bag_scene.dart';
import 'script.dart';

const fanta = (productId: null, lineId: 5, label: 'Fanta Orange 0.5 L');

void main() {
  group('P0 clips (README §11), synthetic camera frames', () {
    test('1: five distinct products, verified only after the fifth', () {
      final run = Run(order1042());
      for (final id in [cheeseburger, nuggets, pie, cola]) {
        run.pack(id);
      }
      expect(run.of<ItemAdded>(), hasLength(4));
      expect(run.engine.status, OrderStatus.packing);
      run.hold(fries);
      run.play(entry.sublist(0, entry.length - 1));
      expect(run.of<OrderVerified>(), isEmpty);
      run.frame(Pose.settled);
      expect(run.of<ItemAdded>(), hasLength(5));
      expect(run.of<OrderVerified>(), hasLength(1));
      expect(run.engine.status, OrderStatus.verified);
    });

    test(
      '2: wrong drink warns on approach until put back and acknowledged',
      () {
        final run = Run(order1042())..hold(sprite);
        expect(run.open(), isEmpty);
        run.frame(Pose.near);
        final alert = run.open().single;
        expect(alert.message, 'Sprite 0.5 L is not on this order');
        run.play([Pose.held, Pose.beside]);
        expect(run.engine.canTrack, isFalse);
        run.effects.addAll(run.engine.confirmNotAdded(alert.id, run.now));
        expect(run.open(), isEmpty);
        expect(run.of<AlertCleared>(), hasLength(1));
        expect(run.of<ItemAdded>(), isEmpty);
      },
    );

    test('3: wrong item blocks new deposits until removal is confirmed', () {
      final run = Run(order1042())
        ..pack(sprite)
        ..pack(cola);
      final alert = run.open(DiscrepancyKind.wrong).single;
      expect(run.engine.snapshot.packedUnits, 0);
      run.engine.confirmNotAdded(alert.id, run.now);
      run.pack(cola);
      expect(run.packed(5), 1);
    });

    test('4: idle shows one reminder, then the last deposit verifies', () {
      final run = Run(order1042());
      for (final id in [cheeseburger, nuggets, pie, cola]) {
        run.pack(id);
      }
      run.idle(79);
      expect(run.of<MissingReminder>(), isEmpty);
      run.idle(100);
      expect(
        run.of<MissingReminder>().single.message,
        'French fries still missing',
      );
      run.pack(fries);
      expect(run.engine.status, OrderStatus.verified);
    });

    test('5: carried across the opening or set beside the bag', () {
      final run = Run(order1042())..hold(cola);
      run.play([Pose.near, Pose.held, Pose.beside, Pose.empty]);
      run.hold(cola);
      run.frame(Pose.beside);
      expect(run.of<ItemAdded>(), isEmpty);
      expect(run.engine.status, OrderStatus.blocked);
    });

    test('6: camera interruption over three seconds blocks further credit', () {
      final run = Run(order1042());
      for (final id in [cheeseburger, nuggets, pie, cola]) {
        run.pack(id);
      }
      run.engine.interrupted(run.now);
      run.now = run.now.add(const Duration(seconds: 4));
      run.engine.resumed(run.now);
      final gap = run.open(DiscrepancyKind.visibilityGap).single;
      run.pack(fries);
      expect(run.engine.status, OrderStatus.blocked);
      expect(run.packed(2), 0);
      run.engine.dismiss(gap.id, run.now);
      run.pack(fries);
      expect(run.engine.status, OrderStatus.verified);
    });

    test('7: an extra bottle warns before the drop, never credits twice', () {
      final run = Run(order1042())
        ..pack(cola)
        ..hold(cola)
        ..frame(Pose.near);
      expect(run.open(DiscrepancyKind.extra).single.lineId, 5);
      run.play(entry.skip(1).toList());
      expect(run.packed(5), 1);
      expect(run.engine.canTrack, isFalse);
    });

    test('8: off-catalog two-view identity still requires a deposit', () {
      final run = Run(order1044())
        ..hold()
        ..identify(fanta);
      expect(run.packed(5), 0);
      run.play(entry);
      expect(run.packed(5), 1);
    });

    test('8b: a late label never attaches to a different frame', () {
      final run = Run(order1044())..hold();
      final held = run.now;
      run.play(entry);
      run.identify(fanta, at: held);
      run.play(entry);
      expect(run.packed(5), 0);
      expect(run.engine.hasPendingCheck, isFalse);
    });

    test('9: unreadable size stays missing until manual Review', () {
      final run = Run(order1044())
        ..hold()
        ..play(entry);
      expect(run.packed(5), 0);
      run.engine.finish(run.now);
      final check = run
          .open(DiscrepancyKind.missing)
          .singleWhere((d) => d.lineId == 5);
      run.engine.confirmAdded(check.id, lineId: 5, now: run.now);
      expect(run.packed(5), 1);
    });

    test(
      '10: different size warns and requires confirmation without credit',
      () {
        final run = Run(order1044())
          ..hold()
          ..identify((
            productId: null,
            lineId: null,
            label: 'Fanta Orange 1 L',
          ));
        run.frame(Pose.near);
        expect(
          run.open().single.message,
          'Fanta Orange 1 L is not on this order',
        );
        run.frame(Pose.held);
        run.engine.confirmNotAdded(run.open().single.id, run.now);
        expect(run.open(), isEmpty);
        expect(run.packed(5), 0);
      },
    );

    test('11: catalog Sprite alerts on the first approach on #1044', () {
      final run = Run(order1044())
        ..hold(sprite)
        ..frame(Pose.near);
      expect(run.open(DiscrepancyKind.wrong), hasLength(1));
      expect(run.now.difference(t0), lessThan(const Duration(seconds: 5)));
    });
  });

  group('continuity and duplicate protection', () {
    for (final poses in [
      [Pose.near, Pose.empty],
      [Pose.near, Pose.blocked, Pose.empty],
      [Pose.rim, Pose.crossing, Pose.settled],
      [Pose.rim, Pose.crossing, Pose.released, Pose.empty],
      [Pose.near, Pose.released, Pose.settled],
      [Pose.crossing, Pose.released, Pose.settled],
      [Pose.rim, Pose.crossing, Pose.lifted, Pose.released, Pose.settled],
    ]) {
      test('ambiguous transfer requires review: $poses', () {
        final run = Run(order1042())
          ..hold(cola)
          ..play(poses)
          ..frame(Pose.blocked);
        expect(run.packed(5), 0);
        expect(run.open().single.kind, DiscrepancyKind.unknown);
      });
    }

    test('a failed frame, stalled camera or second hand breaks evidence', () {
      for (final mode in [0, 1, 2]) {
        final run = Run(order1042())
          ..hold(cola)
          ..frame(Pose.near);
        if (mode == 0) run.frame(Pose.blocked);
        if (mode == 1) run.engine.tick(run.now.add(const Duration(seconds: 1)));
        if (mode == 2) {
          run.now = run.now.add(const Duration(milliseconds: 100));
          run.engine.observe(
            capture(run.now, otherHands: [const Box(103, 45, 20, 30)]),
          );
        }
        run.play(entry);
        expect(run.open().single.kind, DiscrepancyKind.unknown);
        expect(run.packed(5), 0);
      }
    });

    test('same timestamp, held product and conflicting labels never add', () {
      final run = Run(order1042())
        ..hold(cola)
        ..idle(10, pose: Pose.held);
      run.engine.observe(scene(run.now, Pose.empty));
      expect(run.open(), isEmpty);
      run.identify((productId: sprite, lineId: null, label: 'Sprite'));
      run.play(entry);
      expect(run.open().single.kind, DiscrepancyKind.unknown);
      expect(run.packed(5), 0);
    });

    test(
      'only manual Review can remove one credited unit and permit repacking',
      () {
        final run = Run(order1042())..pack(cheeseburger);
        expect(
          () => run.engine.removeOne(1, run.now),
          throwsA(isA<CorrectionRejected>()),
        );
        run.play([Pose.crossing, Pose.lifted, Pose.held]);
        expect(run.packed(1), 1);
        run.engine.finish(run.now);
        run.effects.addAll(run.engine.removeOne(1, run.now));
        expect(run.packed(1), 0);
        expect(run.of<ItemRemoved>().single.line.lineId, 1);
        expect(
          () => run.engine.removeOne(1, run.now),
          throwsA(isA<CorrectionRejected>()),
        );
        for (final d in run.open()) {
          run.engine.confirmNotAdded(d.id, run.now);
        }
        run.pack(cheeseburger);
        expect(run.packed(1), 1);
      },
    );

    test(
      'two identical units require two transfers and a fresh clear interval',
      () {
        const order = EngineSnapshot(
          orderNumber: 'two',
          lines: [
            OrderLine(
              lineId: 1,
              productId: cola,
              name: 'Coca-Cola',
              variant: '0.5 L',
              expected: 2,
            ),
          ],
        );
        final run = Run(order)
          ..pack(cola)
          ..idle(30, pose: Pose.settled);
        expect(run.packed(1), 1);
        run.pack(cola);
        expect(run.of<ItemAdded>(), hasLength(2));
        expect(run.engine.status, OrderStatus.verified);
        final duplicate = Run(order)
          ..pack(cola)
          ..pack(cola);
        expect(duplicate.packed(1), 1);
        expect(duplicate.open().single.kind, DiscrepancyKind.unknown);
      },
    );

    test('a second hand blocks a final verification', () {
      final run = Run(order1042());
      for (final id in [cheeseburger, nuggets, pie, cola]) {
        run.pack(id);
      }
      run.hold(fries);
      run.now = run.now.add(const Duration(milliseconds: 100));
      run.engine.observe(
        capture(run.now, otherHands: [const Box(103, 45, 20, 30)]),
      );
      run.play(entry);
      expect(run.engine.snapshot.packedUnits, 4);
      expect(run.engine.status, OrderStatus.blocked);
      expect(run.open().single.kind, DiscrepancyKind.unknown);
    });
  });

  group('manual review and recovery', () {
    test('idle frames do not require a visible bag', () {
      final run = Run(order1042())..idle(50, pose: Pose.blocked);
      expect(run.open(), isEmpty);
      run.pack(cola);
      expect(run.packed(5), 1);
    });

    test(
      'finish reports missing lines and allows only the matching correction',
      () {
        final run = Run(order1042());
        for (final id in [cheeseburger, nuggets, pie, cola]) {
          run.pack(id);
        }
        run.engine.finish(run.now);
        final check = run.open(DiscrepancyKind.missing).single;
        expect(check.lineId, 2);
        expect(
          () => run.engine.confirmAdded(check.id, lineId: 1, now: run.now),
          throwsA(isA<CorrectionRejected>()),
        );
        run.engine.confirmAdded(check.id, lineId: 2, now: run.now);
        expect(run.engine.status, OrderStatus.verified);
      },
    );

    test('finish invalidates pending evidence, checks resolve only once', () {
      final run = Run(order1044())
        ..pack(cheeseburger)
        ..identify(fanta)
        ..frame(Pose.near);
      final at = run.now;
      run.engine.finish(at);
      expect(run.engine.hasPendingCheck, isFalse);
      final check = run.open(DiscrepancyKind.unknown).single;
      expect(
        () => run.engine.dismiss(check.id, at),
        throwsA(isA<CorrectionRejected>()),
      );
      expect(
        () => run.engine.confirmAdded(check.id, lineId: 1, now: at),
        throwsA(isA<CorrectionRejected>()),
      );
      run.engine.confirmNotAdded(check.id, at);
      expect(
        () => run.engine.confirmNotAdded(check.id, at),
        throwsA(isA<CorrectionConflict>()),
      );
      run.identify(fanta, at: at);
      expect(run.packed(5), 0);
    });

    test('restored wrong item warnings require explicit resolution', () {
      final run = Run(order1044())
        ..pack(cheeseburger)
        ..pack(sprite);
      final restored = PackingEngine(
        snapshot: EngineSnapshot.fromJson(run.engine.snapshot.toJson()),
        catalog: demoCatalog,
        startedAt: run.now,
      );
      expect(restored.lines.first.packed, 1);
      expect(restored.lines.last.productId, isNull);
      restored.observe(scene(run.now, Pose.empty));
      final alert = restored.openDiscrepancies.single;
      expect(alert.kind, DiscrepancyKind.wrong);
      restored.confirmNotAdded(alert.id, run.now);
      expect(restored.snapshot.extras, isEmpty);
    });

    test(
      'an interrupted pickup needs a check, a long stop also needs a gap',
      () {
        final run = Run(order1044())
          ..identify(fanta)
          ..frame(Pose.near);
        run.engine.interrupted(run.now);
        expect(
          run.engine.tick(run.now.add(const Duration(seconds: 30))),
          isEmpty,
        );
        run.engine.resumed(run.now.add(const Duration(seconds: 10)));
        expect(run.open().map((d) => d.kind), [
          DiscrepancyKind.unknown,
          DiscrepancyKind.visibilityGap,
        ]);
        run.identify(fanta);
        expect(run.packed(5), 0);
      },
    );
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
