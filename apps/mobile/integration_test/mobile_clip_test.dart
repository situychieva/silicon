import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite/sqflite.dart';

import '../test/support/bag_scene.dart';
import '../test/support/package_photo.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MobileCLIP recognizes a package outside the order offline', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mobile_clip');
    addTearDown(() => root.delete(recursive: true));
    final store = await PackingStore.open(
      databaseFactory,
      inMemoryDatabasePath,
      root,
    );
    addTearDown(store.db.close);
    final photos = [packagePhoto(), packagePhoto(blue: true)];
    for (final (i, photo) in photos.indexed) {
      await File('${root.path}/$i.jpg').writeAsBytes(img.encodeJpg(photo));
    }
    await store.saveCatalog('Cafe', [
      Product(id: 1, name: 'Red', photo: '0.jpg'),
      Product(id: 2, name: 'Blue', photo: '1.jpg'),
    ]);
    final container = ProviderContainer.test(
      overrides: [storeProvider.overrideWith((_) async => store)],
    );
    await container.read(storeProvider.future);
    final session = container.listen(sessionProvider, (_, _) {}).read()!;
    for (var i = 0; i < 200 && !session.usingMobileClip; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(session.usingMobileClip, isTrue);
    await session.manual('13', {1: 1});

    final query = photos.last;
    final frame = FrameBuffer(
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
    final hits = await session.mobileClip!.shortlist(frame, 0);
    expect(hits.map((h) => h.id), [2, 1]);
    expect(hits.first.score, greaterThan(.9));
    await session.cameraPackage(frame, 0, DateTime.now());
    expect((session.view as ChecklistView).caption, 'Show one item at a time');
    await session.cameraPackage(frame, 0, DateTime.now());
    expect((session.view as ChecklistView).caption, 'Not ordered · Blue');
    expect(session.lines.single.packed, 0);
    await session.cancel();
    await session.manual('14', {2: 1});
    var at = DateTime.now();
    for (final pose in [Pose.held, Pose.held, ...entry]) {
      at = at.add(const Duration(milliseconds: 100));
      final match = pose == Pose.held
          ? await session.cameraPackage(frame, 0, at)
          : null;
      session.observeBag(scene(at, pose), match: match);
    }
    await session.saved;
    expect(session.view, isA<VerifiedView>());
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 1);
  }, skip: !const bool.fromEnvironment('MOBILECLIP'));
}
