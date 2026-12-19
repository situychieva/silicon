import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/model_store.dart';

/// Packaged products from the Grocery Store Dataset (MIT, see
/// `assets/demo_catalog/LICENSE.md`), including look-alike pairs such as two
/// Arla milks and two Yoggi flavors.
const kDemoCatalogDir = 'assets/demo_catalog';

/// Where `tool/fetch_model.sh` puts the model for bundling.
const kBundledModelDir = 'assets/models';

class DemoProduct {
  const DemoProduct({required this.name, this.variant, required this.photo});

  final String name;
  final String? variant;
  final Uint8List photo;
}

Future<List<DemoProduct>> loadDemoCatalog(AssetBundle bundle) async {
  final manifest = jsonDecode(
    await bundle.loadString('$kDemoCatalogDir/manifest.json'),
  ) as List;
  return [
    for (final item in manifest.cast<Map<String, dynamic>>())
      DemoProduct(
        name: item['name'] as String,
        variant: item['variant'] as String?,
        photo: (await bundle.load('$kDemoCatalogDir/${item['file']}')).buffer
            .asUint8List(),
      ),
  ];
}

/// Returns the bundled model, or null when the build did not include it.
Future<Uint8List?> loadBundledModel(AssetBundle bundle, ModelSpec spec) async {
  try {
    final data = await bundle.load('$kBundledModelDir/${spec.fileName}');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } on FlutterError {
    return null;
  }
}
