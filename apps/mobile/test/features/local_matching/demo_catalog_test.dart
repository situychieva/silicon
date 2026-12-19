import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/application/demo_catalog.dart';
import 'package:packcheck/features/local_matching/data/model_store.dart';
import 'package:packcheck/features/local_matching/data/preprocessing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled demo catalog has 12 decodable products', () async {
    final products = await loadDemoCatalog(rootBundle);
    expect(products, hasLength(12));
    expect(
      products.map((p) => '${p.name} ${p.variant}').toSet(),
      hasLength(12),
    );
    for (final p in products) {
      final image = decodeUpright(p.photo);
      expect(image.width, greaterThan(100), reason: p.name);
    }
  });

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
