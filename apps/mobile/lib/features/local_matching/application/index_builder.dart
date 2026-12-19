import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../data/image_encoder.dart';
import '../data/preprocessing.dart';
import '../data/reference_views.dart';
import '../domain/catalog_index.dart';
import '../domain/reference_product.dart';

/// Returns the packed RGB views to encode for one packaging photo.
typedef ViewGenerator = Future<List<Uint8List>> Function(Uint8List photo);

/// Decodes the photo and generates all [kReferenceViews] in a background
/// isolate.
Future<List<Uint8List>> generateViewsInBackground(Uint8List photo) =>
    Isolate.run(() => generateReferenceViews(decodeUpright(photo)));

class IndexBuildProgress {
  const IndexBuildProgress({
    required this.done,
    required this.total,
    this.current,
  });

  final int done;
  final int total;
  final String? current;
}

class IndexBuildReport {
  IndexBuildReport({
    required this.kept,
    required this.encoded,
    required this.removed,
    required this.skipped,
    required this.elapsed,
  });

  /// Products whose photo had not changed, so their vectors were reused.
  final int kept;
  final int encoded;

  /// Products no longer in the reference list.
  final int removed;

  /// Product ID → why it was left out (missing, stale or unreadable photo).
  final Map<int, String> skipped;
  final Duration elapsed;
}

/// Brings [previous] in line with [references]: reuses vectors for unchanged
/// photos, encodes new or replaced photos, drops deleted products and skips
/// missing or stale photos.
///
/// Returns a new index; [previous] is not modified. If the encoder fails the
/// error propagates and the caller keeps the old index, so packing and the
/// server path stay available.
Future<(CatalogIndex, IndexBuildReport)> syncIndex({
  required CatalogIndex? previous,
  required List<ReferenceProduct> references,
  required Future<Uint8List?> Function(ReferenceProduct product) readPhoto,
  required ImageEncoder encoder,
  required String merchantKey,
  String preprocessingVersion = kIndexPreprocessingVersion,
  ViewGenerator generateViews = generateViewsInBackground,
  void Function(IndexBuildProgress progress)? onProgress,
}) async {
  final watch = Stopwatch()..start();
  final reusable =
      previous != null &&
          previous.isCompatibleWith(
            merchantKey: merchantKey,
            encoderId: encoder.id,
            preprocessingVersion: preprocessingVersion,
          )
      ? previous
      : null;

  final entries = <IndexEntry>[];
  final skipped = <int, String>{};
  var kept = 0;
  var encoded = 0;
  for (final (i, product) in references.indexed) {
    onProgress?.call(
      IndexBuildProgress(
        done: i,
        total: references.length,
        current: product.label,
      ),
    );
    final old = reusable?[product.id];
    if (old != null && old.photoSha256 == product.photoSha256) {
      entries.add(old);
      kept++;
      continue;
    }
    final bytes = await readPhoto(product);
    if (bytes == null) {
      skipped[product.id] = 'photo missing';
      continue;
    }
    if (sha256.convert(bytes).toString() != product.photoSha256) {
      skipped[product.id] = 'photo changed on disk';
      continue;
    }
    final List<Uint8List> views;
    try {
      views = await generateViews(bytes);
    } on FormatException catch (e) {
      skipped[product.id] = 'unreadable photo: ${e.message}';
      continue;
    }
    final vectors = Float32List(views.length * kEmbeddingSize);
    for (final (v, view) in views.indexed) {
      vectors.setAll(v * kEmbeddingSize, await encoder.encode(toChw(view)));
    }
    entries.add(
      IndexEntry(
        productId: product.id,
        photoSha256: product.photoSha256,
        vectors: vectors,
      ),
    );
    encoded++;
  }
  onProgress?.call(
    IndexBuildProgress(done: references.length, total: references.length),
  );

  final ids = {for (final p in references) p.id};
  final removed =
      reusable?.entries.where((e) => !ids.contains(e.productId)).length ?? 0;
  return (
    CatalogIndex(
      merchantKey: merchantKey,
      encoderId: encoder.id,
      preprocessingVersion: preprocessingVersion,
      entries: entries,
    ),
    IndexBuildReport(
      kept: kept,
      encoded: encoded,
      removed: removed,
      skipped: skipped,
      elapsed: watch.elapsed,
    ),
  );
}
