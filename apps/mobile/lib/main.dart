import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'features/vision/application/vision_providers.dart';
import 'features/vision/data/api_key_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final savedKey = await loadSavedApiKey(const SecureApiKeyStore());
  runApp(
    ProviderScope(
      overrides: [savedApiKeyProvider.overrideWithValue(savedKey)],
      child: const PackCheckApp(),
    ),
  );
}
