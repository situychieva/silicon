import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/app.dart';
import 'package:packcheck/features/catalog/package_registration.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/data/mobile_clip_encoder.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite/sqflite.dart';

import '../test/support/package_photo.dart';
import 'test_camera.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('catalog YOLOE returns boxes on device', (tester) async {
    final boxes = await detectPackages(Uint8List(3 * 640 * 640));
    expect(boxes, hasLength(16 * 6));
    expect(boxes.every((value) => value.isFinite), isTrue);
  });

  testWidgets(
    'rotation saves all ten photos in capture order after a canceled retake',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('capture_test');
      addTearDown(() => root.delete(recursive: true));
      final store = await PackingStore.open(
        databaseFactory,
        inMemoryDatabasePath,
        root,
      );
      addTearDown(store.db.close);
      final still = await File('${root.path}/still.jpg')
          .writeAsBytes(img.encodeJpg(framedPackage()));
      final camera = TestCamera(still);
      final previous = CameraPlatform.instance;
      CameraPlatform.instance = camera;
      addTearDown(() async {
        CameraPlatform.instance = previous;
        await camera.frames.close();
      });
      final images = [
        framedPackage(),
        packagePhoto(blue: true),
        packagePhoto(),
      ];
      final inputs = [
        for (final image in images)
          CameraImageData(
            format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 0),
            width: image.width,
            height: image.height,
            planes: [
              CameraImagePlane(
                bytes: image.getBytes(order: img.ChannelOrder.bgra),
                bytesPerRow: image.width * 4,
              ),
            ],
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWith((ref) async => store)],
          child: const PackCheckApp(),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var attempt = 0; attempt < 180; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (finder.evaluate().isNotEmpty) return;
        }
        fail('Missing $finder');
      }

      Future<void> tap(Finder finder) async {
        await waitFor(finder);
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await waitFor(find.text('Restaurant & menu'));
      await tester.pumpAndSettle();
      await tap(find.text('Restaurant & menu'));
      await tap(find.text('Add'));
      await waitFor(find.text('Rotate 5s'));
      // Closing a running sequence must release the camera and discard the
      // sequence, even if it has not yet received its first frame.
      await tester.tap(find.text('Rotate 5s'));
      await waitFor(find.textContaining('Turn slowly'));
      await tap(find.byType(CloseButton));
      expect(camera.frames.hasListener, isFalse);
      await tap(find.text('Add'));
      await tap(find.byTooltip('Take photo'));
      await waitFor(find.byKey(const Key('product-name')));
      await tester.pumpAndSettle();
      expect(camera.captures, 1);
      await tap(find.byType(CloseButton));
      await tap(find.text('Add'));
      final stream = Timer.periodic(const Duration(milliseconds: 100), (t) {
        camera.frames.add(inputs[t.tick ~/ 10 % inputs.length]);
      });
      addTearDown(stream.cancel);
      await tester.tap(find.text('Rotate 5s'));
      await waitFor(find.textContaining('Turn slowly'));
      await waitFor(find.byTooltip('View photo 10'));
      stream.cancel();
      expect(camera.frames.hasListener, isFalse);
      expect(camera.captures, 1);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('product-name')), 'Sauce');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tap(find.byTooltip('View photo 10'));
      await tap(find.text('Retake'));
      expect(find.text('Rotate 5s'), findsNothing);
      await tap(find.byType(CloseButton));
      await tap(find.text('Add to inventory'));
      await waitFor(find.text('10 photos'));
      await tap(find.text('Save'));
      await waitFor(find.text('Start packing'));
      final item = (await store.products()).single;
      expect(item.name, 'Sauce');
      expect(item.photos, hasLength(10));
      expect(item.photos.map((p) => p.original).toSet(), hasLength(10));
      final crops = item.photos.map((p) => p.crop);
      expect((await store.references()).single.crops, crops);
      final originals = [
        for (final photo in item.photos) await store.photo(photo.original),
      ];
      // Repeated angles are retained, including the first one as the cover.
      expect(originals.first, img.encodeJpg(images.first, quality: 92));
      for (final image in images) {
        expect(originals, contains(equals(img.encodeJpg(image, quality: 92))));
      }

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PackCheckApp)),
        listen: false,
      );
      final index = container.read(mobileClipIndexProvider);
      if (index != null) {
        // Join the catalog save without scheduling any more photos.
        await index.cachePhotos(store, const []);
        final rows = await store.db.query('package_embeddings');
        expect(rows.map((row) => row['crop']), unorderedEquals(crops));
        for (final row in rows) {
          expect(
            row['vectors'],
            hasLength(clipDimensions * Float32List.bytesPerElement),
          );
        }
      }
    },
  );
}
