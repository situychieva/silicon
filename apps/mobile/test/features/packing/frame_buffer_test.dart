import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_encoder.dart';

/// Smooth gradients plus a different blue level per quadrant, so both
/// orientation and position errors show up.
img.Image _testImage(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final quadrant = (x < width / 2 ? 0 : 1) + (y < height / 2 ? 0 : 2);
      image.setPixelRgb(
        x,
        y,
        (255 * x / (width - 1)).round(),
        (255 * y / (height - 1)).round(),
        quadrant * 80,
      );
    }
  }
  return image;
}

FrameBuffer _bgra(img.Image image) {
  final bytes = Uint8List(image.width * image.height * 4);
  for (final p in image) {
    final i = (p.y * image.width + p.x) * 4;
    bytes[i] = p.b.toInt();
    bytes[i + 1] = p.g.toInt();
    bytes[i + 2] = p.r.toInt();
    bytes[i + 3] = 255;
  }
  return FrameBuffer(
    width: image.width,
    height: image.height,
    format: FrameFormat.bgra8888,
    planes: [FramePlane(bytes: bytes, bytesPerRow: image.width * 4)],
  );
}

/// Android-style YUV_420_888 with interleaved chroma (pixel stride 2).
FrameBuffer _yuv(img.Image image) {
  final w = image.width;
  final h = image.height;
  final y = Uint8List(w * h);
  final cw = w ~/ 2;
  final ch = h ~/ 2;
  final u = Uint8List(cw * ch * 2);
  final v = Uint8List(cw * ch * 2);
  for (final p in image) {
    final r = p.r, g = p.g, b = p.b;
    y[p.y * w + p.x] = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(
      0,
      255,
    );
    if (p.x.isEven && p.y.isEven) {
      final i = (p.y ~/ 2) * cw * 2 + (p.x ~/ 2) * 2;
      u[i] = (128 - 0.168736 * r - 0.331264 * g + 0.5 * b).round().clamp(
        0,
        255,
      );
      v[i] = (128 + 0.5 * r - 0.418688 * g - 0.081312 * b).round().clamp(
        0,
        255,
      );
    }
  }
  return FrameBuffer(
    width: w,
    height: h,
    format: FrameFormat.yuv420,
    planes: [
      FramePlane(bytes: y, bytesPerRow: w, bytesPerPixel: 1),
      FramePlane(bytes: u, bytesPerRow: cw * 2, bytesPerPixel: 2),
      FramePlane(bytes: v, bytesPerRow: cw * 2, bytesPerPixel: 2),
    ],
  );
}

// Retain the original image-based implementation here to catch changes in
// rounding, boundary pixels and rotate-after-resize order.
Float32List _original(FrameBuffer frame, int rotation) {
  final side = (min(frame.width, frame.height) * .60).round();
  final left = (frame.width - side) ~/ 2;
  final top = (frame.height - side) ~/ 2;
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  final square = img.Image(width: side, height: side);
  for (final p in square) {
    read(left + p.x, top + p.y, rgb);
    p.setRgb(rgb[0], rgb[1], rgb[2]);
  }
  var image = img.copyResize(
    square,
    width: clipSide,
    height: clipSide,
    interpolation: side > clipSide
        ? img.Interpolation.average
        : img.Interpolation.linear,
  );
  if (rotation != 0) image = img.copyRotate(image, angle: rotation);
  const plane = clipSide * clipSide;
  final result = Float32List(plane * 3);
  var i = 0;
  for (final p in image) {
    result[i] = p.r / 255;
    result[plane + i] = p.g / 255;
    result[2 * plane + i++] = p.b / 255;
  }
  return result;
}

FrameBuffer _noise(int width, int height, int planes) {
  final random = Random(width);
  FramePlane plane(int w, int h, int step) {
    final stride = w * step + 16;
    final bytes = Uint8List(stride * h);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return FramePlane(bytes: bytes, bytesPerRow: stride, bytesPerPixel: step);
  }

  return FrameBuffer(
    width: width,
    height: height,
    format: planes == 1 ? FrameFormat.bgra8888 : FrameFormat.yuv420,
    planes: [
      plane(width, height, planes == 1 ? 4 : 1),
      for (var i = 1; i < planes; i++)
        plane((width + 1) ~/ 2, (height + 1) ~/ 2, i == 1 ? 2 : 1),
    ],
  );
}

void main() {
  for (final (w, h) in [
    (51, 77),
    (640, 360),
    (427, 512),
    (1280, 720),
    (1080, 1920),
  ]) {
    test('exact tensor parity at ${w}x$h with padded rows', () {
      for (final planes in [1, 2, 3]) {
        final frame = _noise(w, h, planes);
        for (final angle in [0, 90, 180, 270]) {
          final actual = clipCameraInput((frame, angle));
          final expected = _original(frame, angle);
          expect(
            listEquals(actual, expected),
            isTrue,
            reason: '$planes planes, $angle degrees',
          );
        }
      }
    });
  }

  test('MobileCLIP receives aligned RGB crops from iOS and Android', () {
    final landscape = _testImage(640, 360);
    final ios = clipCameraInput((
      _bgra(img.copyRotate(landscape, angle: 90)),
      0,
    ));
    final android = clipCameraInput((_yuv(landscape), 90));
    var error = 0.0;
    for (var i = 0; i < ios.length; i++) {
      error += (ios[i] - android[i]).abs();
    }
    expect(error / ios.length, lessThan(.01));
  });

  test('BGRA frames read back the original colors', () {
    final image = _testImage(64, 36);
    final read = pixelReader(_bgra(image));
    final rgb = Int32List(3);
    for (final (x, y) in [(0, 0), (63, 0), (10, 30), (63, 35)]) {
      read(x, y, rgb);
      final p = image.getPixel(x, y);
      expect(rgb, [p.r, p.g, p.b], reason: '($x, $y)');
    }
  });

  test('YUV frames convert to the same colors as BGRA frames', () {
    final image = _testImage(64, 36);
    final bgra = pixelReader(_bgra(image));
    final yuv = pixelReader(_yuv(image));
    final a = Int32List(3), b = Int32List(3);
    var sum = 0, n = 0;
    for (var y = 0; y < 36; y++) {
      for (var x = 0; x < 64; x++) {
        bgra(x, y, a);
        yuv(x, y, b);
        for (var c = 0; c < 3; c++) {
          sum += (a[c] - b[c]).abs();
          n++;
        }
      }
    }
    expect(sum / n, lessThan(6));
  });
}
