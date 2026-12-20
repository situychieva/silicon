import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/rotation.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';

import '../../support/package_photo.dart';

void main() {
  test('samples ten intervals over five seconds without repeating a frame', () {
    final sampler = RotationSampler();
    expect(
      [
        for (int ms = 0; ms < 6000; ms += 50)
          if (sampler.accept(Duration(milliseconds: ms))) ms,
      ],
      [for (int i = 0; i < 10; i++) i * 500],
    );
    final slow = RotationSampler();
    expect(slow.accept(Duration.zero), isTrue);
    expect(slow.accept(const Duration(milliseconds: 1850)), isTrue);
    expect(slow.accept(const Duration(milliseconds: 1860)), isFalse);
    expect(slow.accept(const Duration(seconds: 5)), isFalse);
  });

  test('selects three distinct angles, starting with the clearest', () {
    RotationFrame photo(int color, double detail) => (
      jpeg: Uint8List(0),
      colors: Uint8List.fromList([color]),
      detail: detail,
    );
    final frames = [
      photo(20, 95),
      photo(21, 100),
      photo(20, 90),
      photo(110, 90),
      photo(220, 5),
      photo(220, 85),
      photo(220, 75),
      photo(110, 60),
      photo(109, 65),
      photo(22, 90),
    ];
    final picks = suggestAngles(frames);
    expect(picks.first, 1);
    expect(picks, unorderedEquals([1, 3, 5]));
    expect(suggestAngles(frames.take(2).toList()), [1, 0]);
    expect(suggestAngles(List.filled(10, frames.first)), [0, 9, 4]);
    expect(suggestAngles([]), isEmpty);
  });

  test('rotation keeps the full upright frame and measures printed detail', () {
    RotationFrame encode(img.Image image) => rotationFrame((
      FrameBuffer(
        width: image.width,
        height: image.height,
        format: FrameFormat.bgra8888,
        planes: [
          FramePlane(
            bytes: image.getBytes(order: img.ChannelOrder.bgra),
            bytesPerRow: 4 * image.width,
          ),
        ],
      ),
      90,
    ));
    final raw = img.Image(width: 220, height: 160);
    final flat = encode(raw);
    img.compositeImage(raw, packagePhoto(), dstX: 40, dstY: 8);
    final shot = encode(raw);
    final jpeg = img.decodeJpg(shot.jpeg)!;
    expect((jpeg.width, jpeg.height), (160, 220));
    expect(shot.detail, greaterThan(flat.detail));
    expect(shot.colors, hasLength(12 * 12 * 3));
  });
}
