import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/packing/data/capture.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';

FrameBuffer _luma(img.Image image) => FrameBuffer(
  width: image.width,
  height: image.height,
  format: FrameFormat.yuv420,
  planes: [
    FramePlane(
      bytes: image.getBytes(order: img.ChannelOrder.red),
      bytesPerRow: image.width,
    ),
  ],
);

void main() {
  test('a textured background without plain paper stays idle', () {
    final noise = Random(42);
    final frame = img.Image(width: 256, height: 384, numChannels: 1);
    for (final pixel in frame) {
      pixel.r = noise.nextInt(256);
    }
    final buffer = _luma(frame);
    final gate = ReceiptGate()..region = const Rect.fromLTWH(0, 0, 1, 1);
    for (var i = 0; i < 12; i++) {
      expect(gate.sample(buffer), isNot(PaperState.steady));
    }
  });

  test('moving a single line on plain paper must settle before capture', () {
    FrameBuffer lineAt(int y) {
      final page = img.Image(width: 256, height: 384);
      img.fill(page, color: img.ColorRgb8(210, 210, 210));
      img.drawString(
        page,
        '1 x Tea',
        font: img.arial24,
        x: 70,
        y: y,
        color: img.ColorRgb8(50, 50, 50),
      );
      return _luma(page);
    }

    final gate = ReceiptGate()..region = const Rect.fromLTWH(0, 0, 1, 1);
    final top = lineAt(50), bottom = lineAt(260);
    for (var i = 0; i < 8; i++) {
      expect(gate.sample(i.isEven ? top : bottom), PaperState.moving);
    }
    expect(gate.sample(bottom), PaperState.moving);
    expect(gate.sample(bottom), PaperState.moving);
    expect(gate.sample(bottom), PaperState.steady);
  });

  test(
    'one shaded item in the guide triggers capture in every orientation',
    () {
      final frame = img.Image(width: 480, height: 640);
      img.fillRect(
        frame,
        x1: 48,
        y1: 96,
        x2: 236,
        y2: 260,
        color: img.ColorRgb8(145, 145, 145),
      );
      const guide = Rect.fromLTWH(.1, .15, .4, .5);
      final gate = ReceiptGate()..region = guide;
      final blank = _luma(frame);
      for (var i = 0; i < 10; i++) {
        expect(gate.sample(blank), isNot(PaperState.steady));
      }
      img.drawString(
        frame,
        '2 x Apple pie',
        font: img.arial24,
        x: 62,
        y: 152,
        color: img.ColorRgb8(85, 85, 85),
      );
      for (final rotation in [0, 90, 180, 270]) {
        final sensor = _luma(img.copyRotate(frame, angle: 360 - rotation));
        PaperState sample() => gate.sample(sensor, rotation: rotation);
        expect(sample(), PaperState.moving);
        expect(gate.detected, isFalse);
        expect(sample(), PaperState.moving);
        expect(gate.detected, isTrue);
        expect(sample(), PaperState.moving);
        expect(sample(), PaperState.steady);
        // One automatic retry, then no more photos of the same view.
        expect(
          List.generate(
            24,
            (_) => sample(),
          ).where((s) => s == PaperState.steady),
          hasLength(1),
        );
      }
      gate.region = const Rect.fromLTWH(.5, .15, .4, .5);
      final outside = _luma(frame);
      expect(gate.sample(outside), PaperState.moving);
      expect(gate.sample(outside), PaperState.moving);
      expect(gate.sample(outside), PaperState.absent);
      expect(gate.detected, isFalse);
    },
  );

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
