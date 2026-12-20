import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/catalog/package_registration.dart';
import 'package:packcheck/features/packing/data/package_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/package_photo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'a new inventory starts empty and stays empty after reopening',
    () async {
      final root = await Directory.systemTemp.createTemp('empty_catalog');
      addTearDown(() => root.delete(recursive: true));
      Future<PackingStore> open() => PackingStore.open(
        databaseFactoryFfi,
        '${root.path}/packing.db',
        root,
      );
      final store = await open();
      expect(await store.products(), isEmpty);
      expect(await store.references(), isEmpty);
      await store.db.close();

      final reopened = await open();
      addTearDown(reopened.db.close);
      expect(await reopened.products(), isEmpty);
    },
  );

  test(
    'upgrade removes untouched samples and keeps edited and user products',
    () async {
      final root = await Directory.systemTemp.createTemp('catalog_upgrade');
      addTearDown(() => root.delete(recursive: true));
      final path = '${root.path}/packing.db';
      final old = await PackingStore.open(databaseFactoryFfi, path, root);
      await old.saveCatalog('Cafe', [
        Product(id: 1, name: 'Cheeseburger', category: 'Burgers'),
        Product(
          id: 2,
          name: 'French fries',
          category: 'Sides',
          photo: 'fries.jpg',
        ),
        Product(id: 3, name: 'Chicken nuggets', category: 'Sides', price: 12),
        Product(
          id: 7,
          name: 'Bravo juice',
          variant: 'Apple',
          category: 'Groceries',
          photo: 'assets/demo_catalog/bravo-apple-juice.jpg',
        ),
        Product(
          id: 8,
          name: 'Fresh juice',
          variant: 'Orange',
          category: 'Groceries',
          photo: 'assets/demo_catalog/bravo-orange-juice.jpg',
        ),
        Product(
          id: 9,
          name: 'Tropicana juice',
          variant: 'Apple',
          category: 'Groceries',
          photo: 'juice.jpg',
        ),
        Product(id: 19, name: 'Apple pie', category: 'Desserts'),
      ]);
      await old.db.execute('DROP TABLE package_photos');
      await old.db.setVersion(1);
      await old.db.close();

      final store = await PackingStore.open(databaseFactoryFfi, path, root);
      addTearDown(store.db.close);
      expect(await store.merchant(), 'Cafe');
      final products = await store.products();
      expect(products.map((p) => p.id), [2, 3, 8, 9, 19]);
      expect(products.map((p) => p.photo), [
        'fries.jpg',
        null,
        null,
        'juice.jpg',
        null,
      ]);
      expect(products[1].price, 12);
      expect(products[2].name, 'Fresh juice');
    },
  );

  test(
    'item names are spoken until turned off, also after an upgrade',
    () async {
      final root = await Directory.systemTemp.createTemp('announce_setting');
      addTearDown(() => root.delete(recursive: true));
      final path = '${root.path}/packing.db';
      final old = await PackingStore.open(databaseFactoryFfi, path, root);
      await old.db.execute('DROP TABLE settings');
      await old.db.execute('DROP TABLE package_photos');
      await old.db.setVersion(2);
      await old.db.close();

      final store = await PackingStore.open(databaseFactoryFfi, path, root);
      expect(await store.announceItems(), isTrue);
      await store.setAnnounceItems(false);
      expect(await store.announceItems(), isFalse);
      await store.db.close();

      final reopened = await PackingStore.open(databaseFactoryFfi, path, root);
      addTearDown(reopened.db.close);
      expect(await reopened.announceItems(), isFalse);
      await reopened.setAnnounceItems(true);
      expect(await reopened.announceItems(), isTrue);
    },
  );

  test(
    'a v3 photo survives the upgrade and works beside a new angle',
    () async {
      final root = await Directory.systemTemp.createTemp('v3_catalog');
      addTearDown(() => root.delete(recursive: true));
      final path = '${root.path}/packing.db';
      Future<PackingStore> open() =>
          PackingStore.open(databaseFactoryFfi, path, root);
      final old = await open();
      final red = img.encodeJpg(packagePhoto());
      await File('${root.path}/front.jpg').writeAsBytes(red);
      await old.saveCatalog('Cafe', [
        Product(id: 9, name: 'Juice', photo: 'front.jpg'),
      ]);
      await old.db.execute('DROP TABLE package_photos');
      await old.db.setVersion(3);
      await old.db.close();

      final store = await open();
      final item = (await store.products()).single;
      expect(item.photos.single, (original: 'front.jpg', crop: 'front.jpg'));
      expect((await store.references()).single.signature, isNotNull);
      const side = (original: 'package-1.jpg', crop: 'crop-1.jpg');
      final scene = img.Image(width: 288, height: 512);
      img.compositeImage(scene, packagePhoto(blue: true), dstX: 48, dstY: 256);
      final original = await File('${root.path}/side.jpg')
          .writeAsBytes(img.encodeJpg(scene));
      final jpeg = registerPackagePhoto(await original.readAsBytes());
      item.photos.add(side);
      await store.saveCatalog(
        'Cafe',
        [item],
        pending: {side: (original: original, crop: jpeg)},
      );
      await store.db.close();

      final reopened = await open();
      addTearDown(reopened.db.close);
      final saved = (await reopened.products()).single;
      expect(saved.id, 9);
      expect(saved.photos, item.photos);
      expect(await reopened.photo(side.original), await original.readAsBytes());
      expect(await reopened.photo(side.crop), jpeg);
      final reference = (await reopened.references()).single;
      expect(reference.product.id, 9);
      for (final blue in [true, false]) {
        final frame = PackageImage.photo(packagePhoto(blue: blue));
        expect(frame.match({9: reference.signature!}), 9);
      }

      // Neither a broken nor a missing primary should hide the other view.
      final front = File('${root.path}/front.jpg');
      await front.writeAsBytes([1, 2, 3]);
      expect((await reopened.references()).single.packagingJpeg, jpeg);
      await front.delete();
      expect((await reopened.references()).single.signature, isNotNull);
      saved.photos.removeAt(0);
      await reopened.saveCatalog('Cafe', [saved]);
      expect((await reopened.products()).single.photo, side.original);
      await reopened.saveCatalog('Cafe', []);
      expect(await File('${root.path}/${side.original}').exists(), isFalse);
      expect(await File('${root.path}/${side.crop}').exists(), isFalse);
      expect(await original.exists(), isTrue);
    },
  );

  test(
    'failed save rolls back new files and retains the previous views',
    () async {
      final root = await Directory.systemTemp.createTemp('catalog_rollback');
      addTearDown(() => root.delete(recursive: true));
      final store = await PackingStore.open(
        databaseFactoryFfi,
        inMemoryDatabasePath,
        root,
      );
      addTearDown(store.db.close);
      final jpeg = img.encodeJpg(packagePhoto());
      final file = await File('${root.path}/picked.jpg').writeAsBytes(jpeg);
      const a = (original: 'package-1.jpg', crop: 'crop-1.jpg');
      const b = (original: 'package-2.jpg', crop: 'crop-2.jpg');
      const c = (original: 'package-3.jpg', crop: 'crop-3.jpg');
      await store.saveCatalog(
        'Cafe',
        [
          Product(name: 'Old', photos: [a]),
        ],
        pending: {a: (original: file, crop: jpeg)},
      );
      await expectLater(
        store.saveCatalog(
          'Cafe',
          [
            Product(name: 'New', photos: [b, c]),
          ],
          pending: {
            b: (original: file, crop: jpeg),
            c: (original: File('${root.path}/missing.jpg'), crop: jpeg),
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect((await store.products()).single.photos, [a]);
      expect(await store.photo(a.crop), jpeg);
      expect(await File('${root.path}/${b.original}').exists(), isFalse);
      expect(await File('${root.path}/${b.crop}').exists(), isFalse);
    },
  );
}
