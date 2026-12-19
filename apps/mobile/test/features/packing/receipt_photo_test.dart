import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/packing/data/capture.dart';

void main() {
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
