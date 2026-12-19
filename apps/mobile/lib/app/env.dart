import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which data layer the app talks to.
///
/// `fake` uses in-memory repositories so every screen can be demoed before the
/// live camera is available. Private v0 calls OpenAI directly in `live`.
enum ApiMode { fake, live }

/// Build-time configuration, passed with `--dart-define`:
///
/// ```sh
/// flutter run --dart-define=API_MODE=live --dart-define=API_BASE_URL=http://192.168.1.20:8000
/// ```
class Env {
  const Env({required this.apiMode, required this.apiBaseUrl});

  factory Env.fromDefines() => Env.parse(
    apiMode: const String.fromEnvironment('API_MODE', defaultValue: 'fake'),
    apiBaseUrl: const String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'http://localhost:8000',
    ),
  );

  /// Throws [FormatException] on bad input so a misconfigured build fails at
  /// launch instead of silently running against the wrong data source.
  factory Env.parse({required String apiMode, required String apiBaseUrl}) {
    final mode = ApiMode.values.where((m) => m.name == apiMode.trim());
    if (mode.isEmpty) {
      throw FormatException(
        'API_MODE must be one of ${ApiMode.values.map((m) => m.name).join('|')}',
        apiMode,
      );
    }
    final uri = Uri.tryParse(apiBaseUrl.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw FormatException(
        'API_BASE_URL must be an absolute http(s) URL',
        apiBaseUrl,
      );
    }
    return Env(apiMode: mode.single, apiBaseUrl: uri);
  }

  final ApiMode apiMode;
  final Uri apiBaseUrl;

  /// Base for the packing WebSocket (`ws://` or `wss://`).
  Uri get wsBaseUrl =>
      apiBaseUrl.replace(scheme: apiBaseUrl.scheme == 'https' ? 'wss' : 'ws');

  /// Resolves backend-relative paths such as `/media/products/7/thumb.jpg`.
  /// Absolute URLs are returned unchanged.
  Uri resolve(String path) => apiBaseUrl.resolve(path);
}

final envProvider = Provider<Env>((ref) => Env.fromDefines());
