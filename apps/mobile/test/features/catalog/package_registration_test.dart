import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/catalog/package_registration.dart';

import '../../support/package_photo.dart';

List<double> boxes(List<double> rows) =>
    List<double>.filled(96, 0)..setAll(0, rows);

void main() {
  test(
    'maps the detected box back through portrait and landscape padding',
    () async {
      for (final (w, h, x, y) in [(320, 640, 48, 256), (640, 320, 150, 10)]) {
        final scene = img.Image(width: w, height: h);
        img.fill(scene, color: img.ColorRgb8(235, 179, 100));
        img.compositeImage(scene, packagePhoto(), dstX: x, dstY: y);
        final left = x + (640 - w) / 2, top = y + (640 - h) / 2;
        final jpeg = await registerPackagePhoto(
          img.encodeJpg(scene),
          detect: (rgb) async {
            expect(rgb, hasLength(640 * 640 * 3));
            expect(rgb.first, 114);
            final i = top.toInt() * 640 + left.toInt();
            expect(rgb[i], closeTo(35, 10));
            return boxes([
              left,
              top,
              left + 144,
              top + 144,
              .85,
              0,
              left + 2,
              top + 2,
              left + 143,
              top + 143,
              .5,
              1,
            ]);
          },
        );
        final preview = decodeUpright(jpeg!);
        expect(preview.width, 158);
        expect(preview.height, 158);
        expect(hasPackageDetail(preview), isTrue);
        final view = img.copyCrop(preview, x: 32, y: 32, width: 94, height: 94);
        expect(
          view.where((p) => p.r > 160 && p.g < 70).length,
          greaterThan(2200),
        );
        expect(view.where((p) => p.b > 210).length, greaterThan(100));
        expect(view.where((p) => p.g > 150 && p.b < 130), isEmpty);
      }
    },
  );

  test('bakes orientation, keeps print upright and bounds the crop', () async {
    final label = img.copyResize(packagePhoto(blue: true), width: 720);
    label.exif.imageIfd.orientation = 6;
    final crop = decodeUpright(
      (await registerPackagePhoto(
        img.encodeJpg(label),
        detect: (_) async => boxes([35, 35, 605, 605, .8, 0]),
      ))!,
    );
    expect((crop.width, crop.height), (384, 384));
    expect(crop.getPixel(10, 192).b, lessThan(70));
    expect(crop.getPixel(192, 10).b, greaterThan(180));
  });

  test(
    'no detection, weak, ambiguous, malformed and tiny boxes keep original',
    () async {
      final bytes = img.encodeJpg(framedPackage());
      for (final rows in <List<double>>[
        [],
        [160, 160, 480, 480, .12, 0],
        [40, 40, 270, 270, .8, 0, 320, 320, 590, 590, .7, 1],
        [double.nan, 10, 550, 550, .9, 0],
        [100, 100, 111, 111, .9, 0],
        [0, 0, 640, 640, .9, 0],
      ]) {
        expect(
          await registerPackagePhoto(bytes, detect: (_) async => boxes(rows)),
          isNull,
        );
      }
      expect(
        await registerPackagePhoto(
          bytes,
          detect: (_) async => throw Exception('unavailable'),
        ),
        isNull,
      );
    },
  );

  test(
    'a valid low-detail or tiny photo is kept, damaged files are errors',
    () async {
      for (final photo in [
        img.Image(width: 640, height: 640),
        img.copyResize(packagePhoto(), width: 48),
      ]) {
        expect(
          await registerPackagePhoto(
            img.encodeJpg(photo),
            detect: (_) async => boxes([100, 100, 540, 540, .95, 2]),
          ),
          isNull,
        );
      }
      await expectLater(
        registerPackagePhoto(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
    },
  );
}
