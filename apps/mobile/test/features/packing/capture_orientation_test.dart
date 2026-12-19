import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/data/capture.dart';

void main() {
  test('screen and camera name the same side, landscape mirrored', () {
    expect(
      cameraOrientationForInterface('landscapeRight'),
      DeviceOrientation.landscapeLeft,
    );
    expect(
      cameraOrientationForInterface('landscapeLeft'),
      DeviceOrientation.landscapeRight,
    );
    expect(
      cameraOrientationForInterface('portrait'),
      DeviceOrientation.portraitUp,
    );
    expect(
      cameraOrientationForInterface('portraitUpsideDown'),
      DeviceOrientation.portraitDown,
    );
    expect(cameraOrientationForInterface(null), isNull);
  });

  test('portrait capture shows the preview the other way round', () {
    final value =
        const CameraValue.uninitialized(
          CameraDescription(
            name: 'back',
            lensDirection: CameraLensDirection.back,
            sensorOrientation: 90,
          ),
        ).copyWith(
          previewSize: const Size(1920, 1080),
          deviceOrientation: DeviceOrientation.landscapeLeft,
        );
    expect(shownAspect(value), closeTo(16 / 9, 1e-9));
    expect(
      shownAspect(
        value.copyWith(
          lockedCaptureOrientation: const Optional.of(
            DeviceOrientation.portraitUp,
          ),
        ),
      ),
      closeTo(9 / 16, 1e-9),
    );
  });
}
