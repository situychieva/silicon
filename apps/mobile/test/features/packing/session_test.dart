import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/bag_entry_detector.dart';
import 'package:packcheck/features/packing/data/capture.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/package_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/bag_scene.dart';
import '../../support/mock_ocr.dart';
import '../../support/package_photo.dart';

class _ScriptedDetector implements BagEntryDetector {
  final calls = <DateTime>[];
  Pose pose = Pose.held;

  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) async {
    calls.add(at);
    return scene(at, pose);
  }

  @override
  Future<void> close() async {}
}

class _DelayedDetector implements BagEntryDetector {
  final prediction = Completer<BagFrame>();
  final started = Completer<void>();
  int calls = 0;
  bool closed = false;

  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) {
    calls++;
    started.complete();
    return prediction.future;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late PackingStore store;
  late PackingSession session;
  late List<Cue> cues;
  final jpeg = Uint8List(3);
  Future<void> start({BagEntryDetector? detector}) async {
    session = PackingSession(store, cues.add, detector: detector);
    await session.load();
  }

  Future<void> frame() => session.frame(jpeg, DateTime.now());

  Future<void> showLabel(String label) async {
    mockOcr((_) async => boxes([label]));
    await frame();
    await frame();
  }

  var at = DateTime.now();
  void step(PackingSession s, Pose pose) {
    at = at.add(const Duration(milliseconds: 100));
    s.observeBag(scene(at, pose));
  }

  Future<void> hold(PackingSession s, String label) async {
    mockOcr((_) async => [box(label, .4, left: .4)]);
    for (var i = 0; i < 2; i++) {
      at = at.add(const Duration(milliseconds: 100));
      final match = await s.frame(jpeg, at);
      s.observeBag(scene(at, Pose.held), match: match);
    }
    step(s, Pose.gripped);
  }

  Future<void> deposit(String label, {PackingSession? live}) async {
    final s = live ?? session;
    await hold(s, label);
    for (final pose in entry) {
      step(s, pose);
    }
  }

  setUp(() async {
    at = DateTime.now();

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

  final buffer = FrameBuffer(
    width: 32,
    height: 32,
    format: FrameFormat.bgra8888,
    planes: [FramePlane(bytes: Uint8List(32 * 32 * 4), bytesPerRow: 128)],
  );

  Future<void> primeLabel() async {
    mockOcr((_) async => [box('Cheeseburger', .4, left: .4)]);
    await session.analyze(buffer, 0, at);
    at = at.add(const Duration(milliseconds: 500));
  }

  test('idle, partial and first exact read do not run the model', () async {
    session.dispose();
    final detector = _DelayedDetector();
    await start(detector: detector);
    await session.manual('gate', {1: 1});
    for (final text in ['', 'burger', 'burger', 'Cheeseburger']) {
      mockOcr((_) async => [box(text, .4, left: .4)]);
      await session.analyze(buffer, 0, at);
      at = at.add(const Duration(milliseconds: 500));
    }
    expect(detector.calls, 0);
    final pending = session.analyze(buffer, 0, at);
    await detector.started.future;
    expect(detector.calls, 1);
    detector.prediction.complete(scene(at, Pose.held));
    await pending;
    expect(session.lines.single.packed, 0);
    expect(session.checks, isEmpty);
  });

  test('only an active deposit runs YOLOE while OCR is busy', () async {
    session.dispose();
    await File('${root.path}/burger.jpg')
        .writeAsBytes(img.encodeJpg(packagePhoto()));
    final detector = _ScriptedDetector();
    await start(detector: detector);
    await session.manual('photo', {1: 1, 2: 1});
    final photo = framedPackage();
    final camera = FrameBuffer(
      width: photo.width,
      height: photo.height,
      format: FrameFormat.bgra8888,
      planes: [
        FramePlane(
          bytes: photo.getBytes(order: img.ChannelOrder.bgra),
          bytesPerRow: photo.width * 4,
        ),
      ],
    );
    final started = Completer<void>();
    final label = Completer<Object?>();
    mockOcr((_) {
      if (!started.isCompleted) started.complete();
      return label.future;
    });
    final pending = session.analyze(buffer, 0, at);
    await started.future;
    Future<void> send(FrameBuffer image) {
      at = at.add(const Duration(milliseconds: 100));
      return session.analyze(image, 0, at);
    }

    await send(camera);
    expect(detector.calls, isEmpty);
    await send(camera);
    expect(detector.calls, [at]);
    for (final pose in entry) {
      detector.pose = pose;
      await send(buffer);
    }
    expect(session.lines.first.packed, 1);
    expect(detector.calls, hasLength(entry.length + 1));
    label.complete(boxes(['French fries']));
    await pending;
    await send(buffer);
    expect(detector.calls, hasLength(entry.length + 1));
    expect(session.checks, isEmpty);
    expect(cues, [Cue.added]);
  });

  test('a manual removal is durable and reopens the line', () async {
    await session.manual('undo', {1: 1, 2: 1});
    await deposit('Cheeseburger');
    session.finish();
    session.removeOne(1);
    await session.saved;
    session.dispose();
    await start();
    expect(session.lines.first.packed, 0);
    expect(session.checks.single.kind, DiscrepancyKind.missing);
    session.correct(session.checks.single.id);
    await deposit('Cheeseburger');
    expect(session.lines.first.packed, 1);
    expect(session.checks, isEmpty);
  });

  test(
    'detector failure disables counting, manual Review still verifies',
    () async {
      session.dispose();
      final detector = _DelayedDetector();
      await start(detector: detector);
      await session.manual('model-error', {1: 1});
      await primeLabel();
      final result = session.analyze(buffer, 0, at);
      await detector.started.future;
      await session.analyze(buffer, 0, at);
      expect(detector.calls, 1);
      detector.prediction.completeError(StateError('Model unavailable'));
      await result;
      expect(session.canDetect, isFalse);
      expect(session.manualOnly, isTrue);
      expect((session.view as ChecklistView).caption, contains('Review'));
      await deposit('Cheeseburger');
      expect(session.lines.single.packed, 0);
      session.finish();
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    },
  );

  test('late model results cannot affect another order', () async {
    session.dispose();
    final detector = _DelayedDetector();
    await start(detector: detector);
    await session.manual('first', {1: 1});
    await primeLabel();
    final prediction = session.analyze(buffer, 0, at);
    await detector.started.future;
    await session.cancel();
    await session.manual('next', {1: 1});
    detector.prediction.complete(scene(at, Pose.near));
    await prediction;
    step(session, Pose.empty);
    expect(session.checks, isEmpty);
    expect(session.canDetect, isTrue);
    expect(session.lines.single.packed, 0);
  });

  test(
    'tracking loss and restart both preserve unresolved transfers',
    () async {
      await session.manual('interrupted', {1: 1});
      await hold(session, 'Cheeseburger');
      step(session, Pose.near);
      await session.saved;
      expect((await store.orders(active: true)).single.uncertain, isTrue);
      session.dispose();
      await start();
      expect(session.checks.single.kind, DiscrepancyKind.unknown);
      session.correct(session.checks.single.id);
      await hold(session, 'Cheeseburger');
      step(session, Pose.near);
      step(session, Pose.blocked);
      expect(session.checks.single.kind, DiscrepancyKind.unknown);
      expect(session.lines.single.packed, 0);
      await session.saved;
      session.dispose();
      await start();
      expect(session.checks.single.kind, DiscrepancyKind.unknown);
      expect(session.lines.single.packed, 0);
    },
  );

  test(
    'unrelated regions and different timestamps cannot identify a deposit',
    () async {
      for (final misplaced in [true, false]) {
        await session.manual('unrelated-$misplaced', {1: 1});
        mockOcr((_) async => [box('Cheeseburger', misplaced ? .8 : .1)]);
        for (var i = 0; i < 2; i++) {
          at = at.add(const Duration(milliseconds: 100));
          final match = await session.frame(
            jpeg,
            misplaced ? at : at.add(const Duration(milliseconds: 1)),
          );
          session.observeBag(scene(at, Pose.held), match: match);
        }
        for (final pose in entry) {
          step(session, pose);
        }
        expect(session.lines.single.packed, 0);
        step(session, Pose.empty);
        if (misplaced) {
          expect(session.checks.single.kind, DiscrepancyKind.unknown);
        }
        await session.cancel();
      }
    },
  );

  test(
    'wrong size warns on approach and waits for removal confirmation',
    () async {
      mockOcr((_) async => boxes(['1 x Fanta Orange 500 ml']));
      await session.scan(() async => jpeg);
      await hold(session, 'Fanta Orange 1 L');
      expect(session.checks, isEmpty);
      step(session, Pose.near);
      expect(session.checks.single.kind, DiscrepancyKind.wrong);
      expect(cues, [Cue.warning]);
      expect(session.canDetect, isFalse);
      step(session, Pose.held);
      session.correct(session.checks.single.id);
      expect(session.checks, isEmpty);
      expect(session.lines.single.packed, 0);
    },
  );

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
    mockOcr((_) async => boxes(['Cheeseburger']));
    await deposit('Cheeseburger', live: live);
    live.finish();
    live.correct(live.checks.single.id, lineId: 1);
    await live.saved;
    expect(live.view, isA<VerifiedView>());
    const light = ('HapticFeedback.vibrate', 'HapticFeedbackType.lightImpact');
    const heavy = ('HapticFeedback.vibrate', 'HapticFeedbackType.heavyImpact');
    expect(calls, [light, heavy, light, light]);
  });

  test(
    'exact reads stay pending until withdrawal and visible retention',
    () async {
      await session.manual('98', {1: 1, 2: 1});
      mockOcr((_) async => boxes(['Cheeseburger']));
      final now = DateTime.now();
      await session.frame(jpeg, now);
      await session.frame(jpeg, now);
      expect(session.lines.first.packed, 0);
      await frame();
      expect(session.lines.first.packed, 0);
      expect(
        (session.view as ChecklistView).caption,
        'Product detected · Cheeseburger',
      );
      at = DateTime.now();
      await hold(session, 'Cheeseburger');
      step(session, Pose.near);
      expect((session.view as ChecklistView).caption, 'Packing…');
      for (final p in entry.skip(2).take(entry.length - 3)) {
        step(session, p);
      }
      expect(session.lines.first.packed, 0);
      step(session, Pose.settled);
      expect(session.lines.first.packed, 1);
      expect((session.view as ChecklistView).caption, 'Packed · Cheeseburger');
      await showLabel('Cheeseburger');
      expect(
        (session.view as ChecklistView).caption,
        'Already packed · Cheeseburger',
      );
      expect(session.lines.map((line) => line.packed), [1, 0]);
      expect(cues, [Cue.added]);
      await deposit('French fries');
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      expect(cues, [Cue.added, Cue.added, Cue.verified]);
      expect(
        (await store.orders(active: false)).single.snapshot.packedUnits,
        2,
      );
    },
  );

  test(
    'unrelated, conflicting, stale and receipt text cannot pack a unit',
    () async {
      var rows = ['French fries'];
      mockOcr((_) async => boxes(rows));
      await session.manual('99', {1: 1});
      await frame();
      await frame();
      expect(
        (session.view as ChecklistView).caption,
        'Not ordered · French fries',
      );
      for (final sample in [
        ['Cheeseburger', 'French fries'],
        ['1 x Cheeseburger'],
        ['Cheeseburger', '1 шт. x 12000'],
        ['Cheeseburger', 'Items: 1'],
      ]) {
        rows = sample;
        await frame();
        await frame();
      }
      rows = ['Cheeseburger'];
      await session.frame(
        jpeg,
        DateTime.now().subtract(const Duration(seconds: 3)),
      );
      await frame();
      expect(session.lines.single.packed, 0);
      expect(cues, isEmpty);
      expect(await store.orders(active: false), isEmpty);
    },
  );

  test(
    'partial package text identifies a receipt item across frames',
    () async {
      var rows = ['#141', '1 x COCA COLA 0.5 PET', 'Items: 1'];
      mockOcr((_) async => boxes(rows));
      await session.scan(() async => jpeg);
      String caption() => (session.view as ChecklistView).caption;

      rows = ['Coca-Cola'];
      await frame();
      expect(caption(), 'Show one item at a time');
      rows = ['COLA'];
      await frame();
      expect(caption(), 'Show full label · COCA COLA 0.5 PET');
      expect(session.lines.single.packed, 0);
    },
  );

  test('photo and OCR share one count until the package leaves view', () async {
    session.dispose();
    await File('${root.path}/burger.jpg')
        .writeAsBytes(img.encodeJpg(packagePhoto()));
    await start();
    // Product 1 is on line 2.
    await session.manual('150', {2: 1, 1: 2});
    final sample = PackageImage.photo(framedPackage());
    final empty = PackageImage.photo(img.Image(width: 72, height: 72));
    Future<void> show() async {
      at = at.add(const Duration(milliseconds: 100));
      final match = await session.packageFrame(sample, at);
      session.observeBag(scene(at, Pose.held), match: match);
    }

    final pending = Completer<Object?>();
    mockOcr((_) => pending.future);
    final reading = frame();
    await show();
    await show();
    expect(session.lines.last.packed, 0);
    for (final pose in entry) {
      step(session, pose);
    }
    expect(session.lines.map((line) => line.packed), [0, 1]);
    pending.complete(boxes(['French fries']));
    await reading;
    await session.packageFrame(empty, DateTime.now());
    await showLabel('Cheeseburger');
    expect(session.lines.last.packed, 1);
    expect(cues, [Cue.added]);
    for (var i = 0; i < 26; i++) {
      step(session, Pose.settled);
    }
    await show();
    await show();
    expect(session.lines.last.packed, 1);
    for (final pose in entry) {
      step(session, pose);
    }
    expect(session.lines.last.packed, 2);
    await deposit('French fries');
    await session.saved;
    expect(session.view, isA<VerifiedView>());
    expect(cues, [Cue.added, Cue.added, Cue.added, Cue.verified]);
  });

  test('a late package match cannot carry over to an interrupted or different order', () async {
    session.dispose();
    await File('${root.path}/burger.jpg')
        .writeAsBytes(img.encodeJpg(packagePhoto()));
    await start();
    await session.manual('151', {1: 1});
    final sample = PackageImage.photo(packagePhoto());
    Future<void> show() => session.packageFrame(sample, DateTime.now());
    await show();
    final lateFrame = show();
    session.pause('Interrupted');
    session.resume();
    await lateFrame;
    await show();
    expect(session.lines.single.packed, 0);
    await session.cancel();
    await session.manual('152', {2: 1});
    await show();
    expect((session.view as ChecklistView).caption, 'Show one item at a time');
    await show();
    expect(
      (session.view as ChecklistView).caption,
      'Not ordered · Cheeseburger',
    );
    expect(session.lines.single.packed, 0);
    expect(
      (await store.orders(active: true)).single.snapshot.orderNumber,
      '152',
    );
  });

  test('review discards a pending match even if packing resumes', () async {
    await session.manual('153', {1: 1});
    mockOcr((_) async => boxes(['Cheeseburger']));
    await frame();
    final pending = Completer<Object?>();
    mockOcr((_) => pending.future);
    final reading = frame();
    session.finish();
    final check = session.checks.single;
    session.correct(check.id);
    pending.complete(boxes(['Cheeseburger']));
    await reading;
    await frame();
    expect(session.lines.single.packed, 0);
    await deposit('Cheeseburger');
    await session.saved;
    expect(session.view, isA<VerifiedView>());
  });

  test('a failed frame leaves missing item review available', () async {
    await session.manual('100', {1: 1});
    mockOcr((_) async => throw PlatformException(code: 'recognition'));
    await frame();
    expect(session.problem, 'Could not read the label. Tap Retry or Review');
    expect(session.canAnalyze, isFalse);
    session.finish();
    await showLabel('Cheeseburger');
    expect(session.lines.single.packed, 0);
    expect(session.checks.single.message, 'Cheeseburger is missing');
    expect(cues, [Cue.warning]);
    final id = session.checks.single.id;
    session.correct(id, lineId: 1);
    session.correct(id, lineId: 1);
    await session.saved;
    expect(session.view, isA<VerifiedView>());
  });

  test(
    'only one frame runs at a time and a late result cannot resume a streak',
    () async {
      await session.manual('103', {1: 1});
      final pending = Completer<Object?>();
      var calls = 0;
      mockOcr((_) {
        calls++;
        return pending.future;
      });
      final first = frame();
      await frame();
      expect(calls, 1);
      session.pause('Camera interrupted');
      session.resume();
      pending.complete(boxes(['Cheeseburger']));
      await first;
      await frame();
      expect(
        (session.view as ChecklistView).caption,
        isNot(contains('Cheeseburger')),
      );
      expect(session.lines.single.packed, 0);
      expect(session.canAnalyze, isTrue);
    },
  );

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
      await frame();
      expect(reads, 0);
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
      await deposit('Cheeseburger');
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      expect(session.canScan, isFalse);
      expect(cues, [Cue.added, Cue.verified]);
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
      await deposit('French fries');
      await session.saved;
      session.dispose();
      await start();
      expect(warning(), '2 of 3 items read · Check receipt');
      expect(session.lines.single.packed, 1);
      await showLabel('French fries');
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
    'off-catalog sizes remain distinct across detection and recovery',
    () async {
      var rows = [
        '#1044',
        '1 x Fanta Orange 0.5 L',
        '1 x Fanta Orange 1 L',
        'Items: 2',
      ];
      mockOcr((_) async => boxes(rows));
      await session.scan(() async => jpeg);
      rows = ['Fanta Grape 500 ml'];
      await frame();
      await frame();
      expect(session.lines.map((e) => e.packed), [0, 0]);
      await deposit('Fanta Orange 500 ml');
      expect(session.lines.map((e) => e.packed), [1, 0]);
      await session.saved;
      session.dispose();
      await start();
      expect(session.lines.map((e) => e.packed), [1, 0]);
      expect((session.view as ChecklistView).caption, 'Order resumed');
      expect(cues, [Cue.added]);
      await deposit('Fanta Orange 1 L');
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
  test(
    'abandoned OCR cannot replace a manual order or start label checks',
    () async {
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
    },
  );

  test('cancel drops the order and frees its number for a rescan', () async {
    await session.manual('7', {1: 2});
    await deposit('Cheeseburger');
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
    expect(cues, [Cue.added]);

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
