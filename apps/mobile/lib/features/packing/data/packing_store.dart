import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../catalog/catalog.dart';
import '../../vision/domain/vision_client.dart';
import '../domain/engine/packing_engine.dart';

final storeProvider = FutureProvider<PackingStore>((ref) async {
  final root = await getApplicationSupportDirectory();
  return PackingStore.open(databaseFactory, '${root.path}/packing.db', root);
});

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
        version: 1,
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
          for (final file in ['restaurant', 'manifest']) {
            final seed = jsonDecode(
              await rootBundle.loadString('assets/demo_catalog/$file.json'),
            ) as List;
            for (final row in seed) {
              await db.insert('products', {
                'name': row['name'],
                'category': row['category'] ?? 'Groceries',
                'variant': row['variant'],
                'photo': row['file'] == null
                    ? null
                    : 'assets/demo_catalog/${row['file']}',
              });
            }
          }
        },
      ),
    );
    return PackingStore(db, root);
  }

  Future<List<Product>> products() async =>
      (await db.query('products', orderBy: 'id')).map(Product.fromRow).toList();
  Future<String> merchant() async =>
      (await db.query('merchant')).firstOrNull?['name'] as String? ?? '';
  Future<void> saveCatalog(String name, List<Product> items) async {
    if (name.trim().isEmpty ||
        items.any((e) => e.name.trim().isEmpty || e.review != null) ||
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

  Future<Uint8List> photo(String path) async => path.startsWith('assets/')
      ? (await rootBundle.load(path)).buffer.asUint8List()
      : File('${root.path}/$path').readAsBytes();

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
    return [
      for (final p in items)
        CatalogReference(
          product: p.catalog,
          packagingJpeg: photos[p.id] == null
              ? null
              : resizeJpeg(photos[p.id]!, 384),
        ),
    ];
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
