import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_encoder.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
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
    expect(inputs, hasLength(5));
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

        final first = _Encoder();
        final clip = await prepare(first);
        expect(first.calls, 10);
        final hits = await clip.shortlist(frame, 0);
        expect(hits, [(id: 7, score: 1.0), (id: 9, score: 0.0)]);
        expect(first.calls, 11);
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
        expect(edited.calls, 5);
        expect(
          MobileClipMatcher.suggestion(await updated.shortlist(frame, 0)),
          isNull,
        );
        await store.saveCatalog('Cafe', []);
        expect(await store.db.query('package_embeddings'), isEmpty);
      },
    );

    test(
      'MobileCLIP counts automatically and switching to color cannot recount',
      () async {
        final encoder = _Encoder();
        final clip = MobileClipMatcher(open: () async => encoder);
        final session = PackingSession(store, (_) {}, mobileClip: clip);
        addTearDown(session.dispose);
        final ready = Completer<void>();
        session.addListener(() {
          if (session.usingMobileClip && !ready.isCompleted) ready.complete();
        });
        await session.load();
        await ready.future;
        await session.manual('1', {7: 2});
        var at = DateTime.now();
        DateTime step(Pose pose) {
          at = at.add(const Duration(milliseconds: 100));
          session.observeBag(scene(at, pose));
          return at;
        }

        final live = _camera(framedPackage());
        Future<void> show() async {
          at = at.add(const Duration(milliseconds: 100));
          final match = await session.cameraPackage(live, 0, at);
          session.observeBag(scene(at, Pose.held), match: match);
        }

        await show();
        final pending = Completer<Float32List>();
        encoder.query = () => pending.future;
        final later = session.cameraPackage(frame, 0, DateTime.now());
        expect(session.canMatchPackage, isFalse);
        session.pause('Interrupted');
        session.resume();
        pending.complete(Float32List(clipDimensions)..[0] = 1);
        await later;
        await show();
        expect(session.lines.single.packed, 0);
        await show();
        expect(session.lines.single.packed, 0);
        entry.forEach(step);
        expect(session.lines.single.packed, 1);

        encoder.query = () async => throw StateError('Inference failed');
        await session.cameraPackage(frame, 0, step(Pose.settled));
        expect(session.usingMobileClip, isFalse);
        expect(encoder.closed, isTrue);
        expect(session.lines.single.packed, 1);
        for (var i = 0; i < 2; i++) {
          await session.cameraPackage(frame, 0, step(Pose.settled));
        }
        expect(session.lines.single.packed, 1);
        await session.cancel();
        await session.manual('2', {7: 1});
        await show();
        await show();
        entry.forEach(step);
        await session.saved;
        expect(session.view, isA<VerifiedView>());
      },
    );
  });
}
