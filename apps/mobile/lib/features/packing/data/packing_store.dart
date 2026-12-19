import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../catalog/catalog.dart';
import '../../catalog/legacy_samples.dart';
import '../domain/engine/order.dart';
import '../domain/engine/packing_engine.dart';
import 'package_matcher.dart';

final storeProvider = FutureProvider<PackingStore>((ref) async {
  final root = await getApplicationSupportDirectory();
  return PackingStore.open(databaseFactory, '${root.path}/packing.db', root);
});

/// The checklist thumbnail and matcher share one background image decode.
class CatalogReference {
  const CatalogReference({
    required this.product,
    this.packagingJpeg,
    this.signature,
  });

  final CatalogProduct product;
  final Uint8List? packagingJpeg;
  final PackageSignature? signature;
}

class SavedOrder {
  SavedOrder(Map<String, Object?> row)
    : snapshot = EngineSnapshot.fromJson(jsonDecode(row['body'] as String)),
      updated = DateTime.fromMillisecondsSinceEpoch(row['updated'] as int),
      uncertain = row['uncertain'] == 1;
  final EngineSnapshot snapshot;
  final DateTime updated;
  final bool uncertain;
}

class PackingStore {
  PackingStore(this.db, this.root);
  final Database db;
  final Directory root;
  static Future<PackingStore> open(
    DatabaseFactory factory,
    String path,
    Directory root,
  ) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _removeSamples(db);
          if (oldVersion < 3) await _createSettings(db);
        },
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE merchant (id INTEGER PRIMARY KEY, name TEXT)',
          );
          await db.execute(
            'CREATE TABLE products (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, variant TEXT, category TEXT, price REAL, photo TEXT)',
          );
          await db.execute(
            'CREATE TABLE orders (number TEXT PRIMARY KEY, body TEXT NOT NULL, updated INTEGER, uncertain INTEGER, active INTEGER)',
          );
          await db.execute(
            'CREATE UNIQUE INDEX one_active ON orders(active) WHERE active=1',
          );
          await _createSettings(db);
        },
      ),
    );
    return PackingStore(db, root);
  }

  static Future<void> _createSettings(Database db) => db.execute(
    'CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
  );

  // Only remove unchanged version 1 rows. A user can have a real product
  // with the same name, or may have edited or photographed a sample.
  static Future<void> _removeSamples(Database db) async {
    const restaurant = {
      1: ('Cheeseburger', 'Burgers'),
      2: ('French fries', 'Sides'),
      3: ('Chicken nuggets', 'Sides'),
      4: ('Apple pie', 'Desserts'),
      5: ('Coca-Cola', 'Drinks'),
      6: ('Sprite', 'Drinks'),
    };
    for (final row in await db.query(
      'products',
      where: 'id BETWEEN 1 AND 18',
    )) {
      final p = Product.fromRow(row);
      final bundled = p.photo?.startsWith('assets/demo_catalog/') ?? false;
      final sample = bundled
          ? p.category == 'Groceries' &&
                legacyGroceryPhotos[(p.name, p.variant)]?.id == p.id
          : p.photo == null &&
                p.variant == null &&
                restaurant[p.id] == (p.name, p.category);
      if (sample && p.price == null) {
        await db.delete('products', where: 'id = ?', whereArgs: [p.id]);
      } else if (bundled) {
        // Keep the edited product without the retired stock photo.
        await db.update(
          'products',
          {'photo': null},
          where: 'id = ?',
          whereArgs: [p.id],
        );
      }
    }
  }

  Future<List<Product>> products() async =>
      (await db.query('products', orderBy: 'id')).map(Product.fromRow).toList();
  Future<String> merchant() async =>
      (await db.query('merchant')).firstOrNull?['name'] as String? ?? '';

  /// Speak each item's name as it goes into the bag. On unless turned off.
  Future<bool> announceItems() async =>
      (await db.query(
        'settings',
        where: 'key=?',
        whereArgs: [_announceItems],
      )).firstOrNull?['value'] !=
      'off';
  Future<void> setAnnounceItems(bool on) => db.insert('settings', {
    'key': _announceItems,
    'value': on ? 'on' : 'off',
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  static const _announceItems = 'announce_items';

  Future<void> saveCatalog(String name, List<Product> items) async {
    if (items.any((e) => e.name.trim().isEmpty || e.review != null) ||
        items.map((e) => e.key).toSet().length != items.length) {
      throw const FormatException('Review catalog');
    }
    await db.transaction((txn) async {
      if ((await txn.query('orders', where: 'active=1')).isNotEmpty) {
        throw StateError('Finish packing first');
      }
      await txn.insert('merchant', {
        'id': 1,
        'name': name.trim(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('products');
      for (final p
          in items
              .where((e) => e.id != null)
              .followedBy(items.where((e) => e.id == null))) {
        await txn.insert('products', p.toRow());
      }
    });
  }

  Future<Uint8List> photo(String path) =>
      File('${root.path}/$path').readAsBytes();

  Future<List<CatalogReference>> references() async {
    final items = await products();
    final photos = <int, Uint8List>{};
    for (final p in items) {
      if (p.photo != null) {
        try {
          photos[p.id!] = await photo(p.photo!);
        } on FileSystemException {
          continue;
        }
      }
    }
    return Isolate.run(() => _compact(items, photos));
  }

  static List<CatalogReference> _compact(
    List<Product> items,
    Map<int, Uint8List> photos,
  ) {
    return items.map((p) {
      final bytes = photos[p.id];
      if (bytes != null) {
        try {
          final image = decodeUpright(bytes);
          return CatalogReference(
            product: p.catalog,
            packagingJpeg: encodeResizedJpeg(image, 384),
            signature: PackageImage.photo(image).reference(),
          );
        } on FormatException {
          // A bad reference should not block the checklist or OCR.
        }
      }
      return CatalogReference(product: p.catalog);
    }).toList();
  }

  Future<List<SavedOrder>> orders({required bool active}) async =>
      (await db.query(
        'orders',
        where: 'active=?',
        whereArgs: [active ? 1 : 0],
        orderBy: 'updated DESC',
      )).map(SavedOrder.new).toList();
  Future<Set<String>> used() async => {
    for (final row in await db.query('orders', columns: ['number']))
      row['number'] as String,
  };

  /// Drop an unfinished order and free its number for a rescan.
  Future<void> cancel(String orderNumber) => db.delete(
    'orders',
    where: 'number=? AND active=1',
    whereArgs: [orderNumber],
  );

  // The primary key reserves the number in the same write as the order.
  Future<void> save(
    EngineSnapshot s, {
    required bool uncertain,
    bool start = false,
  }) async {
    final row = {
      'number': s.orderNumber,
      'body': jsonEncode(s.toJson()),
      'updated': DateTime.now().millisecondsSinceEpoch,
      'active': s.verified ? 0 : 1,
      'uncertain': uncertain ? 1 : 0,
    };
    if (start) {
      await db.insert('orders', row);
    } else if (await db.update(
          'orders',
          row,
          where: 'number=? AND active=1',
          whereArgs: [s.orderNumber],
        ) !=
        1) {
      throw StateError('Order has already closed');
    }
  }
}
