import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Feed the real scanner a preview and still on simulators without a camera.
/// Capture, native OCR, validation, persistence and the view change run normally.
class TestCamera extends CameraPlatform {
  TestCamera([this.photo]);
  final File? photo;
  final frames = StreamController<CameraImageData>.broadcast();
  int captures = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => [
    const CameraDescription(
      name: 'test',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 0,
    ),
  ];

  @override
  Future<int> createCameraWithSettings(
    CameraDescription camera,
    MediaSettings settings,
  ) async => 1;

  @override
  Future<void> initializeCamera(
    int id, {
    ImageFormatGroup? imageFormatGroup,
  }) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) => Stream.value(
    CameraInitializedEvent(
      id,
      1200,
      900,
      ExposureMode.auto,
      false,
      FocusMode.auto,
      false,
    ),
  );

  @override
  Stream<CameraErrorEvent> onCameraError(int id) =>
      StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Future<void> lockCaptureOrientation(
    int id,
    DeviceOrientation orientation,
  ) async {}

  @override
  Future<void> setFlashMode(int id, FlashMode mode) async {}

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int id, {
    CameraImageStreamOptions? options,
  }) => frames.stream;

  @override
  Widget buildPreview(int id) => const SizedBox.expand();

  @override
  Future<XFile> takePicture(int id) async {
    captures++;
    return XFile(photo!.path);
  }

  @override
  Future<void> dispose(int id) async {}
}
