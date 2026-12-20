import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../packing/data/frame_buffer.dart';

const rotationDuration = Duration(seconds: 5);
const rotationSamples = 10;
const maxPackagePhotos = 3;

/// Take the first available frame of each half-second. Do not fill a missed
/// interval with a burst of nearly identical frames.
class RotationSampler {
  int _last = -1;

  bool accept(Duration elapsed) {
    final slot =
        elapsed.inMicroseconds *
        rotationSamples ~/
        rotationDuration.inMicroseconds;
    if (slot <= _last || slot >= rotationSamples) return false;
    _last = slot;
    return true;
  }
}

typedef RotationFrame = ({Uint8List jpeg, double detail, Uint8List colors});

/// Encode the entire upright frame. The small center sample is only for
/// comparing candidates and never becomes the saved image.
RotationFrame rotationFrame((FrameBuffer, int) input) {
  final (frame, rotation) = input;
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  final image = img.Image(width: frame.width, height: frame.height);
  for (final p in image) {
    read(p.x, p.y, rgb);
    p.setRgb(rgb[0], rgb[1], rgb[2]);
  }
  final upright = rotation == 0
      ? image
      : img.copyRotate(image, angle: rotation);
  final side = (math.min(upright.width, upright.height) * .65).round();
  final center = img.copyCrop(
    upright,
    x: (upright.width - side) ~/ 2,
    y: (upright.height - side) ~/ 2,
    width: side,
    height: side,
  );
  final sample = img.copyResize(
    center,
    width: 128,
    interpolation: img.Interpolation.average,
  );
  var detail = 0.0;
  // A sharp printed edge has a high second derivative.
  for (var y = 1; y < 127; y++) {
    for (var x = 1; x < 127; x++) {
      detail +=
          (4 * sample.getPixel(x, y).luminance -
                  sample.getPixel(x - 1, y).luminance -
                  sample.getPixel(x + 1, y).luminance -
                  sample.getPixel(x, y - 1).luminance -
                  sample.getPixel(x, y + 1).luminance)
              .abs();
    }
  }
  final colors = img.copyResize(
    sample,
    width: 12,
    interpolation: img.Interpolation.average,
  );
  return (
    jpeg: img.encodeJpg(upright, quality: 92),
    detail: detail,
    colors: colors.getBytes(),
  );
}

double _difference(Uint8List a, Uint8List b) {
  var delta = 0;
  for (var i = 0; i < a.length; i++) {
    delta += (a[i] - b[i]).abs();
  }
  return delta / a.length;
}

/// Lead with the clearest view. Prefer different colors and layouts over
/// near duplicates. Time separation breaks ties for similar-looking sides.
List<int> suggestAngles(List<RotationFrame> frames) {
  final picks = <int>[];
  while (picks.length < maxPackagePhotos) {
    var best = -1;
    var score = -1.0;
    for (final (i, frame) in frames.indexed) {
      if (picks.contains(i)) continue;
      var distance = 64.0;
      var gap = frames.length;
      for (final j in picks) {
        gap = math.min(gap, (i - j).abs());
        distance = math.min(
          distance,
          _difference(frame.colors, frames[j].colors),
        );
      }
      final value =
          (1 + frame.detail) * (1 + distance) * (1 + gap / frames.length);
      if (value > score) {
        score = value;
        best = i;
      }
    }
    if (best < 0) break;
    picks.add(best);
  }
  return picks;
}
