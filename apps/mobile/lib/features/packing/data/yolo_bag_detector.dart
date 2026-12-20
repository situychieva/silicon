import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../domain/bag_frame.dart';
import 'bag_entry_detector.dart';
import 'bag_geometry.dart';
import 'frame_buffer.dart';

const _side = maskSide * 4;

/// Resize and rotate the whole field of view, padding the shorter dimension.
(Uint8List, Box) bagInput((FrameBuffer, int) input) {
  final (frame, rotation) = input;
  final sideways = rotation == 90 || rotation == 270;
  final width = sideways ? frame.height : frame.width;
  final height = sideways ? frame.width : frame.height;
  final scale = maskSide / max(width, height);
  final w = (width * scale).round(), h = (height * scale).round();
  final area = Box((maskSide - w) ~/ 2, (maskSide - h) ~/ 2, w, h);
  const plane = _side * _side;
  final bytes = Uint8List(3 * plane)..fillRange(0, 3 * plane, 114);
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  for (var y = 0; y < h * 4; y++) {
    final row = ((y + .5) * height / (h * 4)).floor();
    var i = (area.top * 4 + y) * _side + area.left * 4;
    for (var x = 0; x < w * 4; x++, i++) {
      final col = ((x + .5) * width / (w * 4)).floor();
      switch (rotation) {
        case 90:
          read(row, frame.height - 1 - col, rgb);
        case 180:
          read(frame.width - 1 - col, frame.height - 1 - row, rgb);
        case 270:
          read(frame.width - 1 - row, col, rgb);
        default:
          read(col, row, rgb);
      }
      bytes[i] = rgb[0];
      bytes[i + plane] = rgb[1];
      bytes[i + 2 * plane] = rgb[2];
    }
  }
  return (bytes, area);
}

class YoloBagDetector implements BagEntryDetector {
  OrtSession? _session;

  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) async {
    final session = _session ??= await OnnxRuntime().createSessionFromAsset(
      'assets/models/yoloe_26n_bag_v2.onnx',
      options: OrtSessionOptions(intraOpNumThreads: 2),
    );
    final (rgb, area) = await compute(bagInput, (frame, rotation));
    final input = await OrtValue.fromList(rgb, [1, 3, _side, _side]);
    Map<String, OrtValue>? result;
    try {
      result = await session.run({'rgb': input});
      final boxes = await result['boxes']!.asFlattenedList();
      final masks = await result['masks']!.asFlattenedList();
      return decodeBag(
        at,
        area,
        rgb,
        boxes.cast<double>(),
        masks is Uint8List ? masks : masks.cast<int>(),
      );
    } finally {
      await Future.wait([
        input.dispose(),
        for (final v in result?.values ?? const <OrtValue>[]) v.dispose(),
      ]);
    }
  }

  @override
  Future<void> close() async {
    await _session?.close();
    _session = null;
  }
}
