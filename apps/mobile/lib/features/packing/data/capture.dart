import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../catalog/catalog.dart';
import 'frame_buffer.dart';

/// Keep small print legible while limiting memory used by native OCR.
const kReceiptLongestSide = 3072;

/// Keep small print at camera resolution by cropping the landscape still
/// before resizing. Leave half a guide width around it for positioning error.
Uint8List encodeReceipt((Uint8List, Rect) input) {
  final (bytes, guide) = input;
  final photo = decodeUpright(bytes);
  if (photo.width <= photo.height) {
    return encodeResizedJpeg(photo, kReceiptLongestSide);
  }
  final area = guide
      .inflate(guide.width / 2)
      .intersect(const Rect.fromLTWH(0, 0, 1, 1));
  final paper = img.copyCrop(
    photo,
    x: (area.left * photo.width).round(),
    y: (area.top * photo.height).round(),
    width: (area.width * photo.width).round(),
    height: (area.height * photo.height).round(),
  );
  return encodeResizedJpeg(paper, kReceiptLongestSide);
}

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

/// Cheap local trigger. Samples the part of the frame inside the on-screen
/// guide. Require light paper with several rows of dark print, then
/// compare successive luminance grids. Receipt validity is checked separately.
class ReceiptGate {
  /// The guide as fractions of the camera frame. The default is the middle
  /// 32% by 80%; the scan screen sets it to match what it draws.
  Rect region = const Rect.fromLTRB(.34, .1, .66, .9);

  Uint8List? _last;
  int _stable = 0, _empty = 0;
  PaperState sample(FrameBuffer frame) {
    const w = 64, h = 96;
    final values = Uint8List(w * h);
    final blockChanges = Int32List(w * h ~/ 16);
    final p = frame.planes.first;
    final bgra = frame.format == FrameFormat.bgra8888;
    final r = region;
    var bright = 0, printed = 0, difference = 0;
    for (int y = 0; y < h; y++) {
      final row =
          ((r.top + r.height * y / h) * frame.height).floor() * p.bytesPerRow;
      var changes = 0;
      for (int x = 0; x < w; x++) {
        final col = ((r.left + r.width * x / w) * frame.width).floor();
        final v = p.bytes[row + (bgra ? 4 * col + 1 : col)];
        final i = y * w + x;
        values[i] = v;
        if (v > 160) bright++;
        if (x > 0 && (values[i - 1] - v).abs() > 52) changes++;
        if (_last != null) {
          final delta = v - _last![i];
          difference += delta.abs();
          blockChanges[(y ~/ 4) * (w ~/ 4) + x ~/ 4] += delta;
        }
      }
      if (changes >= 4) printed++;
    }
    final paper = bright > w * h * .35 && printed >= 5;
    // On a dense ticket even a slight tremor swaps ink and paper at
    // many samples. Compare 4x4 block sums in that case, keeping the
    // stricter pixel check for sparsely printed or darker scenes.
    if (bright > w * h * .65 && printed >= h ~/ 4) {
      difference = blockChanges.fold<int>(0, (sum, delta) => sum + delta.abs());
    }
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

const _screenOrientation = MethodChannel('packcheck/screen_orientation');

/// Turns UIKit's interface orientation into the camera plugin's device
/// orientation for the same screen side. Portrait names match; landscape is
/// mirrored: with the screen in interface `landscapeRight` the top of the
/// phone points left, which the plugin calls `landscapeLeft` (the sensor's
/// native, unrotated side).
DeviceOrientation? cameraOrientationForInterface(String? interface) =>
    switch (interface) {
      'portrait' => DeviceOrientation.portraitUp,
      'portraitUpsideDown' => DeviceOrientation.portraitDown,
      'landscapeRight' => DeviceOrientation.landscapeLeft,
      'landscapeLeft' => DeviceOrientation.landscapeRight,
      _ => null,
    };

/// Width / height of the camera image as it is shown. The plugin reports the
/// preview size for the sensor's landscape side; frames captured in portrait
/// are the other way round. Matches the plugin's own `CameraPreview`.
double shownAspect(CameraValue value) =>
    switch (value.lockedCaptureOrientation ?? value.deviceOrientation) {
      DeviceOrientation.portraitUp ||
      DeviceOrientation.portraitDown => 1 / value.aspectRatio,
      _ => value.aspectRatio,
    };

class PhoneCamera {
  final camera = ValueNotifier<CameraController?>(null);

  DeviceOrientation _side = DeviceOrientation.portraitUp;
  DeviceOrientation? _seen;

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
            await _lockToScreen(c);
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
              if (version != _version) return;
              if (c.value.hasError) onError();
              if (c.value.deviceOrientation != _seen) {
                unawaited(_lockToScreen(c).catchError((Object _) {}));
              }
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

  /// Call when the screen may have rotated. The phone's orientation sensor
  /// fires before the interface turns, so the side read then can be stale.
  Future<void> syncOrientation() async {
    final c = camera.value;
    if (c == null) return;
    try {
      await _lockToScreen(c);
    } on CameraException {
      // Disposed while rotating; the next controller locks itself.
    }
  }

  /// iOS turns camera frames and photos to the phone's physical
  /// orientation, and treats a phone lying flat as whatever it was last:
  /// with the screen locked, or with the phone flat, the preview and the
  /// frames sent for recognition come out sideways. Lock capture to the side
  /// the screen is shown in, so frames are always upright on screen. If the
  /// screen can't be read, use the side the phone is turned to when the
  /// screen can follow it.
  Future<void> _lockToScreen(CameraController c) async {
    if (!Platform.isIOS) return;
    final physical = _seen = c.value.deviceOrientation;
    DeviceOrientation? screen;
    try {
      screen = cameraOrientationForInterface(
        await _screenOrientation.invokeMethod<String>('get'),
      );
    } on PlatformException {
      // Fall back below.
    }
    // The screen never shows upside-down portrait.
    _side =
        screen ??
        (physical == DeviceOrientation.portraitDown ? _side : physical);
    if (c.value.lockedCaptureOrientation != _side) {
      await c.lockCaptureOrientation(_side);
    }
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
