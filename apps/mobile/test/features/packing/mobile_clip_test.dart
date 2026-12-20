import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_encoder.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/bag_scene.dart';
import '../../support/package_photo.dart';

FrameBuffer _camera(img.Image image) => FrameBuffer(
  width: image.width,
  height: image.height,
  format: FrameFormat.bgra8888,
  planes: [
    FramePlane(
      bytes: image.getBytes(order: img.ChannelOrder.bgra),
      bytesPerRow: image.width * 4,
    ),
  ],
);

class _Encoder implements ClipEncoder {
  int calls = 0;
  bool closed = false;
  Future<void> Function()? warm;
  @override
  Future<void> warmUp() async => warm?.call();

  Future<Float32List> Function()? query;

  @override
  Future<Float32List> encode(Float32List pixels) async {
    calls++;
    if (query != null) return query!();
    // Use the whole crop so a black border or white letter cannot decide.
    const plane = clipSide * clipSide;
    var delta = 0.0;
    for (var i = 0; i < plane; i++) {
      delta += pixels[i] - pixels[i + 2 * plane];
    }
    final red = delta > 0;
    return Float32List(clipDimensions)..[red ? 0 : 1] = 5;
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('camera and photo agree on central crop, RGB planes and rotation', () {
    final image = img.Image(width: 320, height: 200);
    for (final p in image) {
      p.setRgb(p.x % 256, p.y, 255);
    }
    final inputs = clipPhotoInputs(img.encodePng(image));
    expect(inputs, hasLength(9));
    final tensor = inputs.first;
    expect(tensor.length, 3 * 256 * 256);
    expect(tensor.first, closeTo(100 / 255, .0001));
    expect(tensor[256 * 256], closeTo(40 / 255, .0001));
    expect(tensor[2 * 256 * 256], 1);
    expect(clipCameraInput((_camera(image), 0)), tensor);
    final turned = clipCameraInput((_camera(image), 90));
    expect(turned[255], tensor.first);
    expect(turned[256 * 256 + 255], tensor[256 * 256]);
  });

  test('keeps five zooms and rotates the same 60% field of view', () {
    // Red and green encode source coordinates. Blue exposes any padding.
    final image = img.Image(width: 240, height: 200);
    for (final p in image) {
      p.setRgb(p.x, p.y, 255);
    }
    final inputs = clipPhotoInputs(img.encodePng(image));
    expect(inputs.take(5).map((v) => (v.first * 255).round()), [
      60,
      80,
      70,
      45,
      30,
    ]);
    const plane = clipSide * clipSide;
    const right = 128 * clipSide + 224;
    // A sample 45 source pixels right of center after −30°, −15°, +15°, +30°.
    const points = [(159, 123), (163, 112), (163, 88), (159, 78)];
    for (final (i, point) in points.indexed) {
      final view = inputs[5 + i];
      expect(view, hasLength(3 * plane));
      expect(view[right] * 255, closeTo(point.$1, 2));
      expect(view[plane + right] * 255, closeTo(point.$2, 2));
      expect(view.skip(2 * plane).every((v) => v == 1), isTrue);
    }
  });

  test('only clear winners can identify a product', () {
    expect(MobileClipMatcher.suggestion([]), isNull);
    expect(MobileClipMatcher.suggestion([(id: 1, score: .50)]), isNull);
    expect(
      MobileClipMatcher.suggestion([(id: 1, score: .9), (id: 2, score: .89)]),
      isNull,
    );
    expect(
      MobileClipMatcher.suggestion([(id: 1, score: .9), (id: 2, score: .7)]),
      1,
    );
  });

  for (final size in [6, 31, 100]) {
    test('top three across $size products keep ties across variants', () {
      Float32List vector(double value) =>
          Float32List(clipDimensions)..[0] = value;
      final catalog = {
        for (var id = 1; id <= size; id++)
          id: [vector(id / size), vector(0), vector(-1)],
      };
      final query = vector(1);
      final hits = MobileClipMatcher.rank(query, catalog);
      expect(hits.map((h) => h.id), [size, size - 1, size - 2]);
      catalog[1]!.add(vector(1));
      final tied = MobileClipMatcher.rank(query, catalog);
      expect(tied.map((h) => h.id), [1, size, size - 1]);
      expect(MobileClipMatcher.suggestion(tied), isNull);
    });
  }

  group('merchant photos', () {
    late PackingStore store;
    late File red;
    final frame = _camera(packagePhoto());

    setUp(() async {
      final root = await Directory.systemTemp.createTemp('clip');
      addTearDown(() => root.delete(recursive: true));
      store = await PackingStore.open(
        databaseFactoryFfi,
        inMemoryDatabasePath,
        root,
      );
      addTearDown(store.db.close);
      red = await File('${root.path}/front.jpg')
          .writeAsBytes(img.encodeJpg(packagePhoto()));
      await File('${root.path}/back.jpg')
          .writeAsBytes(img.encodeJpg(packagePhoto(blue: true)));
      await store.saveCatalog('Cafe', [
        Product(
          id: 7,
          name: 'Drink',
          photos: [
            (original: 'back.jpg', crop: 'back.jpg'),
            (original: 'front.jpg', crop: 'front.jpg'),
          ],
        ),
        Product(id: 9, name: 'Milk', photo: 'back.jpg'),
      ]);
    });

    test(
      'takes the best angle per product and reuses only current vectors',
      () async {
        Future<MobileClipMatcher> prepare(_Encoder encoder) async {
          final clip = MobileClipMatcher(open: () async => encoder);
          addTearDown(clip.dispose);
          await clip.prepare(store, await store.references());
          expect(clip.ready, isTrue);
          return clip;
        }

        final oldKey =
            '$clipModel-zoom5-v1-${sha256.convert(await red.readAsBytes())}';
        final old = Float32List(5 * clipDimensions);
        for (var i = 0; i < 5; i++) {
          old[i * clipDimensions + 1] = 1;
        }
        await store.saveEmbeddings(
          'front.jpg',
          oldKey,
          old.buffer.asUint8List(),
        );
        final first = _Encoder();
        final clip = await prepare(first);
        expect(first.calls, 18);
        expect(await store.embeddings('front.jpg', oldKey), isNull);
        final hits = await clip.shortlist(frame, 0);
        expect(hits, [(id: 7, score: 1.0), (id: 9, score: 0.0)]);
        expect(first.calls, 19);
        expect(
          MobileClipMatcher.suggestion(
            await clip.shortlist(_camera(packagePhoto(blue: true)), 0),
          ),
          isNull,
        );

        final second = _Encoder();
        await prepare(second);
        expect(second.calls, 0);
        await red.writeAsBytes(img.encodeJpg(packagePhoto(blue: true)));
        final edited = _Encoder();
        final updated = await prepare(edited);
        expect(edited.calls, 9);
        expect(
          MobileClipMatcher.suggestion(await updated.shortlist(frame, 0)),
          isNull,
        );
        await store.saveCatalog('Cafe', []);
        expect(await store.db.query('package_embeddings'), isEmpty);
      },
    );

    test('packing waits for a save and can match its last rotation', () async {
      final started = Completer<void>();
      final resume = Completer<void>();
      final saving = _Encoder();
      saving.query = () async {
        if (!started.isCompleted) started.complete();
        await resume.future;
        // Only the final rotated view matches the red query.
        return Float32List(clipDimensions)..[saving.calls == 9 ? 0 : 1] = 1;
      };
      final live = _Encoder();
      var opens = 0;
      final index = MobileClipIndex(
        open: () async => ++opens == 1 ? saving : live,
      );
      final scheduled = index.cachePhotos(store, ['front.jpg']);
      await started.future;
      final clip = MobileClipMatcher.withIndex(index);
      addTearDown(clip.dispose);
      final ready = clip.prepare(store, await store.references());
      await pumpEventQueue();
      expect(opens, 1);
      expect(clip.ready, isFalse);
      resume.complete();
      await scheduled;
      await ready;
      expect(saving.closed, isTrue);
      expect(saving.calls, 9);
      expect(live.calls, 9); // Just the back photo.
      expect(MobileClipMatcher.suggestion(await clip.shortlist(frame, 0)), 7);
      expect(live.calls, 10);
    });

    test(
      'an interrupted save leaves no partial cache and packing retries',
      () async {
        final saving = _Encoder()
          ..query = () async => throw StateError('Failed');
        final live = _Encoder();
        final index = MobileClipIndex(
          open: () async => saving.closed ? live : saving,
        );
        await index.cachePhotos(store, ['front.jpg']);
        expect(saving.closed, isTrue);
        expect(await store.db.query('package_embeddings'), isEmpty);
        final clip = MobileClipMatcher.withIndex(index);
        addTearDown(clip.dispose);
        await clip.prepare(store, await store.references());
        expect(clip.ready, isTrue);
        expect(live.calls, 18);
      },
    );

    Future<void> loadReady(PackingSession session) async {
      final ready = Completer<void>();
      void listener() {
        if (session.usingMobileClip) ready.complete();
      }

      session.addListener(listener);
      await session.load();
      await ready.future;
      session.removeListener(listener);
    }

    void deposit(PackingSession session, Recognition? match) {
      expect(match, isNotNull);
      var at = match!.at;
      session.observeBag(scene(at, Pose.held), match: match);
      for (final pose in entry) {
        at = at.add(const Duration(milliseconds: 100));
        session.observeBag(scene(at, pose));
      }
    }

    test('drops busy and interrupted frames, then offers Review on inference failure', () async {
      final encoder = _Encoder();
      final clip = MobileClipMatcher(open: () async => encoder);
      final session = PackingSession(store, (_) {}, mobileClip: clip);
      addTearDown(session.dispose);
      await loadReady(session);
      await session.manual('1', {7: 2});
      Future<Recognition?> show() =>
          session.cameraPackage(frame, 0, DateTime.now());
      await show();
      final pending = Completer<Float32List>();
      encoder.query = () => pending.future;
      final later = show();
      expect(session.canDetect, isFalse);
      final calls = encoder.calls;
      await show();
      expect(encoder.calls, calls);
      session.pause('Interrupted');
      session.resume();
      expect(session.canDetect, isFalse);
      pending.complete(Float32List(clipDimensions)..[0] = 1);
      await later;
      expect(await show(), isNull);
      expect(session.lines.single.packed, 0);
      deposit(session, await show());
      expect(session.lines.single.packed, 1);

      encoder.query = () async => throw StateError('Inference failed');
      await show();
      expect(session.usingMobileClip, isFalse);
      expect(encoder.closed, isTrue);
      expect(session.lines.single.packed, 1);
      await show();
      await show();
      expect(session.lines.single.packed, 1);
      expect(session.packingStatus, 'Manual review');
      expect(session.canDetect, isFalse);
      session.finish();
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    });

    test('preparing blocks live frames until warm-up, then manual for a missing photo', () async {
      await store.saveCatalog('Cafe', [
        Product(id: 7, name: 'Drink', photo: 'front.jpg'),
        Product(id: 9, name: 'Milk', photo: 'missing.jpg'),
      ]);
      final warm = Completer<void>();
      final encoder = _Encoder()..warm = () => warm.future;
      final clip = MobileClipMatcher(open: () async => encoder);
      final session = PackingSession(store, (_) {}, mobileClip: clip);
      addTearDown(session.dispose);
      final ready = Completer<void>();
      session.addListener(() {
        if (session.usingMobileClip && !ready.isCompleted) ready.complete();
      });
      await session.load();
      await session.manual('1', {9: 1, 7: 1});
      expect(session.packingStatus, 'Preparing MobileCLIP');
      expect(session.canDetect, isFalse);
      await session.cameraPackage(frame, 0, DateTime.now());
      warm.complete();
      await ready.future;
      expect(session.packingStatus, 'MobileCLIP · Auto-count');
      Future<Recognition?> show() =>
          session.cameraPackage(frame, 0, DateTime.now());
      await show();
      expect(session.lines.last.packed, 0);
      final late = show();
      session.finish();
      for (final d in session.checks) {
        session.correct(d.id);
      }
      await late;
      expect(await show(), isNull);
      expect(session.lines.last.packed, 0);
      deposit(session, await show());
      expect(session.lines.map((l) => l.packed), [0, 1]);
      expect(session.packingStatus, 'Manual review');
      expect(session.canDetect, isFalse);
      session.finish();
      session.correct(session.checks.single.id, lineId: 1);
      await session.saved;
      expect(session.view, isA<VerifiedView>());
    });

    test(
      'initialization failure notifies the checklist and allows review',
      () async {
        final open = Completer<ClipEncoder>();
        final clip = MobileClipMatcher(open: () => open.future);
        final session = PackingSession(store, (_) {}, mobileClip: clip);
        addTearDown(session.dispose);
        await session.load();
        await session.manual('1', {7: 1});
        expect(session.packingStatus, 'Preparing MobileCLIP');
        final failed = Completer<void>();
        session.addListener(() {
          if (!clip.busy && !failed.isCompleted) failed.complete();
        });
        open.completeError(StateError('No model'));
        await failed.future;
        expect(session.packingStatus, 'Manual review');
        session.finish();
        session.correct(session.checks.single.id, lineId: 1);
        await session.saved;
        expect(session.view, isA<VerifiedView>());
      },
    );

    test(
      'a failed camera worker releases the model and stays unavailable',
      () async {
        final encoder = _Encoder();
        final clip = MobileClipMatcher(open: () async => encoder);
        addTearDown(clip.dispose);
        await clip.prepare(store, await store.references());
        expect(clip.ready, isTrue);
        const broken = FrameBuffer(
          width: 2,
          height: 2,
          format: FrameFormat.yuv420,
          planes: [],
        );
        expect(await clip.shortlist(broken, 0), isEmpty);
        expect(clip.busy, isFalse);
        expect(clip.ready, isFalse);
        expect(encoder.closed, isTrue);
        expect(await clip.shortlist(frame, 0), isEmpty);
      },
    );

    test('a pending match cannot credit a replacement order', () async {
      final encoder = _Encoder();
      final clip = MobileClipMatcher(open: () async => encoder);
      final session = PackingSession(store, (_) {}, mobileClip: clip);
      addTearDown(session.dispose);
      await loadReady(session);
      await session.manual('1', {7: 1});
      Future<Recognition?> show() =>
          session.cameraPackage(frame, 0, DateTime.now());
      await show();
      final started = Completer<void>();
      final result = Completer<Float32List>();
      encoder.query = () {
        started.complete();
        return result.future;
      };
      final pending = show();
      await started.future;
      await session.cancel();
      await session.manual('2', {7: 1});
      expect(session.canDetect, isFalse);
      await show();
      result.complete(Float32List(clipDimensions)..[0] = 1);
      await pending;
      encoder.query = null;
      expect(await show(), isNull);
      expect(session.lines.single.packed, 0);
      deposit(session, await show());
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      expect(
        (await store.orders(active: false)).single.snapshot.orderNumber,
        '2',
      );
    });

    test('only two fresh hits count, then wait for 2.5 s of absence', () async {
      final encoder = _Encoder();
      final clip = MobileClipMatcher(open: () async => encoder);
      final session = PackingSession(store, (_) {}, mobileClip: clip);
      addTearDown(session.dispose);
      await loadReady(session);
      await session.manual('1', {7: 2});
      final now = DateTime.now();
      Future<Recognition?> show(int ms, {int index = 0}) {
        encoder.query = () async => Float32List(clipDimensions)..[index] = 1;
        return session.cameraPackage(
          frame,
          0,
          now.add(Duration(milliseconds: ms)),
        );
      }

      await show(0);
      await show(0);
      await show(-700);
      expect(await show(700), isNull);
      expect(session.lines.single.packed, 0);
      deposit(session, await show(800));
      expect(session.lines.single.packed, 1);
      Future<void> idle(int ms, int index) {
        encoder.query = () async => Float32List(clipDimensions)..[index] = 1;
        return session.analyze(frame, 0, now.add(Duration(milliseconds: ms)));
      }

      await idle(1700, 0);
      await idle(3300, 1); // Tied variants, too brief to unlock.
      await idle(3400, 0);
      expect(session.lines.single.packed, 1);
      await idle(6000, 2); // Unknown.
      expect(await show(6100), isNull);
      expect(session.lines.single.packed, 1);
      deposit(session, await show(6200));
      await session.saved;
      expect(session.view, isA<VerifiedView>());
      expect(
        (await store.orders(active: false)).single.snapshot.packedUnits,
        2,
      );
    });
  });
}
