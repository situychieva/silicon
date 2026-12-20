import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/catalog/package_registration.dart';
import 'package:packcheck/features/packing/data/package_matcher.dart';

import '../../support/package_photo.dart';

void main() {
  test('recovers an off-center label and excludes the counter in both orientations', () {
    for (final (w, h, x, y) in [(288, 512, 48, 256), (384, 216, 150, 10)]) {
      final scene = img.Image(width: w, height: h);
      img.fill(scene, color: img.ColorRgb8(235, 179, 100));
      img.compositeImage(scene, packagePhoto(), dstX: x, dstY: y);
      final preview = decodeUpright(registerPackagePhoto(img.encodeJpg(scene)));
      expect(preview.width, preview.height);
      expect(preview.width, lessThan(200));
      final catalog = {7: PackageImage.photo(preview).reference()!};
      expect(PackageImage.photo(packagePhoto()).match(catalog), 7);
      expect(
        PackageImage.photo(packagePhoto(blue: true)).match(catalog),
        isNull,
      );
      img.fill(scene, color: img.ColorRgb8(235, 179, 100));
      expect(PackageImage.photo(scene).match(catalog), isNull);
    }
  });

  test(
    'keeps a tightly framed label upright and caps its stored dimensions',
    () {
      final label = img.copyResize(packagePhoto(blue: true), width: 720);
      label.exif.imageIfd.orientation = 6;
      final crop = decodeUpright(registerPackagePhoto(img.encodeJpg(label)));
      expect((crop.width, crop.height), (384, 384));
      // The dark bands at top and bottom move to the left and right.
      expect(crop.getPixel(10, 192).b, lessThan(70));
      expect(crop.getPixel(192, 10).b, greaterThan(180));
    },
  );

  test('rejects damaged, tiny and featureless inputs before staging', () {
    for (final bytes in [
      Uint8List.fromList([1, 2, 3]),
      img.encodeJpg(img.copyResize(packagePhoto(), width: 48)),
      img.encodeJpg(img.Image(width: 420, height: 640)),
      img.encodeJpg(
        img.fill(
          img.Image(width: 256, height: 256),
          color: img.ColorRgb8(220, 18, 40),
        ),
      ),
    ]) {
      expect(() => registerPackagePhoto(bytes), throwsFormatException);
    }
  });
}
