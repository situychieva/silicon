import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/capture.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/mock_ocr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late PackingStore store;
  late PackingSession session;
  late List<Cue> cues;
  final jpeg = Uint8List(3);
  Future<void> start() async {
    session = PackingSession(store, cues.add);
    await session.load();
  }

  void confirm() {
    session.finish();
    final check = session.checks.first;
    session.correct(check.id, lineId: check.lineId);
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
    cues = [];
    await start();
  });
  tearDown(() async {
    session.dispose();
    await session.saved;
    await store.db.close();
    await root.delete(recursive: true);
  });

  test('packing events trigger only haptics on the platform channel', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <(String, Object?)>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add((call.method, call.arguments));
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final container = ProviderContainer.test(
      overrides: [storeProvider.overrideWith((_) async => store)],
    );
    await container.read(storeProvider.future);
    final ready = Completer<PackingSession>();
    container.listen(sessionProvider, (_, next) {
      if (!ready.isCompleted && next != null && next.ready) {
        ready.complete(next);
      }
    });
    final live = await ready.future;
    await live.manual('12', {1: 2});
    live.finish();
    live.correct(live.checks.single.id, lineId: 1);
    live.finish();
    live.correct(live.checks.single.id, lineId: 1);
    await live.saved;
    expect(live.view, isA<VerifiedView>());
    const light = ('HapticFeedback.vibrate', 'HapticFeedbackType.lightImpact');
    const heavy = ('HapticFeedback.vibrate', 'HapticFeedbackType.heavyImpact');
    expect(calls, [heavy, light, heavy, light, light]);
  });

  test('without a model only Review can count a unit', () async {
    await session.manual('100', {1: 1});
    expect(session.canMatchPackage, isFalse);
    expect(session.packingStatus, 'Manual review');
    expect((session.view as ChecklistView).caption, contains('Review'));
    session.finish();
    expect(session.lines.single.packed, 0);
    expect(session.checks.single.message, 'Cheeseburger is missing');
    expect(cues, [Cue.warning]);
    final id = session.checks.single.id;
    session.correct(id, lineId: 1);
    session.correct(id, lineId: 1);
    await session.saved;
    expect(session.view, isA<VerifiedView>());
    expect(cues, [Cue.warning, Cue.added, Cue.verified]);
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
    'a scanned list keeps its local number through verification and restart',
    () async {
      var reads = 0;
      final receipt = ['???', '1 x Cheeseburger', 'French fries x?'];
      mockOcr((_) async {
        reads++;
        return boxes(receipt);
      });
      expect(session.canMatchPackage, isFalse);
      await Future.wait([
        session.scan(() async => jpeg),
        session.scan(() async => jpeg),
      ]);
      expect(reads, 1);
      final number = (session.view as ChecklistView).orderNumber;
      expect(number, isNotEmpty);
      expect(session.lines.single.productId, 1);
      expect(await store.used(), {number});
      expect(session.references, hasLength(2));
      expect(session.references.first.packagingJpeg, isNotEmpty);
      expect(session.references.last.packagingJpeg, isNull);
      expect(cues, isEmpty);
      confirm();
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      expect(session.canScan, isFalse);
      expect(cues, [Cue.warning, Cue.added, Cue.verified]);
      expect(reads, 1);
      expect(
        (await store.orders(active: false)).single.snapshot.packedUnits,
        1,
      );
      session.dispose();
      await start();
      await session.manual(number, {1: 1});
      expect(session.active, isFalse);
      expect(session.scanError, contains('already'));
      session.removed();
      mockOcr((_) async => boxes(receipt));
      await session.scan(() async => jpeg);
      final next = (session.view as ChecklistView).orderNumber;
      expect(next, isNot(number));
      expect(await store.used(), {number, next});
      session.dispose();
      await start();
      expect((session.view as ChecklistView).orderNumber, next);
      expect(session.lines.single.productId, 1);
    },
  );
  test(
    'an incomplete scan starts immediately and retains its warning on resume',
    () async {
      mockOcr((_) async => boxes(['2 x French fries', 'Items: 3']));
      await session.scan(() async => jpeg);
      String? warning() => (session.view as ChecklistView).receiptWarning;
      expect(warning(), '2 of 3 items read · Check receipt');
      expect(session.checks, isEmpty);
      confirm();
      await session.saved;
      session.dispose();
      await start();
      expect(warning(), '2 of 3 items read · Check receipt');
      expect(session.lines.single.packed, 1);
      expect(session.canMatchPackage, isFalse);
      expect(session.lines.single.packed, 1);
      session.finish();
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      session.dispose();
      await start();
      await session.manual('manual', {1: 1});
      expect(warning(), isNull);
    },
  );
  test(
    'off-catalog sizes remain distinct across review and recovery',
    () async {
      final rows = [
        '#1044',
        '1 x Fanta Orange 0.5 L',
        '1 x Fanta Orange 1 L',
        'Items: 2',
      ];
      mockOcr((_) async => boxes(rows));
      await session.scan(() async => jpeg);
      expect(session.packingStatus, 'Manual review');
      expect(session.lines.map((e) => e.packed), [0, 0]);
      confirm();
      expect(session.lines.map((e) => e.packed), [1, 0]);
      await session.saved;
      session.dispose();
      await start();
      expect(session.lines.map((e) => e.packed), [1, 0]);
      expect((session.view as ChecklistView).caption, 'Order resumed');
      expect(cues, [Cue.warning, Cue.warning, Cue.added]);
      expect(session.checks.single.message, contains('Fanta Orange 1 L'));
      confirm();
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    },
  );

  test(
    'an unreadable photo allows a retry without removing the receipt',
    () async {
      mockOcr((_) async => boxes(['#1042', 'Cheeseburger x?']));
      await session.scan(() async => jpeg);
      expect(session.active, isFalse);
      expect(session.scanError, contains('No readable items'));
      expect(session.canScan, isTrue);
      expect(await store.used(), isEmpty);

      mockOcr((_) async => boxes(['2 x Cheeseburger']));
      await session.scan(() async => jpeg);
      expect(session.scanError, isNull);
      expect((session.view as ChecklistView).progress.expected, 2);
      expect(await store.used(), {'S1'});
    },
  );

  test('a failed read allows manual entry', () async {
    mockOcr((_) async => throw PlatformException(code: 'image'));
    await session.scan(() async => jpeg);
    expect(session.problem, 'Text recognition failed on this photo. Tap Retry');
    expect(await store.used(), isEmpty);
    await session.manual('1042', {2: 1});
    expect(session.lines.single.productId, 2);
  });

  test('abandoned receipt cannot start after a manual order', () async {
    final capture = Completer<Uint8List>();
    final scan = session.scan(() => capture.future);
    await session.manual('2', {2: 1});
    capture.complete(jpeg);
    await scan;
    expect(session.lines.single.productId, 2);
  });
  test('abandoned OCR cannot replace a manual order', () async {
    final recognized = Completer<Object?>();
    final started = Completer<void>();
    mockOcr((_) {
      started.complete();
      return recognized.future;
    });
    final scan = session.scan(() async => jpeg);
    await started.future;
    await session.manual('2', {2: 1});
    recognized.complete(boxes(['#1042', '1 x Cheeseburger', 'Items: 1']));
    await scan;
    expect(session.lines.single.productId, 2);
    expect(await store.used(), {'2'});
    expect(cues, isEmpty);
  });

  test('cancel drops the order and frees its number for a rescan', () async {
    await session.manual('7', {1: 2});
    confirm();
    await session.cancel();
    expect(session.active, isFalse);
    expect(session.view, isA<ScanView>());
    expect((session.view as ScanView).afterOrder, isTrue);
    await session.scan(
      () => fail('Must wait for the previous receipt to leave'),
    );
    expect(session.canScan, isFalse);
    session.removed();
    expect(session.canScan, isTrue);
    expect(await store.orders(active: true), isEmpty);
    expect(await store.orders(active: false), isEmpty);
    expect(await store.used(), isEmpty);
    expect(cues, [Cue.warning, Cue.added]);

    // Nothing is resumed on reopen, and the same number starts again.
    session.dispose();
    await start();
    expect(session.active, isFalse);
    await session.manual('7', {1: 1});
    expect(session.lines.single.packed, 0);
    expect((await store.orders(active: true)).single.snapshot.orderNumber, '7');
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
  test('steady paper gate requires print', () {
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
  });
}
