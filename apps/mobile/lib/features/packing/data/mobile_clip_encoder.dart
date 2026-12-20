import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import '../../catalog/catalog.dart';
import 'frame_buffer.dart';

const clipSide = 256;
const clipDimensions = 512;
const clipZooms = [.60, .40, .50, .75, .90];
const clipRotations = [-30, -15, 15, 30];
final clipViewCount = clipZooms.length + clipRotations.length;
const clipModel = 'mobileclip_s0_17d3c037.onnx';

/// The ONNX export takes planar RGB in [0, 1], with no mean subtraction.
Float32List _tensor(img.Image square, {int rotation = 0}) {
  var image = img.copyResize(
    square,
    width: clipSide,
    height: clipSide,
    interpolation: square.width > clipSide
        ? img.Interpolation.average
        : img.Interpolation.linear,
  );
  if (rotation != 0) image = img.copyRotate(image, angle: rotation);
  const plane = clipSide * clipSide;
  final result = Float32List(3 * plane);
  var i = 0;
  for (final p in image) {
    result[i] = p.r / 255;
    result[plane + i] = p.g / 255;
    result[2 * plane + i] = p.b / 255;
    i++;
  }
  return result;
}

List<Float32List> clipPhotoInputs(Uint8List jpeg) {
  final image = decodeUpright(jpeg);
  final short = math.min(image.width, image.height);

  Float32List view(double zoom, {int angle = 0}) {
    // Keep the crop size relative to the original, before rotation expands
    // the canvas. This preserves the label scale and avoids padded corners.
    final size = math.max(1, (short * zoom).round());
    final source = angle == 0
        ? image
        : img.copyRotate(
            image,
            angle: angle,
            interpolation: img.Interpolation.linear,
          );
    // The camera and zooms truncate half pixels. The rotation trial rounded.
    int offset(int length) =>
        angle == 0 ? (length - size) ~/ 2 : ((length - size) / 2).round();
    return _tensor(
      img.copyCrop(
        source,
        x: offset(source.width),
        y: offset(source.height),
        width: size,
        height: size,
      ),
    );
  }

  return [
    for (final zoom in clipZooms) view(zoom),
    for (final angle in clipRotations) view(clipZooms.first, angle: angle),
  ];
}

/// Sample the same center square as the first reference view, without
/// waiting for the full-frame JPEG or the label reader.
Float32List clipCameraInput((FrameBuffer, int) input) {
  final (frame, rotation) = input;
  final side = math.max(
    1,
    (math.min(frame.width, frame.height) * clipZooms.first).round(),
  );
  final left = (frame.width - side) ~/ 2;
  final top = (frame.height - side) ~/ 2;
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  final square = img.Image(width: side, height: side);
  for (final p in square) {
    read(left + p.x, top + p.y, rgb);
    p.setRgb(rgb[0], rgb[1], rgb[2]);
  }
  return _tensor(square, rotation: rotation);
}

abstract interface class ClipEncoder {
  Future<Float32List> encode(Float32List pixels);
  Future<void> close();
}

class MobileClipEncoder implements ClipEncoder {
  MobileClipEncoder._(this._session);
  final OrtSession _session;

  static Future<MobileClipEncoder> open() async {
    final session = await OnnxRuntime().createSessionFromAsset(
      'assets/models/$clipModel',
      options: OrtSessionOptions(intraOpNumThreads: 2),
    );
    return MobileClipEncoder._(session);
  }

  @override
  Future<Float32List> encode(Float32List pixels) async {
    final input = await OrtValue.fromList(pixels, [1, 3, clipSide, clipSide]);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await _session.run({'pixel_values': input});
      final raw = await outputs['image_embeds']!.asFlattenedList();
      return Float32List.fromList(raw.cast<double>());
    } finally {
      await Future.wait([
        input.dispose(),
        for (final v in outputs?.values ?? const <OrtValue>[]) v.dispose(),
      ]);
    }
  }

  @override
  Future<void> close() => _session.close();
}
