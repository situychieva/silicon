import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../local_matching/data/preprocessing.dart';

FrameBuffer cameraBuffer(CameraImage image) => FrameBuffer(
  width: image.width,
  height: image.height,
  format: image.format.group == ImageFormatGroup.bgra8888
      ? FrameFormat.bgra8888
      : FrameFormat.yuv420,
  planes: [
    for (final p in image.planes)
      FramePlane(
        bytes: p.bytes,
        bytesPerRow: p.bytesPerRow,
        bytesPerPixel: p.bytesPerPixel,
      ),
  ],
);

int rotationFor(CameraController camera) {
  // AVFoundation already applies device orientation to the video output.
  if (Platform.isIOS) return 0;
  final device = switch (camera.value.deviceOrientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
  return (camera.description.sensorOrientation - device + 360) % 360;
}

Uint8List encodeFrame((FrameBuffer, int) input) {
  final (frame, rotation) = input;
  final scale = math.min(1.0, 960 / math.max(frame.width, frame.height));
  final width = (frame.width * scale).round(),
      height = (frame.height * scale).round();
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  final image = img.Image(width: width, height: height);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      read((x / scale).floor(), (y / scale).floor(), rgb);
      image.setPixelRgb(x, y, rgb[0], rgb[1], rgb[2]);
    }
  }
  return img.encodeJpg(
    rotation == 0 ? image : img.copyRotate(image, angle: rotation),
    quality: 80,
  );
}

enum PaperState { moving, absent, steady }

/// Cheap local trigger. The guide covers the middle 32% by 80% of the
/// preview. Require light paper with several rows of dark print, then
/// compare successive luminance grids. Receipt validity is checked separately.
class ReceiptGate {
  Uint8List? _last;
  int _stable = 0, _empty = 0;
  PaperState sample(FrameBuffer frame) {
    const w = 64, h = 96;
    final values = Uint8List(w * h);
    final p = frame.planes.first;
    final bgra = frame.format == FrameFormat.bgra8888;
    var bright = 0, printed = 0, difference = 0;
    for (int y = 0; y < h; y++) {
      final row = ((.1 + .8 * y / h) * frame.height).floor() * p.bytesPerRow;
      var changes = 0;
      for (int x = 0; x < w; x++) {
        final col = ((.34 + .32 * x / w) * frame.width).floor();
        final v = p.bytes[row + (bgra ? 4 * col + 1 : col)];
        final i = y * w + x;
        values[i] = v;
        if (v > 160) bright++;
        if (x > 0 && (values[i - 1] - v).abs() > 52) changes++;
        if (_last != null) difference += (v - _last![i]).abs();
      }
      if (changes >= 4) printed++;
    }
    final paper = bright > w * h * .35 && printed >= 5;
    _stable = paper && _last != null && difference < w * h * 12
        ? _stable + 1
        : 0;
    _empty = paper ? 0 : _empty + 1;
    _last = values;
    if (_empty >= 3) return PaperState.absent;
    if (_stable >= 3) {
      _stable = 0;
      return PaperState.steady;
    }
    return PaperState.moving;
  }
}

class PhoneCamera {
  final camera = ValueNotifier<CameraController?>(null);
  int _version = 0;
  Future<void> _queue = Future.value();
  bool _closed = false;
  Future<void> setMode({
    required bool? packing,
    required void Function(CameraImage, CameraController) onImage,
    required VoidCallback onError,
  }) {
    final version = ++_version;
    final old = camera.value;
    camera.value = null;
    _queue = _queue
        .then((_) async {
          await old?.dispose();
          if (version != _version || packing == null) return;
          final back = (await availableCameras()).firstWhere(
            (c) => c.lensDirection == CameraLensDirection.back,
          );
          if (version != _version) return;
          final c = CameraController(
            back,
            packing ? ResolutionPreset.high : ResolutionPreset.max,
            enableAudio: false,
            imageFormatGroup: Platform.isIOS
                ? ImageFormatGroup.bgra8888
                : ImageFormatGroup.yuv420,
          );
          try {
            await c.initialize();
            await c.setFlashMode(FlashMode.off);
            if (version == _version) {
              await c.startImageStream((image) {
                if (version == _version) onImage(image, c);
              });
            }
            if (version != _version) {
              await c.dispose();
              return;
            }
            camera.value = c;
            c.addListener(() {
              if (version == _version && c.value.hasError) onError();
            });
          } catch (_) {
            await c.dispose();
            rethrow;
          }
        })
        .catchError((Object _) {
          if (version == _version && !_closed) onError();
        });
    return _queue;
  }

  Future<Uint8List> still() async {
    final c = camera.value!;
    final file = await c.takePicture();
    try {
      return await file.readAsBytes();
    } finally {
      try {
        await File(file.path).delete();
      } on FileSystemException {
        /* Camera cache may have been cleared. */
      }
    }
  }

  void dispose() {
    _closed = true;
    _version++;
    final old = camera.value;
    camera.dispose();
    _queue.then((_) => old?.dispose());
  }
}
