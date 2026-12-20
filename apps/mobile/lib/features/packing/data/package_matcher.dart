import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../domain/bag_frame.dart';
import 'frame_buffer.dart';

const _side = 72;
const _colors = 4 + 3 * 12;
const _bins = 2 * _colors;

// Four neutral tones, then twelve hues at three levels of chroma. Keep
// black and white lettering separate from the colors of the wrapper.
int _color(int r, int g, int b) {
  final high = math.max(r, math.max(g, b));
  final range = high - math.min(r, math.min(g, b));
  if (high < 75) return 0;
  if (range < high * .26) {
    return high < 140
        ? 1
        : high < 195
        ? 2
        : 3;
  }
  final hue = high == r
      ? (g - b) / range
      : high == g
      ? 2 + (b - r) / range
      : 4 + (r - g) / range;
  final offset = range < 64
      ? 4
      : range < 112
      ? 16
      : 28;
  return offset + (hue * 2 + .1).round() % 12;
}

/// Compact views of one product. Angles of the same package must never
/// compete for the runner-up spot in the ambiguity check.
class PackageSignature {
  PackageSignature._(this._views);

  final List<Float32List> _views;

  static PackageSignature? combine(Iterable<PackageSignature> photos) {
    final views = photos.expand((photo) => photo._views).toList();
    return views.isEmpty ? null : PackageSignature._(views);
  }

  // Both histograms store square roots of frequencies, so this dot product
  // gives the Bhattacharyya coefficient. Compare by Hellinger distance.
  double _distance(Float32List patch) {
    var best = 0.0;
    for (final view in _views) {
      var overlap = 0.0;
      for (var i = 0; i < patch.length; i++) {
        overlap += patch[i] * view[i];
      }
      best = math.max(best, overlap);
    }
    return math.sqrt(math.max(0, 1 - best));
  }
}

/// A small color and edge map. The camera can sample this independently
/// of JPEG encoding and OCR, including while a label read is pending.
class PackageImage {
  PackageImage._(int w, int h, PixelReader read)
    : _width = (w * _side / math.min(w, h)).round().clamp(_side, 2 * _side),
      _height = (h * _side / math.min(w, h)).round().clamp(_side, 2 * _side) {
    _pixels = Uint8List(_width * _height);
    final luma = Uint8List(_pixels.length);
    final rgb = Int32List(3);
    for (var y = 0; y < _height; y++) {
      for (var x = 0; x < _width; x++) {
        read(
          ((x + .5) * w / _width).floor(),
          ((y + .5) * h / _height).floor(),
          rgb,
        );
        final i = y * _width + x;
        luma[i] = (rgb[0] + 2 * rgb[1] + rgb[2]) ~/ 4;
        _pixels[i] = _color(rgb[0], rgb[1], rgb[2]);
        if (x == 0 || y == 0) continue;
        final contrast =
            (luma[i] - luma[i - 1]).abs() + (luma[i] - luma[i - _width]).abs();
        if (contrast > 50) _pixels[i] += _colors;
      }
    }
  }

  factory PackageImage.camera(FrameBuffer frame, {int rotation = 0}) {
    final read = pixelReader(frame);
    final sideways = rotation == 90 || rotation == 270;
    return PackageImage._(
      sideways ? frame.height : frame.width,
      sideways ? frame.width : frame.height,
      (x, y, rgb) {
        switch (rotation) {
          case 90:
            read(y, frame.height - 1 - x, rgb);
          case 180:
            read(frame.width - 1 - x, frame.height - 1 - y, rgb);
          case 270:
            read(frame.width - 1 - y, x, rgb);
          default:
            read(x, y, rgb);
        }
      },
    );
  }

  factory PackageImage.photo(img.Image image) =>
      PackageImage._(image.width, image.height, (x, y, rgb) {
        final p = image.getPixel(x, y);
        rgb[0] = p.r.toInt();
        rgb[1] = p.g.toInt();
        rgb[2] = p.b.toInt();
      });

  final int _width, _height;
  late final Uint8List _pixels;

  // Three equal-area rings retain the contrast of a logo against its
  // wrapper even when a lid or camera turns. Reuse one buffer per frame.
  bool _describe(Float32List bins, int cx, int cy, int radius) {
    bins.fillRange(0, bins.length, 0);
    final r2 = radius * radius;
    var total = 0, edges = 0;
    for (var y = -radius; y <= radius; y++) {
      for (var x = -radius; x <= radius; x++) {
        final d = x * x + y * y;
        if (d > r2) continue;
        total++;
        final ring = d * 3 < r2
            ? 0
            : d * 3 < 2 * r2
            ? 1
            : 2;
        final color = _pixels[(cy + y) * _width + cx + x];
        if (color >= _colors) edges++;
        bins[ring * _bins + color]++;
      }
    }
    // A flat color alone is too easy to find on the bag or counter.
    if (edges < .04 * total) return false;
    for (var i = 0; i < bins.length; i++) {
      bins[i] = math.sqrt(bins[i] / total);
    }
    return true;
  }

  PackageSignature? reference() {
    final bins = Float32List(3 * _bins);
    if (!_describe(bins, _width ~/ 2, _height ~/ 2, 31)) return null;
    return PackageSignature._([bins]);
  }

  /// Search for a prominent package, ranking distinct products across the
  /// entire catalog. Many overlapping crops can match the same product.
  int? match(Map<int, PackageSignature> catalog) => locate(catalog)?.id;

  ({int id, ImageRegion region})? locate(Map<int, PackageSignature> catalog) {
    if (catalog.isEmpty) return null;
    final regions = <int, ImageRegion>{};
    final distances = {for (final id in catalog.keys) id: 1.0};
    final patch = Float32List(3 * _bins);
    for (final radius in const [11, 14, 18, 23, 28, 33]) {
      final step = radius ~/ 3;
      for (var y = radius; y < _height - radius; y += step) {
        for (var x = radius; x < _width - radius; x += step) {
          if (!_describe(patch, x, y, radius)) continue;
          catalog.forEach((id, ref) {
            final d = ref._distance(patch);
            if (d >= distances[id]!) return;
            distances[id] = d;
            regions[id] = (
              left: (x - radius) / _width,
              top: (y - radius) / _height,
              right: (x + radius) / _width,
              bottom: (y + radius) / _height,
            );
          });
        }
      }
    }

    int? winner;
    double best = 1, second = 1;
    for (final entry in distances.entries) {
      if (entry.value < best) {
        second = best;
        best = entry.value;
        winner = entry.key;
      } else {
        second = math.min(second, entry.value);
      }
    }
    // Require both a close match and a clear lead over lookalikes.
    return best <= .32 && second - best >= .06 && winner != null
        ? (id: winner, region: regions[winner]!)
        : null;
  }
}
