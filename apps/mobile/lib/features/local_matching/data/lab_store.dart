import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../catalog/legacy_samples.dart';
import '../domain/catalog_index.dart';
import '../domain/reference_product.dart';

/// Files of the matching lab, all under one directory:
///
/// ```text
/// local-matching/
/// ├── references.json            products and their packaging photos
/// ├── photos/<id>-<sha>.jpg       original photos, kept for the catalog
/// ├── index/<merchant>__<encoder>__<preprocessing>.pcmi
/// └── logs/<timestamp>.jsonl      one line per analyzed frame
/// ```
///
/// Generated views are never written; only their vectors are.
class LabStore {
  LabStore(this.root);

  final Directory root;

  Directory get photos => Directory('${root.path}/photos');
  Directory get indexes => Directory('${root.path}/index');
  Directory get logs => Directory('${root.path}/logs');
  File get _references => File('${root.path}/references.json');

  Future<List<ReferenceProduct>> loadReferences() async {
    if (!await _references.exists()) return [];
    final raw = jsonDecode(await _references.readAsString()) as List;
    final products = raw
        .cast<Map<String, dynamic>>()
        .map(ReferenceProduct.fromJson)
        .toList();
    final samples = products.where((p) {
      final sample = legacyGroceryPhotos[(p.name, p.variant)];
      return sample != null &&
          p.photoFile == '${p.id}-${sample.hash}.jpg' &&
          p.photoSha256.startsWith(sample.hash);
    }).toList();
    if (samples.isNotEmpty) {
      products.removeWhere(samples.contains);
      await saveReferences(products);
      for (final p in samples) {
        await deletePhoto(p.photoFile);
      }
    }
    return products;
  }

  Future<void> saveReferences(List<ReferenceProduct> products) => _writeAtomic(
    _references,
    utf8.encode(
      const JsonEncoder.withIndent('  ')
          .convert([for (final p in products) p.toJson()]),
    ),
  );

  /// Stores a packaging photo and returns its file name and hash.
  Future<({String fileName, String sha256})> savePhoto(
    int productId,
    Uint8List bytes,
  ) async {
    final hash = sha256.convert(bytes).toString();
    final name = '$productId-${hash.substring(0, 12)}.jpg';
    await photos.create(recursive: true);
    await _writeAtomic(File('${photos.path}/$name'), bytes);
    return (fileName: name, sha256: hash);
  }

  File photo(String fileName) => File('${photos.path}/$fileName');

  Future<void> deletePhoto(String fileName) async {
    final f = photo(fileName);
    if (await f.exists()) await f.delete();
  }

  File indexFile({
    required String merchantKey,
    required String encoderId,
    required String preprocessingVersion,
  }) {
    String safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '_');
    return File(
      '${indexes.path}/${safe(merchantKey)}__${safe(encoderId)}__'
      '${safe(preprocessingVersion)}.pcmi',
    );
  }

  /// Loads the index for this merchant, encoder and preprocessing, or null if
  /// there is none or it cannot be read.
  Future<CatalogIndex?> loadIndex({
    required String merchantKey,
    required String encoderId,
    required String preprocessingVersion,
  }) async {
    final f = indexFile(
      merchantKey: merchantKey,
      encoderId: encoderId,
      preprocessingVersion: preprocessingVersion,
    );
    if (!await f.exists()) return null;
    try {
      final index = CatalogIndex.fromBytes(await f.readAsBytes());
      return index.isCompatibleWith(
            merchantKey: merchantKey,
            encoderId: encoderId,
            preprocessingVersion: preprocessingVersion,
          )
          ? index
          : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> saveIndex(CatalogIndex index) async {
    await indexes.create(recursive: true);
    await _writeAtomic(
      indexFile(
        merchantKey: index.merchantKey,
        encoderId: index.encoderId,
        preprocessingVersion: index.preprocessingVersion,
      ),
      index.toBytes(),
    );
  }

  /// Writes to a temporary file first so a crash never leaves a half-written
  /// file behind.
  static Future<void> _writeAtomic(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }
}
