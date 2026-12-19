import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/data/capture.dart';

void main() {
  test('receipt photos are scaled to the readable limit', () {
    final big = img.encodeJpg(
      img.Image(width: 4032, height: 3024),
      quality: 50,
    );
    final out = img.decodeJpg(resizeJpeg(big, kReceiptLongestSide))!;
    expect(out.width, kReceiptLongestSide);
    expect(out.height, 2304);
  });
}
