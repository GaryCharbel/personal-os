import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the Anthropic API key lives: the operating system's credential
/// store, and nowhere else (never the settings row, the database, a
/// backup or the log). Tests use an in-memory fake.
abstract class SecretStore {
  /// The saved key, or null when none is saved.
  Future<String?> read();

  /// Saves [key], replacing any saved before.
  Future<void> write(String key);

  /// Forgets the saved key. Nothing saved is not an error.
  Future<void> delete();
}

/// [SecretStore] on flutter_secure_storage: Windows Credential Manager
/// (the value is encrypted into a file in the app's support folder with a
/// key held in Credential Manager), the macOS Keychain, and the Secret
/// Service (libsecret: GNOME Keyring, KWallet) on Linux.
class SecureStorageSecretStore implements SecretStore {
  SecureStorageSecretStore({FlutterSecureStorage? storage})
    : _storage = storage ?? _platformStorage();

  final FlutterSecureStorage _storage;

  /// The entry's name in the credential store.
  static const entry = 'anthropic_api_key';

  /// On macOS, the legacy keychain: the data-protection keychain needs the
  /// keychain-access-groups entitlement, and with it a provisioning
  /// profile, which an app built without an Apple developer account can't
  /// have.
  static FlutterSecureStorage _platformStorage() => Platform.isMacOS
      ? const FlutterSecureStorage(
          mOptions: MacOsOptions(usesDataProtectionKeychain: false),
        )
      : const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: entry);

  @override
  Future<void> write(String key) => _storage.write(key: entry, value: key);

  @override
  Future<void> delete() => _storage.delete(key: entry);
}
