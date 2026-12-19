import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/model_store.dart';

/// Where `tool/fetch_model.sh` puts the model for bundling.
const kBundledModelDir = 'assets/models';

/// Returns the bundled model, or null when the build did not include it.
Future<Uint8List?> loadBundledModel(AssetBundle bundle, ModelSpec spec) async {
  try {
    final data = await bundle.load('$kBundledModelDir/${spec.fileName}');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } on FlutterError {
    return null;
  }
}
