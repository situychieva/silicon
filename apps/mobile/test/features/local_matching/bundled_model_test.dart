import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/application/bundled_model.dart';
import 'package:packcheck/features/local_matching/data/model_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a build without the model file reports none', () async {
    final missing = ModelSpec(
      encoderId: 'x',
      fileName: 'not-bundled.onnx',
      url: Uri.parse('https://example.invalid/x.onnx'),
      sha256: '',
      bytes: 0,
    );
    expect(await loadBundledModel(rootBundle, missing), isNull);
  });
}
