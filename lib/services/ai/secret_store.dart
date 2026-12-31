import 'dart:io';

import 'package:flutter/foundation.dart' show protected;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/services/key_store_errors.dart';

/// Where the Anthropic API key lives: the operating system's key store,
/// and nowhere else (never the settings row, the database, a backup or the
/// log). Tests use an in-memory fake.
///
/// A saved key is locked until it's deleted: the only way in is
/// [saveIfAbsent], which never writes over a saved key. Implementations
/// extend this class (so they share that check) and supply [writeEntry].
abstract class SecretStore {
  /// The saved key, or null when none is saved.
  Future<String?> read();

  /// Saves [key] unless a key is already saved. Returns null when [key]
  /// was saved, or the key already saved (and nothing was written). A
  /// saved key the store had to clear because it couldn't be read (Windows
  /// deletes a file it can't decrypt) counts as none; any other failure to
  /// check is thrown, with nothing written, as a [SecretStoreException]
  /// whose action is [KeyStoreAction.checkBeforeSave].
  Future<String?> saveIfAbsent(String key) async {
    String? existing;
    try {
      existing = await read();
    } on SecretStoreException catch (e) {
      if (!e.failure.clearsEntry) {
        throw SecretStoreException(
          e.failure,
          action: KeyStoreAction.checkBeforeSave,
        );
      }
      existing = null;
    }
    if (existing != null && existing.isNotEmpty) return existing;
    await writeEntry(key);
    return null;
  }

  /// Writes [key] over whatever is saved. Only [saveIfAbsent] calls it.
  @protected
  Future<void> writeEntry(String key);

  /// Forgets the saved key. Nothing saved is not an error.
  Future<void> delete();
}

/// A key-store failure, reduced to its kind before anything else sees it:
/// it carries no plugin text and no key material, so it's safe to log.
class SecretStoreException implements Exception {
  const SecretStoreException(this.failure, {this.action});

  final KeyStoreFailure failure;

  /// The step that failed, when it isn't the one the caller asked for (a
  /// save that failed while checking for a saved key), so the message
  /// gives that step's advice.
  final KeyStoreAction? action;

  @override
  String toString() => action == null
      ? 'SecretStoreException(${failure.name})'
      : 'SecretStoreException(${failure.name}, ${action!.name})';
}

/// The platform this app runs on, as the key-store wording sees it.
KeyStorePlatform currentKeyStorePlatform() => Platform.isWindows
    ? KeyStorePlatform.windows
    : Platform.isMacOS
    ? KeyStorePlatform.macos
    : Platform.isLinux
    ? KeyStorePlatform.linux
    : KeyStorePlatform.other;

/// macOS security result codes that mean the keychain is locked or the
/// person refused (errSecInteractionNotAllowed, errSecAuthFailed,
/// errSecUserCanceled).
const _keychainLockedStatuses = {-25308, -25293, -128};

/// What [error], thrown by flutter_secure_storage on [platform], means.
///
/// - Linux reports a plugin code: "KeyringLocked", "SecretNotFound",
///   "Libsecret error" or "StorageError" (the service isn't there).
/// - macOS reports "Unexpected security result code" with the status.
/// - Windows encrypts with data protection (CryptProtectData) into a file
///   in the app's support folder; when it can't decrypt or parse that
///   file, it deletes it and rethrows the WindowsException or the
///   FormatException. (package:win32's type isn't a dependency of the app,
///   so it's known by its wording, which names CryptUnprotectData.)
KeyStoreFailure secretStoreFailureOf(
  Object error, {
  required KeyStorePlatform platform,
}) {
  if (error is SecretStoreException) return error.failure;
  if (error is PlatformException) {
    return switch (error.code) {
      'KeyringLocked' => KeyStoreFailure.locked,
      'SecretNotFound' => KeyStoreFailure.notFound,
      'Libsecret error' || 'StorageError' => KeyStoreFailure.notRunning,
      'Unexpected security result code'
          when _keychainLockedStatuses.contains(error.details) =>
        KeyStoreFailure.locked,
      _ => KeyStoreFailure.unknown,
    };
  }
  if (platform == KeyStorePlatform.windows &&
      (error is FormatException ||
          error.toString().contains('CryptUnprotectData'))) {
    return KeyStoreFailure.undecryptable;
  }
  return KeyStoreFailure.unknown;
}

/// [SecretStore] on flutter_secure_storage: on Windows, encrypted with
/// Windows data protection for the signed-in account into a file in the
/// app's support folder; on macOS, the Keychain; on Linux, the system
/// keyring (Secret Service: GNOME Keyring, KWallet). Every failure comes
/// out as a [SecretStoreException].
class SecureStorageSecretStore extends SecretStore {
  SecureStorageSecretStore({
    FlutterSecureStorage? storage,
    KeyStorePlatform? platform,
  }) : _platform = platform ?? currentKeyStorePlatform(),
       _storage = storage ?? _platformStorage();

  final FlutterSecureStorage _storage;
  final KeyStorePlatform _platform;

  /// The entry's name in the key store.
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

  KeyStoreFailure _failureOf(Object e) =>
      secretStoreFailureOf(e, platform: _platform);

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: entry);
    } on Object catch (e) {
      final failure = _failureOf(e);
      if (failure == KeyStoreFailure.notFound) return null;
      throw SecretStoreException(failure);
    }
  }

  @override
  @protected
  Future<void> writeEntry(String key) async {
    try {
      await _storage.write(key: entry, value: key);
    } on Object catch (e) {
      throw SecretStoreException(_failureOf(e));
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: entry);
    } on Object catch (e) {
      final failure = _failureOf(e);
      // Gone either way: nothing was saved, or the store removed what it
      // couldn't decrypt.
      if (failure == KeyStoreFailure.notFound || failure.clearsEntry) return;
      throw SecretStoreException(failure);
    }
  }
}
