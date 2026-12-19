import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the OpenAI key is kept between launches on the demo phone.
abstract interface class ApiKeyStore {
  Future<String?> read();
  Future<void> write(String key);
  Future<void> delete();
}

/// iOS Keychain (Android: Keystore-wrapped storage). The item is readable
/// only while the phone is unlocked, never syncs to iCloud and is not
/// restored onto another device. It is never written to SQLite, preferences,
/// logs or crash reports.
///
/// Keychain items survive deleting the app on iOS. Use **Clear key** before
/// handing the phone on.
class SecureApiKeyStore implements ApiKeyStore {
  const SecureApiKeyStore();

  static const _name = 'openai_api_key';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );

  @override
  Future<String?> read() => _storage.read(key: _name);

  @override
  Future<void> write(String key) => _storage.write(key: _name, value: key);

  @override
  Future<void> delete() => _storage.delete(key: _name);
}

/// Keeps nothing between launches. Used by tests.
class MemoryApiKeyStore implements ApiKeyStore {
  MemoryApiKeyStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  @override
  Future<void> delete() async => value = null;
}
