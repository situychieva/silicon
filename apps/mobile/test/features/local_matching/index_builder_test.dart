import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/application/index_builder.dart';
import 'package:packcheck/features/local_matching/data/preprocessing.dart';
import 'package:packcheck/features/local_matching/domain/catalog_index.dart';
import 'package:packcheck/features/local_matching/domain/reference_product.dart';

import 'fakes.dart';

ReferenceProduct _product(int id, Uint8List photo) => ReferenceProduct(
  id: id,
  name: 'Product $id',
  photoFile: '$id.jpg',
  photoSha256: sha256.convert(photo).toString(),
);

/// Three views per photo, generated synchronously from the decoded photo.
Future<List<Uint8List>> _threeViews(Uint8List photo) async {
  final image = decodeUpright(photo);
  return [
    squareView(image),
    squareView(image, fraction: 0.4),
    squareView(image, fraction: 0.9),
  ];
}

void main() {
  final red = solidJpeg(220, 20, 20);
  final green = solidJpeg(20, 200, 20);
  final blue = solidJpeg(20, 20, 220);

  Future<(CatalogIndex, IndexBuildReport)> build(
    List<ReferenceProduct> refs,
    Map<int, Uint8List> photos, {
    CatalogIndex? previous,
    MeanColorEncoder? encoder,
  }) => syncIndex(
    previous: previous,
    references: refs,
    readPhoto: (p) async => photos[p.id],
    encoder: encoder ?? MeanColorEncoder(),
    merchantKey: 'lab',
    preprocessingVersion: 'test-v1',
    generateViews: _threeViews,
  );

  test('encodes every view of every photo', () async {
    final encoder = MeanColorEncoder();
    final (index, report) = await build(
      [_product(1, red), _product(2, green)],
      {1: red, 2: green},
      encoder: encoder,
    );
    expect(index.productCount, 2);
    expect(index.vectorCount, 6);
    expect(encoder.calls, 6);
    expect(report.encoded, 2);
    expect(report.kept, 0);
    // A red query finds the red product first.
    final query = await MeanColorEncoder().encode(
      toChw(squareView(decodeUpright(solidJpeg(210, 30, 25)))),
    );
    expect(index.search(query).best?.productId, 1);
  });

  test('reuses unchanged photos, re-encodes replaced ones and drops deleted '
      'products', () async {
    final (first, _) = await build(
      [_product(1, red), _product(2, green), _product(3, blue)],
      {1: red, 2: green, 3: blue},
    );
    final newGreen = solidJpeg(40, 180, 60);
    final encoder = MeanColorEncoder();

    final (second, report) = await build(
      [_product(1, red), _product(2, newGreen)],
      {1: red, 2: newGreen},
      previous: first,
      encoder: encoder,
    );

    expect(report.kept, 1);
    expect(report.encoded, 1);
    expect(report.removed, 1);
    expect(encoder.calls, 3);
    expect(second.productCount, 2);
    expect(second[3], isNull);
    expect(second[1]!.vectors, first[1]!.vectors);
    expect(second[2]!.photoSha256, sha256.convert(newGreen).toString());
  });

  test('skips missing and stale photos instead of failing', () async {
    final (index, report) = await build(
      [_product(1, red), _product(2, green), _product(3, blue)],
      // 2 is missing; 3's file no longer matches its recorded hash.
      {1: red, 3: green},
    );
    expect(index.productCount, 1);
    expect(report.skipped.keys, unorderedEquals([2, 3]));
  });

  test('rebuilds everything when the encoder changes', () async {
    final (first, _) = await build([_product(1, red)], {1: red});
    final encoder = MeanColorEncoder(id: 'other-encoder');
    final (second, report) = await build(
      [_product(1, red)],
      {1: red},
      previous: first,
      encoder: encoder,
    );
    expect(report.kept, 0);
    expect(report.encoded, 1);
    expect(second.encoderId, 'other-encoder');
  });
}
