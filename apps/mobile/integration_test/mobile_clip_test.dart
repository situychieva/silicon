import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite/sqflite.dart';

import '../test/support/bag_scene.dart';
import '../test/support/package_photo.dart';

FrameBuffer _camera(img.Image query) => FrameBuffer(
  width: query.width,
  height: query.height,
  format: FrameFormat.bgra8888,
  planes: [
    FramePlane(
      bytes: query.getBytes(order: img.ChannelOrder.bgra),
      bytesPerRow: query.width * 4,
    ),
  ],
);

// Similar packages that differ only in the size printed on the label.
img.Image _tea(int ml) {
  final image = img.Image(width: 144, height: 144);
  img.fill(image, color: img.ColorRgb8(18, 115, 49));
  img.drawString(image, 'TEA', font: img.arial24, x: 48, y: 42);
  img.drawString(image, '$ml ml', font: img.arial14, x: 48, y: 82);
  return image;
}

img.Image _oats() {
  final image = img.Image(width: 144, height: 144);
  img.fill(image, color: img.ColorRgb8(245, 194, 32));
  img.fillCircle(
    image,
    x: 72,
    y: 72,
    radius: 42,
    color: img.ColorRgb8(65, 37, 28),
  );
  img.drawString(image, 'OATS', font: img.arial24, x: 39, y: 58);
  return image;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final size in [6, 31, 100]) {
    testWidgets(
      'MobileCLIP counts only fresh ordered units offline ($size products)',
      (tester) async {
        final root = await Directory.systemTemp.createTemp('mobile_clip');
        addTearDown(() => root.delete(recursive: true));
        final store = await PackingStore.open(
          databaseFactory,
          inMemoryDatabasePath,
          root,
        );
        addTearDown(store.db.close);
        final blue = packagePhoto(blue: true);
        final products = [
          Product(id: 1, name: 'Red', photo: '1.jpg'),
          Product(id: 2, name: 'Blue', photo: '2.jpg'),
        ];
        Future<void> save(int id, img.Image photo) =>
            File('${root.path}/$id.jpg').writeAsBytes(img.encodeJpg(photo));
        await save(1, packagePhoto());
        await save(2, blue);
        for (var id = 3; id <= size; id++) {
          final ml = 500 + (id - 3) * 5;
          products.add(
            Product(id: id, name: 'Tea', variant: '$ml ml', photo: '$id.jpg'),
          );
          await save(id, _tea(ml));
        }
        await store.saveCatalog('Cafe', products);
        final container = ProviderContainer.test(
          overrides: [storeProvider.overrideWith((_) async => store)],
        );
        await container.read(storeProvider.future);
        final session = container.listen(sessionProvider, (_, _) {}).read()!;
        final setup = Stopwatch()..start();
        while (!session.ready || session.mobileClip!.busy) {
          expect(setup.elapsed, lessThan(const Duration(minutes: 4)));
          await tester.pump(const Duration(milliseconds: 100));
          expect(session.storageError, isNull);
        }
        expect(session.usingMobileClip, isTrue);
        expect(
          session.references.where((r) => r.crops.isNotEmpty),
          hasLength(size),
        );
        final frame = _camera(blue);
        var at = DateTime.now();
        Future<Recognition?> show(FrameBuffer image) {
          at = at.add(const Duration(milliseconds: 100));
          return session.cameraPackage(image, 0, at);
        }

        Future<void> deposit() async {
          final match = await show(frame);
          expect(match?.item.productId, 2);
          session.observeBag(scene(at, Pose.held), match: match);
          final before = session.lines.single.packed;
          for (final pose in [Pose.held, ...entry]) {
            expect(session.lines.single.packed, before);
            at = at.add(const Duration(milliseconds: 100));
            session.observeBag(scene(at, pose));
          }
        }

        await session.manual('13', {1: 1, 3: 1});
        final hits = await session.mobileClip!.shortlist(frame, 0);
        expect(hits, hasLength(3));
        expect(hits.first.id, 2);
        expect(hits.first.score, greaterThan(.9));
        await show(frame);
        expect(
          (session.view as ChecklistView).caption,
          'Show one item at a time',
        );
        await show(frame);
        expect((session.view as ChecklistView).caption, 'Not ordered · Blue');
        final variant = _camera(_tea(505)); // Only 500 ml was ordered.
        await show(variant);
        expect((await show(variant))?.item.productId, isNot(3));
        expect(session.lines.map((l) => l.packed), [0, 0]);
        await session.cancel();

        await session.manual('14', {2: 2});
        final unknown = _camera(_oats());
        expect(
          MobileClipMatcher.suggestion(
            await session.mobileClip!.shortlist(unknown, 0),
          ),
          isNull,
        );
        await show(unknown);
        await show(unknown);
        expect(session.lines.single.packed, 0);
        await show(frame);
        final late = show(frame);
        session.pause('Interrupted');
        session.resume();
        expect(await late, isNull);
        expect(await show(frame), isNull);
        expect(session.lines.single.packed, 0);
        await deposit();
        expect(session.lines.single.packed, 1);
        at = at.add(const Duration(milliseconds: 2550));
        await session.analyze(unknown, 0, at);
        expect(await show(frame), isNull);
        expect(session.lines.single.packed, 1);
        await deposit();
        await session.saved;
        expect(session.view, isA<VerifiedView>());
        expect(
          (await store.orders(active: false)).single.snapshot.packedUnits,
          2,
        );
      },
      skip: !const bool.fromEnvironment('MOBILECLIP'),
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
