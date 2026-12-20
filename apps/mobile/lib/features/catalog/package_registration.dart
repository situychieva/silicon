import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import 'catalog.dart';

const _side = 640;

/// One still per request. Release the model before returning to the catalog.
Future<List<double>> detectPackages(Uint8List rgb) async {
  final session = await OnnxRuntime().createSessionFromAsset(
    'assets/models/yoloe_26n_catalog_v1.onnx',
    options: OrtSessionOptions(intraOpNumThreads: 2),
  );
  OrtValue? input;
  Map<String, OrtValue>? result;
  try {
    input = await OrtValue.fromList(rgb, [1, 3, _side, _side]);
    result = await session.run({'rgb': input});
    return (await result['boxes']!.asFlattenedList()).cast<double>();
  } finally {
    await Future.wait([
      if (input != null) input.dispose(),
      for (final value in result?.values ?? const <OrtValue>[]) value.dispose(),
      session.close(),
    ]);
  }
}

/// Null means keep the original file, including its full framing and metadata.
/// Unreadable files are still errors, independent of whether inference works.
Future<Uint8List?> registerPackagePhoto(
  Uint8List bytes, {
  Future<List<double>> Function(Uint8List) detect = detectPackages,
}) async {
  final image = await compute(decodeUpright, bytes);
  if (math.min(image.width, image.height) < 96) return null;
  try {
    final boxes = await detect(await compute(_modelInput, image));
    final box = _singlePackage(boxes);
    if (box == null) return null;
    return await compute(_crop, (image, box));
  } catch (error) {
    debugPrint('Catalog crop unavailable: $error');
    return null;
  }
}

// Center the upright image on a gray square without stretching it. Use the
// same rounded viewport when projecting boxes back onto the original.
Rect _viewport(img.Image image) {
  final scale = _side / math.max(image.width, image.height);
  final w = (image.width * scale).round().clamp(1, _side);
  final h = (image.height * scale).round().clamp(1, _side);
  return Rect.fromLTWH(
    ((_side - w) ~/ 2).toDouble(),
    ((_side - h) ~/ 2).toDouble(),
    w.toDouble(),
    h.toDouble(),
  );
}

Uint8List _modelInput(img.Image image) {
  final area = _viewport(image);
  final scaled = img.copyResize(
    image,
    width: area.width.toInt(),
    height: area.height.toInt(),
    interpolation: img.Interpolation.linear,
  );
  const plane = _side * _side;
  final rgb = Uint8List(3 * plane)..fillRange(0, 3 * plane, 114);
  for (final p in scaled) {
    final i = (area.top.toInt() + p.y) * _side + area.left.toInt() + p.x;
    rgb[i] = p.r.toInt();
    rgb[i + plane] = p.g.toInt();
    rgb[i + 2 * plane] = p.b.toInt();
  }
  return rgb;
}

// A package can trigger several prompts. Accept overlapping detections of
// the same item, but never guess which of two separate items to keep.
Rect? _singlePackage(List<double> boxes) {
  if (boxes.length != 16 * 6) return null;
  Rect? best;
  var score = 0.0;
  for (var i = 0; i < boxes.length; i += 6) {
    final confidence = boxes[i + 4];
    if (confidence < .25) continue;
    final box = Rect.fromLTRB(
      boxes[i],
      boxes[i + 1],
      boxes[i + 2],
      boxes[i + 3],
    );
    if (!confidence.isFinite || !box.isFinite || box.isEmpty) return null;
    if (best != null) {
      final overlap = box.intersect(best);
      if (overlap.isEmpty ||
          overlap.width * overlap.height <
              .7 * math.min(box.width * box.height, best.width * best.height)) {
        return null;
      }
    }
    if (confidence > score) {
      best = box;
      score = confidence;
    }
  }
  return best;
}

Uint8List? _crop((img.Image, Rect) input) {
  final (image, box) = input;
  final area = _viewport(image);
  final visible = box.intersect(area);
  if (visible.isEmpty) return null;
  final sx = image.width / area.width, sy = image.height / area.height;
  final w = visible.width * sx, h = visible.height * sy;
  if (math.min(w, h) < 72) return null;

  // Give the package a small margin. Preserve tall bottles even when a
  // square around the whole bottle would extend outside the photograph.
  final side = (1.1 * math.max(w, h)).round();
  final width = math.min(side, image.width),
      height = math.min(side, image.height);
  if (width == image.width && height == image.height) return null;
  final cx = (visible.center.dx - area.left) * sx;
  final cy = (visible.center.dy - area.top) * sy;
  final crop = img.copyCrop(
    image,
    x: (cx - width / 2).round().clamp(0, image.width - width),
    y: (cy - height / 2).round().clamp(0, image.height - height),
    width: width,
    height: height,
  );
  final jpeg = encodeResizedJpeg(crop, 384);
  return hasPackageDetail(img.decodeJpg(jpeg)!) ? jpeg : null;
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
