import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/capture.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';

import '../../support/scripted_vision_client.dart';

import 'package:packcheck/features/vision/domain/vision_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late PackingStore store;
  late PackingSession session;
  late ScriptedVisionClient client;
  late List<Cue> cues;
  late List<String> words;
  final jpeg = Uint8List(3);
  const held = FrameReport(itemsInHands: [1], handOverBag: true);
  const unknown = FrameReport(unknownItemInHands: true, handOverBag: true);
  const empty = FrameReport();
  Future<void> start({bool replay = false}) async {
    session = PackingSession(store, client, (cue, said, _) {
      cues.add(cue);
      words.add(said);
    }, replay: replay);
    await session.load();
  }

  Future<void> frames(List<Object> frames) async {
    client.queueFrames(frames);
    for (final _ in frames) {
      await session.frame(jpeg, DateTime.now());
    }
    await session.saved;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('packing_session');
    store = await PackingStore.open(
      databaseFactoryFfi,
      inMemoryDatabasePath,
      root,
    );
    await File('${root.path}/burger.jpg')
        .writeAsBytes(img.encodeJpg(img.Image(width: 32, height: 32)));
    await store.saveCatalog('Cafe', [
      Product(name: 'Cheeseburger', photo: 'burger.jpg'),
      Product(name: 'French fries'),
    ]);
    client = ScriptedVisionClient();
    cues = [];
    words = [];
    await start();
  });
  tearDown(() async {
    session.dispose();
    await session.saved;
    await store.db.close();
    await root.delete(recursive: true);
  });

  const pair = FrameReport(itemsInHands: [1, 1], handOverBag: true);
  test('each item put in the bag is named with its count', () async {
    await session.manual('97', {1: 2, 2: 1});
    words.clear();
    const away = FrameReport(itemsInHands: [1]);
    await frames([away, held, held, empty, empty]);
    await frames([away, held, held, empty, empty]);
    expect(words, ['Cheeseburger, 1 of 2', 'Cheeseburger, 2 of 2']);
    expect(cues.where((c) => c == Cue.added), hasLength(2));
  });
  test('two reported units held together credit two ordered units', () async {
    await session.manual('98', {1: 2});
    await frames([pair, pair, held, held]);
    expect(session.lines.single.packed, 1);
    await frames([empty, empty]);
    expect(session.view, isA<VerifiedView>());
  });
  test('an extra unit in the same pickup blocks verification', () async {
    await session.manual('99', {1: 1});
    await frames([pair, pair, empty, empty]);
    expect(session.checks.single.kind, DiscrepancyKind.extra);
    expect(session.lines.single.packed, 1);
  });
  test('stale vision pauses counting and requires a bag check', () async {
    await session.manual('100', {1: 1});
    await session.frame(
      jpeg,
      DateTime.now().subtract(const Duration(seconds: 6)),
    );
    expect(session.canAnalyze, isFalse);
    expect(session.checks.single.kind, DiscrepancyKind.visibilityGap);
    expect(session.lines.single.packed, 0);
  });
  test('Finish is cleared by subsequent visual evidence', () async {
    await session.manual('101', {1: 1});
    session.finish();
    expect(session.checks.single.kind, DiscrepancyKind.missing);
    await frames([held, held, empty, empty]);
    expect(session.view, isA<VerifiedView>());
  });
  test(
    'an interrupted pickup can be reconciled without reconnecting',
    () async {
      await session.manual('102', {1: 1});
      await frames([
        held,
        held,
        const VisionFailure(VisionFailureKind.network),
      ]);
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    },
  );
  test('late observations cannot change a recovered order', () async {
    session.dispose();
    client = ScriptedVisionClient(
      frames: const [held, held, empty, empty],
      latency: const Duration(milliseconds: 10),
    );
    await start();
    await session.manual('103', {1: 1});
    final calls = [
      for (int i = 0; i < 5; i++) session.frame(jpeg, DateTime.now()),
    ];
    expect(session.outstanding, 4);
    session.pause('offline');
    session.resume();
    await Future.wait(calls);
    expect(session.lines.single.packed, 0);
    expect(session.outstanding, 0);
    expect(client.calls['frame'], 4);
  });
  test(
    'refuses catalog changes mid-order and restores the old catalog',
    () async {
      await session.manual('104', {1: 1});
      await expectLater(store.saveCatalog('New name', []), throwsStateError);
      expect((await store.products()).first.name, 'Cheeseburger');
    },
  );
  test(
    'receipt through verification, reset lock and restart deduplication',
    () async {
      client.receipt = const ReceiptRead(
        orderNumber: '1042',
        lines: [
          ReceiptLine(
            printedName: 'Cheeseburger',
            quantity: 1,
            match: ReceiptLineMatch.catalog,
            productId: 1,
          ),
        ],
      );
      await session.frame(jpeg, DateTime.now());
      expect(client.calls, isEmpty);
      await Future.wait([
        session.scan(() async => jpeg),
        session.scan(() async => jpeg),
      ]);
      expect(client.calls['receipt'], 1);
      expect(session.references, hasLength(2));
      expect(session.references.first.packagingJpeg, isNotEmpty);
      expect(session.references.last.packagingJpeg, isNull);
      expect(cues, [Cue.speech]);
      await frames([held, held, empty, empty]);
      expect(session.view, isA<VerifiedView>());
      expect(session.canScan, isFalse);
      expect(cues, [Cue.speech, Cue.added, Cue.verified]);
      expect(
        (await store.orders(active: false)).single.snapshot.packedUnits,
        1,
      );
      session.dispose();
      await start();
      await session.manual('1042', {1: 1});
      expect(session.active, isFalse);
      expect(session.scanError, contains('already'));
    },
  );
  test(
    'two-frame label call credits one off-catalog variant after drop',
    () async {
      client.receipt = const ReceiptRead(
        orderNumber: '1044',
        lines: [smallFanta, largeFanta],
      );
      const view = LabelView(name: 'Fanta Orange', variant: '500 ml');
      client.label = const LabelRead(
        first: view,
        second: view,
        sameSingleItem: true,
      );
      await session.scan(() async => jpeg);
      await frames([unknown, unknown, empty, empty]);
      expect(client.calls['label'], 1);
      expect(session.lines.map((e) => e.packed), [1, 0]);
      session.dispose();
      await start();
      expect(session.lines.map((e) => e.packed), [1, 0]);
      expect(cues.where((c) => c == Cue.speech), hasLength(1));
      session.finish();
      final id = session.checks.single.id;
      session.correct(id, lineId: 2);
      session.correct(id, lineId: 2);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    },
  );
  test('a wrong flavor in the right size cannot verify the order', () async {
    client.receipt = const ReceiptRead(
      orderNumber: '1044',
      lines: [smallFanta],
    );
    const grape = LabelView(name: 'Fanta', variant: 'Grape 500 ml');
    client.label = const LabelRead(
      first: grape,
      second: grape,
      sameSingleItem: true,
    );
    await session.scan(() async => jpeg);
    await frames([unknown, unknown, empty, empty]);

    expect(session.view, isA<ChecklistView>());
    expect(session.lines.single.packed, 0);
    expect(session.checks.single.kind, DiscrepancyKind.wrong);
    expect(cues, [Cue.speech, Cue.warning]);
    expect(await store.orders(active: false), isEmpty);

    session.correct(session.checks.single.id); // Wrong bottle removed.
    const orange = LabelView(name: 'Fanta Orange', variant: '500 ml');
    client.label = const LabelRead(
      first: orange,
      second: orange,
      sameSingleItem: true,
    );
    await frames([unknown, unknown, empty, empty]);
    expect(session.view, isA<VerifiedView>());
    expect(cues, [Cue.speech, Cue.warning, Cue.added, Cue.verified]);
  });
  test(
    'obscured frames never establish disappearance, restart requests review',
    () async {
      await session.manual('55', {1: 1});
      const blind = FrameReport(viewBlocked: true);
      await frames([held, held, blind, blind]);
      expect(session.lines.single.packed, 0);
      session.dispose();
      await start();
      expect(session.checks.single.kind, DiscrepancyKind.unknown);
      session.correct(session.checks.single.id);
      expect(session.lines.single.packed, 0);
    },
  );
  test(
    'network loss pauses recognition and manual checks still work',
    () async {
      await session.manual('1', {1: 1});
      await frames([
        held,
        held,
        const VisionFailure(VisionFailureKind.network),
      ]);
      expect(session.canAnalyze, isFalse);
      session.resume();
      expect(session.checks.single.kind, DiscrepancyKind.unknown);
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    },
  );
  test('abandoned receipt cannot start after a manual order', () async {
    final capture = Completer<Uint8List>();
    final scan = session.scan(() => capture.future);
    await session.manual('2', {2: 1});
    capture.complete(jpeg);
    await scan;
    expect(client.calls, isEmpty);
    expect(session.lines.single.productId, 2);
  });
  test('replay does not modify production history or session', () async {
    await session.manual('1', {1: 2});
    session.dispose();
    await start(replay: true);
    await session.manual('1', {1: 1});
    await frames([held, held, empty, empty]);
    expect(session.view, isA<VerifiedView>());
    expect((await store.orders(active: true)).single.snapshot.totalUnits, 2);
    expect(await store.orders(active: false), isEmpty);
  });
  test('menu merging flags conflicts and keeps sizes distinct', () async {
    final items = <Product>[];
    mergeMenu(items, const [
      MenuDraft(name: 'Cola', variant: '1 L', price: 10),
      MenuDraft(name: 'cola', variant: '1 L', price: 12),
      MenuDraft(name: 'Cola', variant: '2 L', price: 20),
    ]);
    expect(items, hasLength(2));
    expect(items.first.review, isNotNull);
    await expectLater(store.saveCatalog('Cafe', items), throwsFormatException);
    items.first.review = null;
    await store.saveCatalog('Cafe', items);
    expect(await store.merchant(), 'Cafe');
    expect(await store.products(), hasLength(2));
  });
  test(
    'steady paper gate requires print and removal, JPEG preserves aspect',
    () {
      final pixels = Uint8List(160 * 100 * 4)..fillRange(0, 160 * 100 * 4, 255);
      final frame = FrameBuffer(
        width: 160,
        height: 100,
        format: FrameFormat.bgra8888,
        planes: [FramePlane(bytes: pixels, bytesPerRow: 640)],
      );
      final gate = ReceiptGate();
      for (int i = 0; i < 5; i++) {
        expect(gate.sample(frame), isNot(PaperState.steady));
      }
      for (int y = 12; y < 90; y += 4) {
        for (int x = 60; x < 100; x += 3) {
          pixels[(y * 160 + x) * 4 + 1] = 0;
        }
      }
      final states = List.generate(5, (_) => gate.sample(frame));
      expect(states, contains(PaperState.steady));
      final encoded = img.decodeJpg(encodeFrame((frame, 90)))!;
      expect(encoded.width, 100);
      expect(encoded.height, 160);
    },
  );
}

const smallFanta = ReceiptLine(
  printedName: 'Fanta Orange',
  variant: '0.5 L',
  quantity: 1,
  match: ReceiptLineMatch.offCatalog,
);
const largeFanta = ReceiptLine(
  printedName: 'Fanta Orange',
  variant: '1 L',
  quantity: 1,
  match: ReceiptLineMatch.offCatalog,
);
