import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/data/bag_geometry.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/yolo_bag_detector.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';

import '../../support/bag_scene.dart';
import 'engine/script.dart';

void main() {
  test('letterbox preserves full frame and rotates RGB channels together', () {
    const plane = 640 * 640;
    final image = FrameBuffer(
      width: 2,
      height: 1,
      format: FrameFormat.bgra8888,
      planes: [
        FramePlane(
          bytes: Uint8List.fromList([1, 2, 3, 255, 4, 5, 6, 255]),
          bytesPerRow: 8,
        ),
      ],
    );
    for (final rotation in [0, 90, 180, 270]) {
      final (rgb, area) = bagInput((image, rotation));
      final sideways = rotation % 180 != 0;
      expect(
        area,
        sideways ? const Box(40, 0, 80, 160) : const Box(0, 40, 160, 80),
      );
      final offset = 4 * (640 * area.top + area.left);
      expect(rgb[0], 114);
      expect([
        rgb[offset],
        rgb[offset + plane],
        rgb[offset + 2 * plane],
      ], rotation < 180 ? [3, 2, 1] : [6, 5, 4]);
      expect(rgb[plane - 1 - offset], rotation < 180 ? 6 : 3);
    }
  });

  test('both a confident wide bag and a measured fold are required', () {
    expect(capture(t0, lip: false).visible, isFalse);
    expect(capture(t0, bagScore: .25).visible, isFalse);
    expect(capture(t0).visible, isTrue);
    final boxes = Float32List(16 * 6)..setAll(0, [120, 120, 200, 580, .9, 0]);
    final narrow = decodeBag(
      t0,
      viewport,
      Uint8List(3 * 640 * 640),
      boxes,
      Uint8List(16 * maskPixels),
    );
    expect(narrow.bagConfidence, 0);
    expect(
      () => decodeBag(t0, viewport, Uint8List(0), [], []),
      throwsFormatException,
    );
  });

  test('overlapping duplicate hand predictions count once', () {
    expect(capture(t0, otherHands: [grip]).hands, hasLength(1));
    expect(
      capture(t0, otherHands: [const Box(103, 45, 20, 30)]).hands,
      hasLength(2),
    );
  });

  test('ten translated rehearsals from pixels and hand masks', () {
    for (var trial = 0; trial < 10; trial++) {
      final run = Run(order1042());
      for (final id in [pie, cheeseburger, cola, nuggets, fries]) {
        for (final pose in [Pose.held, ...entry]) {
          run.now = run.now.add(const Duration(milliseconds: 100));
          final frame = scene(
            run.now,
            pose,
            dx: trial - 4,
            dy: -(run.seq++ % 4),
          );
          run.effects.addAll(
            run.engine.observe(
              frame,
              match: pose == Pose.held
                  ? (
                      at: run.now,
                      region: packageRegion,
                      item: (
                        productId: id,
                        lineId: run.engine.lineForProduct(id)!.lineId,
                        label: demoCatalog[id]!.label,
                      ),
                    )
                  : null,
            ),
          );
          if (pose != Pose.settled) expect(run.of<OrderVerified>(), isEmpty);
        }
      }
      expect(run.of<ItemAdded>(), hasLength(5));
      expect(run.of<OrderVerified>(), hasLength(1));
      expect(run.open(), isEmpty);
    }
  });
}
