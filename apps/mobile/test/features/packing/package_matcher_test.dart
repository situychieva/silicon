import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/package_matcher.dart';
import 'package:packcheck/features/packing/domain/package_tracker.dart';

import '../../support/package_photo.dart';

void main() {
  test('finds a turned label off center in both a photo and a BGRA frame', () {
    final refs = {
      11: PackageImage.photo(packagePhoto(blue: true)).reference()!,
      8: PackageImage.photo(packagePhoto()).reference()!,
    };
    final frame = img.Image(width: 216, height: 384);
    img.fill(frame, color: img.ColorRgb8(235, 179, 100));
    img.compositeImage(
      frame,
      img.copyRotate(packagePhoto(), angle: 90),
      dstX: 8,
      dstY: 56,
    );
    expect(PackageImage.photo(frame).match(refs), 8);
    final buffer = FrameBuffer(
      width: frame.width,
      height: frame.height,
      format: FrameFormat.bgra8888,
      planes: [
        FramePlane(
          bytes: frame.getBytes(order: img.ChannelOrder.bgra),
          bytesPerRow: frame.width * 4,
        ),
      ],
    );
    expect(PackageImage.camera(buffer).match(refs), 8);
  });

  test('ranks the best angle per product before checking ambiguity', () {
    final front = PackageImage.photo(packagePhoto());
    final side = PackageImage.photo(packagePhoto(blue: true));
    final product = PackageSignature.combine([
      front.reference()!,
      front.reference()!,
      side.reference()!,
    ])!;
    expect(front.match({1: product}), 1);
    expect(side.match({1: product}), 1);
    expect(side.match({1: product, 2: side.reference()!}), isNull);
    expect(PackageSignature.combine([]), isNull);
  });

  test('ignores flat references, absent products and lookalike variants', () {
    final plain = PackageImage.photo(img.Image(width: 120, height: 200));
    final red = PackageImage.photo(packagePhoto());
    final blue = PackageImage.photo(packagePhoto(blue: true));
    expect(plain.reference(), isNull);
    expect(plain.match({1: red.reference()!}), isNull);
    expect(blue.match({1: red.reference()!}), isNull);
    expect(red.match({1: red.reference()!, 2: red.reference()!}), isNull);
    expect(red.match({}), isNull);
  });

  test(
    'a counted line needs evidence of absence before it can count again',
    () {
      final units = CountedUnits();
      DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
      units.lock(1, at(0));
      expect(units.observe(1, at(3000)), isTrue, reason: 'camera stall');
      expect(units.observe(2, at(3100)), isFalse);
      units.lock(2, at(3100));
      units.observe(null, at(5300));
      expect(units.observe(1, at(5400)), isTrue, reason: 'brief blur');
      units.observe(null, at(5600));
      expect(units.observe(2, at(5800)), isFalse);
      expect(units.observe(1, at(5900)), isTrue);
    },
  );

  test(
    'requires two recent hits and bridges blur without repeating a match',
    () {
      final tracker = PackageTracker();
      DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
      tracker.observe(1, at(0));
      tracker.observe(1, at(0));
      tracker.observe(1, at(800));
      tracker.observe(2, at(900));
      tracker.observe(null, at(1000));
      expect(tracker.visible, isNull);
      tracker.observe(2, at(1100));
      expect(tracker.visible, 2);
      tracker.observe(null, at(1400));
      expect(tracker.visible, 2);
      tracker.observe(1, at(1500));
      tracker.observe(1, at(1600));
      expect(tracker.visible, 1);
      tracker.expire(at(4200));
      expect(tracker.visible, isNull);
    },
  );
}
