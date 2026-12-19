import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/packing/data/capture.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';

void main() {
  test('dense print tolerates a small shake but rejects broad movement', () {
    final gate = ReceiptGate()..region = const Rect.fromLTWH(0, 0, 1, 1);
    PaperState sample(int shift, {bool obstructed = false}) {
      final luma = Uint8List(64 * 96)..fillRange(0, 64 * 96, 225);
      for (var y = 0; y < 96; y += 2) {
        for (var x = shift; x < 64; x += 4) {
          luma[y * 64 + x] = 35;
        }
      }
      if (obstructed) luma.fillRange(0, 64 * 18, 60);
      return gate.sample(
        FrameBuffer(
          width: 64,
          height: 96,
          format: FrameFormat.yuv420,
          planes: [FramePlane(bytes: luma, bytesPerRow: 64)],
        ),
      );
    }

    for (var i = 0; i < 6; i++) {
      expect(sample(i % 2, obstructed: i.isOdd), PaperState.moving);
    }
    expect(sample(0), PaperState.moving);
    expect(sample(1), PaperState.moving);
    expect(sample(0), PaperState.moving);
    expect(sample(1), PaperState.steady);
  });

  test('keeps the guide and a margin at the original resolution', () {
    final frame = img.Image(width: 400, height: 300);
    img.fillRect(
      frame,
      x1: 160,
      y1: 75,
      x2: 239,
      y2: 224,
      color: img.ColorRgb8(255, 255, 255),
    );
    const guide = Rect.fromLTWH(.4, .25, .2, .5);
    final photo = img.decodeJpg(encodeReceipt((img.encodeJpg(frame), guide)))!;
    expect((photo.width, photo.height), (160, 210));
    expect(photo.getPixel(0, 0).r, lessThan(10));
    expect(photo.getPixel(42, 32).r, greaterThan(240));
    expect(photo.getPixel(117, 177).r, greaterThan(240));
  });

  test('portrait photos keep the full frame up to the size limit', () {
    final big = img.encodeJpg(
      img.Image(width: 3024, height: 4032),
      quality: 50,
    );
    const guide = Rect.fromLTWH(.4, .25, .2, .5);
    final out = img.decodeJpg(encodeReceipt((big, guide)))!;
    expect(out.width, 2304);
    expect(out.height, kReceiptLongestSide);
  });
}
