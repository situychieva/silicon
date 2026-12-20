import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';

import '../../support/bag_scene.dart';
import 'engine/script.dart';

class _Run {
  final engine = PackingEngine(
    snapshot: order1042(),
    catalog: demoCatalog,
    startedAt: t0,
  );
  var now = t0;
  final effects = <PackingEffect>[];

  void start({int product = cola}) {
    final f = capture(now);
    expect(f.rim?.edges[80], 110);

    effects.addAll(
      engine.observe(
        f,
        match: (
          at: now,
          region: packageRegion,
          item: (
            productId: product,
            lineId: engine.lineForProduct(product)?.lineId,
            label: demoCatalog[product]!.label,
          ),
        ),
      ),
    );
    expect(engine.hasPendingCheck, isTrue);
  }

  void frame({
    Box? parcel = behind,
    Box? glove = lowered,
    bool lip = true,
    bool segment = true,
  }) {
    now = now.add(const Duration(milliseconds: 100));
    effects.addAll(
      engine.observe(
        capture(now, parcel: parcel, glove: glove, lip: lip, segment: segment),
      ),
    );
  }

  void lower({bool segment = true}) {
    frame(parcel: held, glove: grip, segment: segment);
    frame(parcel: held, glove: grip, segment: segment);
    frame(parcel: const Box(60, 75, 38, 35), segment: segment);
    frame(segment: segment);
  }

  void release() {
    frame(glove: withdrawn, segment: false);
    frame(glove: null);
    frame(glove: null);
  }

  int get added => effects.whereType<ItemAdded>().length;
}

void main() {
  test('holding above the opening does not start the release deadline', () {
    final run = _Run()..start();
    for (var i = 0; i < 50; i++) {
      run.frame(parcel: held, glove: grip);
    }
    expect(run.added, 0);
    expect(run.engine.openDiscrepancies, isEmpty);
    run.lower();
    run.release();
    expect(run.added, 1);
  });

  test('the same grip at the rim without a release requires review', () {
    final run = _Run()
      ..start()
      ..lower();
    for (var i = 0; i < 42; i++) {
      run.frame();
    }
    expect(run.added, 0);
    expect(run.engine.openDiscrepancies.single.kind, DiscrepancyKind.unknown);
  });

  test('a close-up deposit needs visible retreat and a settled remnant', () {
    final run = _Run()
      ..start()
      ..lower();
    expect(run.engine.approaching, isTrue);
    expect(run.added, 0);
    run.frame(glove: withdrawn, segment: false);
    run.frame(glove: null);
    expect(run.added, 0);
    run.frame(glove: null);
    run.frame(glove: null);
    expect(run.added, 1);
    expect(run.engine.hasPendingCheck, isFalse);
  });
  test(
    'a shrinking parcel alone or a disappearing hand never proves release',
    () {
      final noHand = _Run()
        ..start()
        ..lower(segment: false)
        ..release();
      expect(noHand.added, 0);
      final hidden = _Run()
        ..start()
        ..lower();
      for (var i = 0; i < 5; i++) {
        hidden.frame(glove: null);
      }
      expect(hidden.added, 0);
    },
  );
  test('lifting the package out again cannot earn credit', () {
    final run = _Run()
      ..start()
      ..lower();
    run.frame(parcel: const Box(60, 75, 38, 35), glove: withdrawn);
    run.frame(parcel: held, glove: grip);
    run.release();
    expect(run.added, 0);
  });
  test('loss of either the lip or parcel sends the transfer to review', () {
    for (final obstruction in [true, false]) {
      final run = _Run()
        ..start()
        ..lower();
      run.frame(lip: obstruction, parcel: obstruction ? null : behind);
      run.release();
      expect(run.added, 0);
      expect(run.engine.openDiscrepancies.single.kind, DiscrepancyKind.unknown);
    }
  });
  test('a visible fold cannot sustain an absent bag indefinitely', () {
    final run = _Run()..start();
    for (var i = 1; i <= 7; i++) {
      run.now = run.now.add(const Duration(milliseconds: 100));
      run.engine.observe(capture(run.now, bagScore: 0));
      expect(run.engine.hasPendingCheck, i <= 6);
    }
    expect(run.engine.openDiscrepancies.single.kind, DiscrepancyKind.unknown);
    expect(run.added, 0);
  });

  test('wrong close-up warns on approach and never credits a line', () {
    final run = _Run()
      ..start(product: sprite)
      ..lower();
    expect(run.engine.openDiscrepancies.single.kind, DiscrepancyKind.wrong);
    run.release();
    expect(run.added, 0);
    expect(run.engine.canTrack, isFalse);
  });
}
