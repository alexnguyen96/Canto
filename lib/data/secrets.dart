import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Sign-ins live in the system's key storage, never in the app's data files:
/// the Keychain on Apple devices, the Keystore on Android. Browsers have none,
/// so there they are only as safe as the browser profile.
abstract interface class SecretStore {
  Future<String?> read(String key);

  /// A null [value] deletes the secret.
  Future<void> write(String key, String? value);
}

class KeychainSecrets implements SecretStore {
  const KeychainSecrets();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    // The newer keychain only opens for apps signed with a paid account.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}

class MemorySecrets implements SecretStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async =>
      value == null ? values.remove(key) : values[key] = value;
}
