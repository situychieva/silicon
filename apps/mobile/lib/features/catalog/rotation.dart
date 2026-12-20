import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../packing/data/frame_buffer.dart';

const rotationDuration = Duration(seconds: 5);
const rotationSamples = 10;
const maxPackagePhotos = rotationSamples;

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

/// Encode the full frame upright for the same registration as a still photo.
Uint8List rotationFrame((FrameBuffer, int) input) {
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
  return img.encodeJpg(upright, quality: 92);
}
