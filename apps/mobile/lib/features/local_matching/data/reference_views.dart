import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'preprocessing.dart';

/// Bump when a view below changes. Part of the index version, so stale
/// vectors are rebuilt.
///
/// The groups follow `docs/benchmarks/packaging-2026-12-19.md#reference-views`.
/// The benchmark does not record magnitudes for perspective and appearance;
/// the values here are our own starting points.
const kReferenceViewsVersion = 'views21-v1';

/// Everything that decides a reference vector, besides the encoder.
const kIndexPreprocessingVersion =
    '$kPreprocessingVersion+$kReferenceViewsVersion';

enum ViewGroup { original, rotation, shift, zoom, perspective, appearance }

class ReferenceView {
  const ReferenceView(this.id, this.group);

  final String id;
  final ViewGroup group;
}

/// The original 60% view plus 20 deterministic variations, in index order.
const kReferenceViews = [
  ReferenceView('original', ViewGroup.original),
  ReferenceView('rotate-30', ViewGroup.rotation),
  ReferenceView('rotate-15', ViewGroup.rotation),
  ReferenceView('rotate+15', ViewGroup.rotation),
  ReferenceView('rotate+30', ViewGroup.rotation),
  ReferenceView('shift-left', ViewGroup.shift),
  ReferenceView('shift-right', ViewGroup.shift),
  ReferenceView('shift-up', ViewGroup.shift),
  ReferenceView('shift-down', ViewGroup.shift),
  ReferenceView('zoom-40', ViewGroup.zoom),
  ReferenceView('zoom-50', ViewGroup.zoom),
  ReferenceView('zoom-75', ViewGroup.zoom),
  ReferenceView('zoom-90', ViewGroup.zoom),
  ReferenceView('tilt-left', ViewGroup.perspective),
  ReferenceView('tilt-right', ViewGroup.perspective),
  ReferenceView('tilt-top', ViewGroup.perspective),
  ReferenceView('tilt-bottom', ViewGroup.perspective),
  ReferenceView('darker', ViewGroup.appearance),
  ReferenceView('brighter', ViewGroup.appearance),
  ReferenceView('warmer', ViewGroup.appearance),
  ReferenceView('blur', ViewGroup.appearance),
];

const _shift = 0.10;
const _tiltInset = 0.15;

/// Generates every view in [kReferenceViews] from one decoded packaging photo
/// (see [decodeUpright]). Returns packed 256 × 256 RGB bytes per view.
///
/// Pure Dart, so iOS and Android produce identical pixels.
List<Uint8List> generateReferenceViews(img.Image photo) {
  final w = photo.width;
  final h = photo.height;
  final side = kCenterFraction * math.min(w, h);

  Uint8List rotated(double degrees) {
    final r = img.copyRotate(
      photo,
      angle: degrees,
      interpolation: img.Interpolation.linear,
    );
    // Same pixel size as the original view, centered on the larger canvas.
    return squareView(r, fraction: side / math.min(r.width, r.height));
  }

  Uint8List tilted(String edge) {
    final x1 = (w - 1).toDouble();
    final y1 = (h - 1).toDouble();
    final dx = _tiltInset * w;
    final dy = _tiltInset * h;
    // The named edge of the source quad is shorter, so after rectifying it
    // looks closer to the camera.
    final (tl, tr, bl, br) = switch (edge) {
      'left' => (
        img.Point(0, dy),
        img.Point(x1, 0),
        img.Point(0, y1 - dy),
        img.Point(x1, y1),
      ),
      'right' => (
        img.Point(0, 0),
        img.Point(x1, dy),
        img.Point(0, y1),
        img.Point(x1, y1 - dy),
      ),
      'top' => (
        img.Point(dx, 0),
        img.Point(x1 - dx, 0),
        img.Point(0, y1),
        img.Point(x1, y1),
      ),
      _ => (
        img.Point(0, 0),
        img.Point(x1, 0),
        img.Point(dx, y1),
        img.Point(x1 - dx, y1),
      ),
    };
    final warped = img.copyRectify(
      photo,
      topLeft: tl,
      topRight: tr,
      bottomLeft: bl,
      bottomRight: br,
      interpolation: img.Interpolation.linear,
      toImage: img.Image(width: w, height: h, numChannels: 3),
    );
    return squareView(warped);
  }

  final original = squareView(photo);

  return [
    original,
    rotated(-30),
    rotated(-15),
    rotated(15),
    rotated(30),
    squareView(photo, centerX: 0.5 - _shift),
    squareView(photo, centerX: 0.5 + _shift),
    squareView(photo, centerY: 0.5 - _shift),
    squareView(photo, centerY: 0.5 + _shift),
    squareView(photo, fraction: 0.40),
    squareView(photo, fraction: 0.50),
    squareView(photo, fraction: 0.75),
    squareView(photo, fraction: 0.90),
    tilted('left'),
    tilted('right'),
    tilted('top'),
    tilted('bottom'),
    _scaleChannels(original, 0.7, 0.7, 0.7),
    _scaleChannels(original, 1.3, 1.3, 1.3),
    _scaleChannels(original, 1.08, 1.0, 0.88),
    rgbBytes(
      img.gaussianBlur(imageFromRgb(Uint8List.fromList(original)), radius: 2),
    ),
  ];
}

Uint8List _scaleChannels(Uint8List rgb, double r, double g, double b) {
  final out = Uint8List(rgb.length);
  for (var i = 0; i < rgb.length; i += 3) {
    out[i] = (rgb[i] * r).round().clamp(0, 255);
    out[i + 1] = (rgb[i + 1] * g).round().clamp(0, 255);
    out[i + 2] = (rgb[i + 2] * b).round().clamp(0, 255);
  }
  return out;
}
