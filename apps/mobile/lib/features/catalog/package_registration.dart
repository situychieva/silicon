import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'catalog.dart';

/// Run once when a merchant picks a photo. Preview and match the *same* JPEG.
/// The original stays available separately from this small, upright crop.
Uint8List registerPackagePhoto(Uint8List bytes) {
  final image = decodeUpright(bytes);
  final short = math.min(image.width, image.height);
  if (short < 96 || math.max(image.width, image.height) > 3 * short) {
    throw const FormatException('Use a larger photo of one label or lid.');
  }
  final crop = _locate(image, short);
  if (crop.width < 72) {
    throw const FormatException('Move closer so the label fills the photo.');
  }
  final preview = crop.width > 384
      ? img.copyResize(
          crop,
          width: 384,
          interpolation: img.Interpolation.average,
        )
      : crop;
  final jpeg = img.encodeJpg(preview, quality: 90);
  if (!hasPackageDetail(img.decodeJpg(jpeg)!)) {
    throw const FormatException(
      'Too little detail. Retake in good light with the label in focus.',
    );
  }
  return jpeg;
}

/// Require printed detail after compression. Sample brightness at the same
/// scale for new crops and for legacy, potentially rectangular photos.
bool hasPackageDetail(img.Image image) {
  const side = 72, radius = 31;
  final short = math.min(image.width, image.height);
  int scaled(int n) => (n * side / short).round().clamp(side, side * 2);
  final w = scaled(image.width), h = scaled(image.height);
  final row = Uint8List(w);
  var total = 0, edges = 0;
  for (var y = 0; y < h; y++) {
    final dy = y - h ~/ 2;
    final sy = ((y + .5) * image.height / h).floor();
    for (var x = 0; x < w; x++) {
      final dx = x - w ~/ 2;
      final p = image.getPixel(((x + .5) * image.width / w).floor(), sy);
      final luma = (p.r + 2 * p.g + p.b) ~/ 4;
      if (dx * dx + dy * dy <= radius * radius) {
        total++;
        if ((luma - row[x - 1]).abs() + (luma - row[x]).abs() > 50) edges++;
      }
      row[x] = luma;
    }
  }
  return edges >= .04 * total;
}

/// Downweight colors seen around the border (often the counter or a bag).
/// Two-direction contrast favors printed marks over a single straight edge.
/// Saturation keeps some of the wrapper around the lettering in the crop.
Float32List _salience(img.Image image) {
  final w = image.width, h = image.height;
  final border = Int32List(512);
  int bin(img.Pixel p) => (p.r ~/ 32) * 64 + (p.g ~/ 32) * 8 + p.b ~/ 32;
  for (final p in image) {
    if (p.x < 8 || p.y < 8 || p.x >= w - 8 || p.y >= h - 8) {
      border[bin(p)]++;
    }
  }

  final luma = Uint8List(w * h);
  final map = Float32List(w * h);
  for (final p in image) {
    final i = p.y * w + p.x;
    luma[i] = (p.r + 2 * p.g + p.b) ~/ 4;
    if (p.x == 0 || p.y == 0) continue;
    final gx = (luma[i] - luma[i - 1]).abs();
    final gy = (luma[i] - luma[i - w]).abs();
    final high = math.max(p.r, math.max(p.g, p.b));
    final low = math.min(p.r, math.min(p.g, p.b));
    final chroma = (high - low) / math.max(high, 128);
    final contrast = math.min(1, 2 * math.min(gx, gy) / (luma[i] + 32));
    final weight = contrast + .32 * chroma;
    map[i] = weight * weight / math.sqrt(1 + border[bin(p)] / 4);
  }
  return map;
}

// Search at a fixed resolution, regardless of the camera resolution.
// Weight the middle of each disc most heavily.
img.Image _locate(img.Image image, int short) {
  const side = 96;
  // Sample finer steps on small subjects.
  const radii = [12, 14, 16, 18, 20, 22, 24, 28];
  final scale = short / side;
  final small = img.copyResize(
    image,
    width: (image.width / scale).round(),
    height: (image.height / scale).round(),
    interpolation: img.Interpolation.average,
  );
  final w = small.width, h = small.height;
  final map = _salience(small);
  final mean = map.reduce((a, b) => a + b) / map.length;
  var best = 0.0;
  var cx = w ~/ 2, cy = h ~/ 2, radius = side ~/ 2;
  for (final r in radii) {
    final area = r * r + radii.last * radii.last;
    final disc = <(int, double)>[];
    for (var v = -r; v < r; v++) {
      for (var u = -r; u < r; u++) {
        final d = (u * u + v * v) / (r * r);
        if (d < 1) disc.add((v * w + u, 1 - d * d));
      }
    }
    for (var y = r; y <= h - r; y += 2) {
      for (var x = r; x <= w - r; x += 2) {
        final center = y * w + x;
        var sum = 0.0;
        for (final (offset, weight) in disc) {
          sum += (map[center + offset] - mean) * weight;
        }
        // Normalize for area with a floor so tiny isolated lettering
        // doesn't beat a whole label. Prefer the center on close calls.
        final dx = (2 * x - w) / w, dy = (2 * y - h) / h;
        final score = sum / area * (1 - .1 * (dx * dx + dy * dy));
        if (score > best) {
          best = score;
          cx = x;
          cy = y;
          radius = r;
        }
      }
    }
  }

  // Leave a small margin around the mark. Keep the full label when a
  // close-up already has detail throughout the frame.
  if (math.max(w, h) <= side * 1.1 && best < 2 * mean) {
    return img.copyCrop(
      image,
      x: (image.width - short) ~/ 2,
      y: (image.height - short) ~/ 2,
      width: short,
      height: short,
    );
  }
  final padded = math.min(side ~/ 2, radius + 1);
  final size = (2 * padded * scale).round();
  return img.copyCrop(
    image,
    x: ((cx - padded) * scale).round().clamp(0, image.width - size),
    y: ((cy - padded) * scale).round().clamp(0, image.height - size),
    width: size,
    height: size,
  );
}
