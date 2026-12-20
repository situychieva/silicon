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

typedef PendingPhoto = ({File original, Uint8List crop});

/// The checklist thumbnail and matcher share one background image decode.
class CatalogReference {
  const CatalogReference({
    required this.product,
    this.packagingJpeg,
    this.signature,
    this.crops = const [],
  });

  final CatalogProduct product;
  final Uint8List? packagingJpeg;
  final PackageSignature? signature;
  final List<String> crops;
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
        version: 5,
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _removeSamples(db);
          if (oldVersion < 3) await _createSettings(db);
          if (oldVersion < 4) {
            await _createPhotos(db);
            // Preserve existing framing. A merchant can replace it later.
            await db.execute(
              'INSERT INTO package_photos (product_id, position, original, crop) '
              'SELECT id, 0, photo, photo FROM products WHERE photo IS NOT NULL',
            );
          }
          if (oldVersion < 5) await _createEmbeddings(db);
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
          await _createPhotos(db);
          await _createEmbeddings(db);
        },
      ),
    );
    return PackingStore(db, root);
  }

  static Future<void> _createSettings(Database db) => db.execute(
    'CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
  );

  static Future<void> _createPhotos(Database db) => db.execute(
    'CREATE TABLE package_photos (product_id INTEGER NOT NULL, '
    'position INTEGER NOT NULL, original TEXT NOT NULL, crop TEXT NOT NULL, '
    'PRIMARY KEY (product_id, position))',
  );

  static Future<void> _createEmbeddings(Database db) => db.execute(
    'CREATE TABLE IF NOT EXISTS package_embeddings (crop TEXT PRIMARY KEY, '
    'fingerprint TEXT NOT NULL, vectors BLOB NOT NULL)',
  );

  Future<Uint8List?> embeddings(String crop, String fingerprint) async {
    final rows = await db.query(
      'package_embeddings',
      columns: ['vectors'],
      where: 'crop = ? AND fingerprint = ?',
      whereArgs: [crop, fingerprint],
    );
    return rows.firstOrNull?['vectors'] as Uint8List?;
  }

  // A background encode may finish after the merchant removed the photo.
  Future<void> saveEmbeddings(
    String crop,
    String fingerprint,
    Uint8List vectors,
  ) => db.execute(
    'INSERT OR REPLACE INTO package_embeddings (crop, fingerprint, vectors) '
    'SELECT ?, ?, ? WHERE EXISTS (SELECT 1 FROM package_photos WHERE crop = ?)',
    [crop, fingerprint, vectors, crop],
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

  Future<List<Product>> products() => db.transaction((txn) async {
    final photos = <int, List<PackagePhoto>>{};
    for (final row in await txn.query(
      'package_photos',
      orderBy: 'product_id, position',
    )) {
      (photos[row['product_id'] as int] ??= []).add((
        original: row['original'] as String,
        crop: row['crop'] as String,
      ));
    }
    return [
      for (final row in await txn.query('products', orderBy: 'id'))
        Product.fromRow(row, photos: photos[row['id']]),
    ];
  });

  Future<String> merchant() async =>
      (await db.query('merchant')).firstOrNull?['name'] as String? ?? '';

  Future<void> saveCatalog(
    String name,
    List<Product> items, {
    Map<PackagePhoto, PendingPhoto> pending = const {},
  }) async {
    if (items.any((e) => e.name.trim().isEmpty || e.review != null) ||
        items.map((e) => e.key).toSet().length != items.length) {
      throw const FormatException('Review catalog');
    }
    final created = <String>{};
    final retired = <String>{};
    Future<File> newFile(String path) async {
      final file = await File('${root.path}/$path').create(exclusive: true);
      created.add(path);
      return file;
    }

    try {
      await db.transaction((txn) async {
        if ((await txn.query('orders', where: 'active=1')).isNotEmpty) {
          throw StateError('Finish packing first');
        }
        await txn.insert('merchant', {
          'id': 1,
          'name': name.trim(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        for (final row in await txn.query('package_photos')) {
          retired.add(row['original'] as String);
          retired.add(row['crop'] as String);
        }
        await txn.delete('package_photos');
        await txn.delete('products');
        for (final p
            in items
                .where((e) => e.id != null)
                .followedBy(items.where((e) => e.id == null))) {
          final id = await txn.insert('products', p.toRow());
          for (final (position, view) in p.photos.indexed) {
            retired.remove(view.original);
            retired.remove(view.crop);
            final file = pending[view];
            if (file != null) {
              final original = await newFile(view.original);
              final crop = await newFile(view.crop);
              await file.original.copy(original.path);
              await crop.writeAsBytes(file.crop);
            }
            await txn.insert('package_photos', {
              'product_id': id,
              'position': position,
              'original': view.original,
              'crop': view.crop,
            });
          }
        }
        await txn.execute(
          'DELETE FROM package_embeddings WHERE crop NOT IN '
          '(SELECT crop FROM package_photos)',
        );
      });
    } catch (_) {
      await _discardPhotos(created);
      rethrow;
    }
    await _discardPhotos(retired);
  }

  Future<void> _discardPhotos(Set<String> paths) async {
    for (final path in paths) {
      if (!RegExp(r'^(package|crop)-\d+\.jpg$').hasMatch(path)) continue;
      try {
        await File('${root.path}/$path').delete();
      } on FileSystemException {
        // A missing or locked image must not turn a committed save into a failure.
      }
    }
  }

  Future<Uint8List> photo(String path) =>
      File('${root.path}/$path').readAsBytes();

  Future<List<CatalogReference>> references() async {
    final items = await products();
    final directory = root.path;
    return Isolate.run(() => _compact(items, directory));
  }

  static List<CatalogReference> _compact(
    List<Product> items,
    String directory,
  ) {
    return items.map((p) {
      Uint8List? thumbnail;
      final signatures = <PackageSignature>[];
      final crops = <String>[];
      for (final view in p.photos) {
        try {
          final bytes = File('$directory/${view.crop}').readAsBytesSync();
          final image = decodeUpright(bytes);
          thumbnail ??= view.original == view.crop
              ? encodeResizedJpeg(image, 384)
              : bytes;
          final signature = PackageImage.photo(image).reference();
          if (signature != null) {
            signatures.add(signature);
            crops.add(view.crop);
          }
        } catch (_) {
          // A missing or damaged view must not hide the other angles or block OCR.
        }
      }
      return CatalogReference(
        product: p.catalog,
        packagingJpeg: thumbnail,
        signature: PackageSignature.combine(signatures),
        crops: crops,
      );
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
