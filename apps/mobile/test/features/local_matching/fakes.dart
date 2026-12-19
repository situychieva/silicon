import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:packcheck/features/local_matching/data/image_encoder.dart';
import 'package:packcheck/features/local_matching/domain/catalog_index.dart';

/// Encodes a view as its mean color, so photos of different solid colors get
/// clearly different vectors and identical colors match exactly.
class MeanColorEncoder implements ImageEncoder {
  MeanColorEncoder({this.id = 'fake-encoder'});

  @override
  final String id;

  int calls = 0;
  bool closed = false;

  @override
  Future<Float32List> encode(Float32List chw) async {
    calls++;
    final plane = chw.length ~/ 3;
    final v = Float32List(kEmbeddingSize);
    for (var c = 0; c < 3; c++) {
      var sum = 0.0;
      for (var i = 0; i < plane; i++) {
        sum += chw[c * plane + i];
      }
      v[c] = sum / plane;
    }
    v[3] = 0.05;
    return l2Normalize(v);
  }

  @override
  Future<void> close() async => closed = true;
}

/// A JPEG of one solid color.
Uint8List solidJpeg(int r, int g, int b, {int width = 320, int height = 240}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodeJpg(image, quality: 95);
}

/// A unit vector pointing along axis [i].
Float32List axis(int i, {double scale = 1}) =>
    Float32List(kEmbeddingSize)..[i] = scale;

/// A unit vector between axes [i] and [j].
Float32List blend(int i, int j, double wi) {
  final v = Float32List(kEmbeddingSize)
    ..[i] = wi
    ..[j] = 1 - wi;
  return l2Normalize(v);
}
