import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/local_matching/data/preprocessing.dart';
import 'package:packcheck/features/local_matching/data/reference_views.dart';

import 'fakes.dart';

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

double _meanAbsDiff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  test('crops the central 60% square and scales it to 256 px', () {
    final view = squareView(_testImage(640, 480));
    expect(view, hasLength(256 * 256 * 3));
    // The 288 px square starts at x = 176, y = 96 of the 640 × 480 image.
    expect(view[0], closeTo(255 * 176 / 639, 3));
    expect(view[1], closeTo(255 * 96 / 479, 3));
    // Its four corners fall in the four quadrants.
    int blueAt(int x, int y) => view[(y * 256 + x) * 3 + 2];
    expect(
      [blueAt(5, 5), blueAt(250, 5), blueAt(5, 250), blueAt(250, 250)],
      [0, 80, 160, 240],
    );
  });

  test('converts RGB to channel-first floats in [0, 1]', () {
    final rgb = Uint8List(256 * 256 * 3);
    rgb[0] = 255; // R of the first pixel
    rgb[4] = 51; // G of the second pixel
    rgb[rgb.length - 1] = 102; // B of the last pixel
    final chw = toChw(rgb);
    const plane = 256 * 256;
    expect(chw[0], 1.0);
    expect(chw[plane + 1], closeTo(0.2, 1e-6));
    expect(chw[3 * plane - 1], closeTo(0.4, 1e-6));
  });

  for (final rotation in [0, 90, 180, 270]) {
    test('BGRA frame turned $rotation° matches the upright photo path', () {
      final buffer = _testImage(640, 360);
      final upright = img.copyRotate(buffer, angle: rotation);
      final expected = squareView(upright);
      final actual = squareViewFromFrame(_bgra(buffer), rotation: rotation);
      expect(_meanAbsDiff(actual, expected), lessThan(2.5));
    });
  }

  test('YUV frames convert to the same colors as BGRA frames', () {
    final image = _testImage(640, 360);
    final fromBgra = squareViewFromFrame(_bgra(image), rotation: 90);
    final fromYuv = squareViewFromFrame(_yuv(image), rotation: 90);
    expect(_meanAbsDiff(fromYuv, fromBgra), lessThan(4));
  });

  test('decodes a photo upright and caps its shorter side', () {
    final photo = decodeUpright(
      solidJpeg(200, 10, 10, width: 2000, height: 1500),
    );
    expect(photo.height, kWorkingShortSide);
    expect(photo.width, (2000 * kWorkingShortSide / 1500).round());
    expect(() => decodeUpright(Uint8List(10)), throwsFormatException);
  });

  group('reference views', () {
    test('makes the original plus 20 variations, deterministically', () {
      final photo = _testImage(800, 600);
      final views = generateReferenceViews(photo);
      expect(views, hasLength(kReferenceViews.length));
      expect(kReferenceViews, hasLength(21));
      for (final v in views) {
        expect(v, hasLength(256 * 256 * 3));
      }
      expect(views.first, squareView(photo));
      final again = generateReferenceViews(photo);
      for (var i = 0; i < views.length; i++) {
        expect(again[i], views[i], reason: kReferenceViews[i].id);
      }
    });

    test('every variation differs from the original', () {
      final views = generateReferenceViews(_testImage(800, 600));
      for (var i = 1; i < views.length; i++) {
        expect(
          _meanAbsDiff(views[i], views.first),
          greaterThan(0.5),
          reason: kReferenceViews[i].id,
        );
      }
    });
  });
}
