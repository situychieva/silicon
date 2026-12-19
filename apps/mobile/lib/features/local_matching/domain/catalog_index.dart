import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Length of one MobileCLIP-S0 image embedding.
const kEmbeddingSize = 512;

/// How many distinct products a shortlist keeps.
const kShortlistSize = 3;

/// One product's reference vectors: the original packaging photo plus its
/// generated views, each an L2-normalized [kEmbeddingSize] vector.
class IndexEntry {
  IndexEntry({
    required this.productId,
    required this.photoSha256,
    required this.vectors,
  }) : assert(vectors.length % kEmbeddingSize == 0);

  final int productId;

  /// Hash of the packaging photo the vectors came from. A different hash
  /// means the photo changed and the vectors are stale.
  final String photoSha256;

  /// `views × kEmbeddingSize` floats, view after view.
  final Float32List vectors;

  int get viewCount => vectors.length ~/ kEmbeddingSize;
}

class ProductScore {
  const ProductScore(this.productId, this.score);

  final int productId;

  /// Highest cosine similarity between the query and any of the product's
  /// views.
  final double score;

  @override
  String toString() => 'ProductScore($productId, ${score.toStringAsFixed(4)})';
}

/// Up to [kShortlistSize] distinct products, best first.
class Shortlist {
  const Shortlist(this.matches);

  static const empty = Shortlist([]);

  final List<ProductScore> matches;

  ProductScore? get best => matches.isEmpty ? null : matches.first;

  /// Gap between the first and second product. With a single product in the
  /// index this is the first score itself.
  double? get lead {
    if (matches.isEmpty) return null;
    if (matches.length == 1) return matches.first.score;
    return matches[0].score - matches[1].score;
  }
}

/// The on-device reference index for one merchant, encoder and preprocessing
/// version. Never mixes vectors from different encoders or preprocessing.
class CatalogIndex {
  CatalogIndex({
    required this.merchantKey,
    required this.encoderId,
    required this.preprocessingVersion,
    Iterable<IndexEntry> entries = const [],
  }) {
    for (final e in entries) {
      _entries[e.productId] = e;
    }
  }

  final String merchantKey;
  final String encoderId;
  final String preprocessingVersion;
  final Map<int, IndexEntry> _entries = {};

  Iterable<IndexEntry> get entries => _entries.values;
  int get productCount => _entries.length;
  int get vectorCount => _entries.values.fold(0, (sum, e) => sum + e.viewCount);

  /// Bytes taken by the vectors alone.
  int get vectorBytes => vectorCount * kEmbeddingSize * 4;

  IndexEntry? operator [](int productId) => _entries[productId];

  bool isCompatibleWith({
    required String merchantKey,
    required String encoderId,
    required String preprocessingVersion,
  }) =>
      this.merchantKey == merchantKey &&
      this.encoderId == encoderId &&
      this.preprocessingVersion == preprocessingVersion;

