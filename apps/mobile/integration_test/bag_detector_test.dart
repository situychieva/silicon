import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/yolo_bag_detector.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('bundled YOLOE runs offline on both camera formats', (
    tester,
  ) async {
    final detector = YoloBagDetector();
    addTearDown(detector.close);
    for (final format in FrameFormat.values) {
      final bgra = format == FrameFormat.bgra8888;
      final image = FrameBuffer(
        width: 640,
        height: 360,
        format: format,
        planes: [
          FramePlane(
            bytes: Uint8List(640 * 360 * (bgra ? 4 : 1)),
            bytesPerRow: bgra ? 2560 : 640,
          ),
          if (!bgra)
            FramePlane(
              bytes: Uint8List(640 * 180)..fillRange(0, 640 * 180, 128),
              bytesPerRow: 640,
            ),
        ],
      );
      final at = DateTime.now();
      final result = await detector.detect(image, bgra ? 0 : 90, at);
      expect(result.at, at);
      expect(
        result.viewport,
        bgra ? const Box(0, 35, 160, 90) : const Box(35, 0, 90, 160),
      );
      expect(result.visible, isFalse);
      expect(result.hands, isEmpty);
    }
  });
}
