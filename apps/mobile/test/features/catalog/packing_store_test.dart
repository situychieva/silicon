import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
}