  /// Ranks every product in the index by its closest view to [query], which
  /// must be L2-normalized. Searches the whole catalog, never only the
  /// current order.
  Shortlist search(Float32List query, {int limit = kShortlistSize}) {
    if (query.length != kEmbeddingSize) {
      throw ArgumentError.value(query.length, 'query.length');
    }
    final scores = <ProductScore>[];
    for (final entry in _entries.values) {
      final v = entry.vectors;
      var best = double.negativeInfinity;
      for (var offset = 0; offset < v.length; offset += kEmbeddingSize) {
        var dot = 0.0;
        for (var i = 0; i < kEmbeddingSize; i++) {
          dot += query[i] * v[offset + i];
        }
        if (dot > best) best = dot;
      }
      if (best.isFinite) scores.add(ProductScore(entry.productId, best));
    }
    scores.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.productId.compareTo(b.productId);
    });
    return Shortlist(List.unmodifiable(scores.take(limit)));
  }

  // Binary layout, little endian:
  //   magic "PCMI", u32 format version, u32 header length, UTF-8 JSON header,
  //   zero padding to a 4-byte boundary, then every entry's float32 vectors
  //   in header order.
  static const _magic = [0x50, 0x43, 0x4D, 0x49];
  static const _formatVersion = 1;

  Uint8List toBytes() {
    final ordered = _entries.values.toList()
      ..sort((a, b) => a.productId.compareTo(b.productId));
    final header = utf8.encode(
      jsonEncode({
        'merchant': merchantKey,
        'encoder': encoderId,
        'preprocessing': preprocessingVersion,
        'dimensions': kEmbeddingSize,
        'entries': [
          for (final e in ordered)
            {
              'product_id': e.productId,
              'photo_sha256': e.photoSha256,
              'views': e.viewCount,
            },
        ],
      }),
    );
    final headerEnd = 12 + header.length;
    final vectorStart = (headerEnd + 3) & ~3;
    final total = vectorStart + vectorBytes;
    final out = Uint8List(total);
    out.setRange(0, 4, _magic);
    final data = ByteData.sublistView(out);
    data.setUint32(4, _formatVersion, Endian.little);
    data.setUint32(8, header.length, Endian.little);
    out.setRange(12, headerEnd, header);
    var offset = vectorStart;
    for (final e in ordered) {
      final bytes = e.vectors.buffer.asUint8List(
        e.vectors.offsetInBytes,
        e.vectors.lengthInBytes,
      );
      if (Endian.host == Endian.little) {
        out.setRange(offset, offset + bytes.length, bytes);
      } else {
        for (var i = 0; i < e.vectors.length; i++) {
          data.setFloat32(offset + i * 4, e.vectors[i], Endian.little);
        }
      }
      offset += bytes.length;
    }
    return out;
  }

  /// Throws [FormatException] on a corrupt or foreign file.
  factory CatalogIndex.fromBytes(Uint8List bytes) {
    if (bytes.length < 12 ||
        !List.generate(4, (i) => bytes[i] == _magic[i]).every((ok) => ok)) {
      throw const FormatException('Not a PackCheck matching index');
    }
    final data = ByteData.sublistView(bytes);
    final version = data.getUint32(4, Endian.little);
    if (version != _formatVersion) {
      throw FormatException('Unsupported index format $version');
    }
    final headerLength = data.getUint32(8, Endian.little);
    final headerEnd = 12 + headerLength;
    if (headerEnd > bytes.length) {
      throw const FormatException('Truncated index header');
    }
    final header = jsonDecode(
      utf8.decode(bytes.sublist(12, headerEnd)),
    ) as Map<String, dynamic>;
    if (header['dimensions'] != kEmbeddingSize) {
      throw FormatException('Unexpected dimensions ${header['dimensions']}');
    }
    var offset = (headerEnd + 3) & ~3;
    final entries = <IndexEntry>[];
    for (final raw
        in (header['entries'] as List).cast<Map<String, dynamic>>()) {
      final count = (raw['views'] as int) * kEmbeddingSize;
      if (offset + count * 4 > bytes.length) {
        throw const FormatException('Truncated index vectors');
      }
      final vectors = Float32List(count);
      for (var i = 0; i < count; i++) {
        vectors[i] = data.getFloat32(offset + i * 4, Endian.little);
      }
      offset += count * 4;
      entries.add(
        IndexEntry(
          productId: raw['product_id'] as int,
          photoSha256: raw['photo_sha256'] as String,
          vectors: vectors,
        ),
      );
    }
    return CatalogIndex(
      merchantKey: header['merchant'] as String,
      encoderId: header['encoder'] as String,
      preprocessingVersion: header['preprocessing'] as String,
      entries: entries,
    );
  }
}

/// Scales [v] in place to unit length. Leaves an all-zero vector unchanged.
Float32List l2Normalize(Float32List v) {
  var sum = 0.0;
  for (final x in v) {
    sum += x * x;
  }
  final norm = math.sqrt(sum);
  if (norm == 0) return v;
  for (var i = 0; i < v.length; i++) {
    v[i] = v[i] / norm;
  }
  return v;
}
