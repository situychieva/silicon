import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/data/capture.dart';

void main() {
  test('screen and camera name the same landscape side mirrored', () {
    expect(
      cameraSideForInterface('landscapeRight'),
      DeviceOrientation.landscapeLeft,
    );
    expect(
      cameraSideForInterface('landscapeLeft'),
      DeviceOrientation.landscapeRight,
    );
    expect(cameraSideForInterface('portrait'), isNull);
    expect(cameraSideForInterface(null), isNull);
  });
}
