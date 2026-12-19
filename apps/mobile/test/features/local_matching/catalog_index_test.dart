import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/domain/catalog_index.dart';

import 'fakes.dart';

IndexEntry _entry(int id, List<Float32List> views) => IndexEntry(
  productId: id,
  photoSha256: 'sha-$id',
  vectors: Float32List.fromList([for (final v in views) ...v]),
);

CatalogIndex _index(List<IndexEntry> entries) => CatalogIndex(
  merchantKey: 'm',
  encoderId: 'enc',
  preprocessingVersion: 'pre',
  entries: entries,
);

void main() {
  test('scores each product by its closest view and keeps three', () {
    final index = _index([
      // Product 1's second view points straight at the query.
      _entry(1, [axis(5), axis(0)]),
      _entry(2, [blend(0, 1, 0.8)]),
      _entry(3, [blend(0, 2, 0.6)]),
      _entry(4, [axis(9)]),
    ]);

    final shortlist = index.search(axis(0));

    expect(shortlist.matches.map((m) => m.productId), [1, 2, 3]);
    expect(shortlist.matches.first.score, closeTo(1, 1e-6));
    expect(shortlist.lead, closeTo(1 - blend(0, 1, 0.8)[0], 1e-6));
  });

  test('searches the whole catalog, so an unexpected product can win', () {
    final index = _index([
      for (var id = 1; id <= 50; id++) _entry(id, [axis(id)]),
    ]);
    expect(index.search(axis(42)).best?.productId, 42);
  });

  test('lead with a single product is its score', () {
    final index = _index([
      _entry(7, [blend(0, 1, 0.5)]),
    ]);
    final s = index.search(axis(0));
    expect(s.matches, hasLength(1));
    expect(s.lead, closeTo(s.matches.single.score, 1e-9));
  });

  test('round-trips through bytes', () {
    final index = _index([
      _entry(3, [axis(1), blend(2, 3, 0.3)]),
      _entry(1, [axis(4)]),
    ]);

    final copy = CatalogIndex.fromBytes(index.toBytes());

    expect(copy.merchantKey, 'm');
    expect(copy.encoderId, 'enc');
    expect(copy.preprocessingVersion, 'pre');
    expect(copy.productCount, 2);
    expect(copy.vectorCount, 3);
    expect(copy[3]!.photoSha256, 'sha-3');
    expect(copy[3]!.vectors, index[3]!.vectors);
    expect(copy[1]!.vectors, index[1]!.vectors);
  });

  test('100 products with 21 views take about 4.1 MiB', () {
    final index = _index([
      for (var id = 0; id < 100; id++)
        _entry(id, List.generate(21, (_) => axis(0))),
    ]);
    expect(index.vectorBytes, 100 * 21 * 512 * 4);
    expect(index.vectorBytes / (1024 * 1024), closeTo(4.1, 0.01));
  });

  test('rejects a file that is not an index', () {
    expect(
      () => CatalogIndex.fromBytes(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
    final truncated = _index([
      _entry(1, [axis(1)]),
    ]).toBytes().sublist(0, 60);
    expect(() => CatalogIndex.fromBytes(truncated), throwsFormatException);
  });

  test('normalizes vectors to unit length', () {
    final v = l2Normalize(Float32List.fromList([3, 4]));
    expect(v[0], closeTo(0.6, 1e-6));
    expect(v[1], closeTo(0.8, 1e-6));
  });
}
