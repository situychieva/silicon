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

  test('rotation keeps the full upright frame', () {
    final image = img.Image(width: 220, height: 160);
    img.compositeImage(image, packagePhoto(), dstX: 40, dstY: 8);
    final shot = rotationFrame((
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
    final jpeg = img.decodeJpg(shot)!;
    expect((jpeg.width, jpeg.height), (160, 220));
    expect(shot, img.encodeJpg(img.copyRotate(image, angle: 90), quality: 92));
  });
}
