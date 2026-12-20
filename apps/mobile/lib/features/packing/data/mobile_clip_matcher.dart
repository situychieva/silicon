import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'frame_buffer.dart';
import 'mobile_clip_encoder.dart';
import 'packing_store.dart';

typedef ClipHit = ({int id, double score});

/// Unit vectors make the dot product a cosine similarity.
Float32List _normalize(Float32List vector) {
  if (vector.length != clipDimensions) {
    throw const FormatException('Unexpected MobileCLIP output size');
  }
  final norm = math.sqrt(vector.fold<double>(0, (sum, v) => sum + v * v));
  if (!norm.isFinite || norm == 0) {
    throw const FormatException('Invalid MobileCLIP embedding');
  }
  for (var i = 0; i < vector.length; i++) {
    vector[i] /= norm;
  }
  return vector;
}

/// Shared by catalog saves and packing sessions. SQLite holds the vectors,
/// so a finished save job need not keep the model or any images in memory.
class MobileClipIndex {
  MobileClipIndex({this.open = MobileClipEncoder.open});
  final Future<ClipEncoder> Function() open;
  Future<void> _pending = Future.value();

  Future<void> cachePhotos(PackingStore store, List<String> crops) {
    if (crops.isEmpty) return _pending;
    // Serializing saves also lets packing join a build already in progress.
    _pending = _pending.then((_) => _cachePhotos(store, crops)).catchError((
      Object error,
    ) {
      // The catalog is already saved. Packing retries any missing views.
      debugPrint('MobileCLIP photo indexing deferred: $error');
    });
    return _pending;
  }

  Future<void> _cachePhotos(PackingStore store, List<String> crops) async {
    final encoder = await open();
    try {
      for (final crop in crops) {
        await _views(store, crop, encoder);
      }
    } finally {
      await encoder.close();
    }
  }

  Future<List<Float32List>> _views(
    PackingStore store,
    String crop,
    ClipEncoder encoder, {
    bool Function()? cancelled,
  }) async {
    final jpeg = await store.photo(crop);
    // Bump the version for any change to pixels, weights or vector layout.
    final key = '$clipModel-zoom5-rotate4-v1-${sha256.convert(jpeg)}';
    final cached = await store.embeddings(crop, key);
    final length = clipDimensions * clipViewCount;
    if (cached != null &&
        cached.length == length * Float32List.bytesPerElement) {
      final vectors = _split(
        Float32List.view(Uint8List.fromList(cached).buffer),
      );
      if (vectors.every((v) {
        final norm2 = v.fold<double>(0, (sum, x) => sum + x * x);
        return (norm2 - 1).abs() < .001;
      })) {
        return vectors;
      }
    }
    final packed = Float32List(length);
    final inputs = await compute(clipPhotoInputs, jpeg);
    for (final (i, input) in inputs.indexed) {
      if (cancelled?.call() ?? false) return [];
      final vector = _normalize(await encoder.encode(input));
      packed.setAll(i * clipDimensions, vector);
    }
    await store.saveEmbeddings(crop, key, packed.buffer.asUint8List());
    return _split(packed);
  }

  List<Float32List> _split(Float32List packed) => [
    for (var i = 0; i < packed.length; i += clipDimensions)
      Float32List.sublistView(packed, i, i + clipDimensions),
  ];
}

class MobileClipMatcher {
  MobileClipMatcher({
    Future<ClipEncoder> Function() open = MobileClipEncoder.open,
  }) : this.withIndex(MobileClipIndex(open: open));
  MobileClipMatcher.withIndex(this._index);
  final MobileClipIndex _index;
  ClipEncoder? _encoder;
  final _catalog = <int, List<Float32List>>{};
  bool _ready = false, _busy = false, _closed = false;
  bool get ready => _ready && !_closed;
  bool get busy => _busy;

  /// Publish only the complete index. A partial catalog would artificially
  /// increase the winner's lead over similar, still unindexed products.
  Future<void> prepare(PackingStore store, List<CatalogReference> refs) async {
    _busy = true;
    try {
      await _index._pending;
      if (_closed) return;
      final encoder = await _index.open();
      _encoder = encoder;
      for (final ref in refs) {
        for (final crop in ref.crops) {
          if (_closed) return;
          final views = await _index._views(
            store,
            crop,
            encoder,
            cancelled: () => _closed,
          );
          if (_closed) return;
          (_catalog[ref.product.id] ??= []).addAll(views);
        }
      }
      _ready = _catalog.isNotEmpty;
    } catch (error) {
      debugPrint('MobileCLIP index unavailable, using color matching: $error');
    } finally {
      _finish();
    }
  }

  Future<List<ClipHit>> shortlist(FrameBuffer frame, int rotation) async {
    if (!ready || _busy) return [];
    _busy = true;
    try {
      final input = await compute(clipCameraInput, (frame, rotation));
      if (_closed) return [];
      final query = _normalize(await _encoder!.encode(input));
      final hits = <ClipHit>[];
      for (final entry in _catalog.entries) {
        var best = -1.0;
        for (final view in entry.value) {
          var score = 0.0;
          for (var i = 0; i < clipDimensions; i++) {
            score += query[i] * view[i];
          }
          best = math.max(best, score);
        }
        hits.add((id: entry.key, score: best));
      }
      hits.sort((a, b) => b.score.compareTo(a.score));
      return hits.take(3).toList();
    } catch (error) {
      debugPrint('MobileCLIP inference failed, using color matching: $error');
      _ready = false;
      return [];
    } finally {
      _finish();
    }
  }

  // Experimental match cutoffs, pending wearable calibration.
  // An ambiguous result is a miss, not a reason to guess from colors.
  static int? suggestion(List<ClipHit> hits) {
    if (hits.isEmpty || hits.first.score < .71) return null;
    if (hits.length > 1 && hits.first.score - hits[1].score < .06) return null;
    return hits.first.id;
  }

  void dispose() {
    _closed = true;
    if (!_busy) _finish();
  }

  // Do not close the native session while it still owns an in-flight tensor.
  void _finish() {
    _busy = false;
    if (ready) return;
    _catalog.clear();
    _encoder?.close().catchError((Object error) {
      debugPrint('Could not close MobileCLIP: $error');
    });
    _encoder = null;
  }
}
