import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';
import 'package:personal_os/services/ai/secret_store.dart';
import 'package:personal_os/services/log_redaction.dart';

/// Stands in for package:win32's WindowsException (not a direct dependency
/// of the app), printing the way it does.
class _SampleWindowsException implements Exception {
  @override
  String toString() =>
      'WindowsException HRESULT(0x8009000B): Failure on CryptUnprotectData()';
}

/// flutter_secure_storage held in memory: [readError] makes reads throw
/// (and, with [clearOnFailedRead], forget the entry first, as Windows
/// does with a file it can't decrypt).
class _MemoryStorage extends Fake implements FlutterSecureStorage {
  final data = <String, String>{};
  Object? readError;
  bool clearOnFailedRead = false;
  int writes = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (readError case final error?) {
      if (clearOnFailedRead) data.remove(key);
      throw error;
    }
    return data[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writes++;
    data[key] = value!;
  }
}

void main() {
  group('saveIfAbsent', () {
    const entry = SecureStorageSecretStore.entry;
    const saved = 'sample-key-not-real-0001';
    const typed = 'sample-key-not-real-0002';

    test('a key already saved is kept: nothing is written over it', () async {
      final storage = _MemoryStorage()..data[entry] = saved;
      final store = SecureStorageSecretStore(
        storage: storage,
        platform: KeyStorePlatform.linux,
      );
      expect(await store.saveIfAbsent(typed), saved);
      expect(storage.writes, 0);
      expect(storage.data[entry], saved);
    });

    test('with no key saved, the key is written', () async {
      final storage = _MemoryStorage();
      final store = SecureStorageSecretStore(
        storage: storage,
        platform: KeyStorePlatform.linux,
      );
      expect(await store.saveIfAbsent(typed), isNull);
      expect(storage.writes, 1);
      expect(storage.data[entry], typed);
    });

    test('a locked keyring while checking: refused, nothing written', () async {
      final storage = _MemoryStorage()
        ..data[entry] = saved
        ..readError = PlatformException(code: 'KeyringLocked');
      final store = SecureStorageSecretStore(
        storage: storage,
        platform: KeyStorePlatform.linux,
      );
      await expectLater(
        store.saveIfAbsent(typed),
        throwsA(
          isA<SecretStoreException>()
              .having((e) => e.failure, 'failure', KeyStoreFailure.locked)
              .having(
                (e) => e.action,
                'action',
                KeyStoreAction.checkBeforeSave,
              ),
        ),
      );
      expect(storage.writes, 0);
      expect(storage.data[entry], saved);
    });

    test(
      'Windows cleared a key it could not decrypt: the key is written',
      () async {
        final storage = _MemoryStorage()
          ..data[entry] = saved
          ..readError = const FormatException('bad json')
          ..clearOnFailedRead = true;
        final store = SecureStorageSecretStore(
          storage: storage,
          platform: KeyStorePlatform.windows,
        );
        expect(await store.saveIfAbsent(typed), isNull);
        expect(storage.writes, 1);
        expect(storage.data[entry], typed);
      },
    );
  });

  group('secretStoreFailureOf', () {
    KeyStoreFailure of(Object e, KeyStorePlatform p) =>
        secretStoreFailureOf(e, platform: p);

    test('Linux plugin codes, including the ones with a space', () {
      const linux = KeyStorePlatform.linux;
      expect(
        of(PlatformException(code: 'KeyringLocked'), linux),
        KeyStoreFailure.locked,
      );
      expect(
        of(PlatformException(code: 'Libsecret error', message: 'x'), linux),
        KeyStoreFailure.notRunning,
      );
      expect(
        of(PlatformException(code: 'StorageError'), linux),
        KeyStoreFailure.notRunning,
      );
      expect(
        of(PlatformException(code: 'SecretNotFound'), linux),
        KeyStoreFailure.notFound,
      );
    });

    test('macOS: a locked or refused keychain is locked, anything else '
        'unknown', () {
      const mac = KeyStorePlatform.macos;
      for (final status in [-25308, -25293, -128]) {
        expect(
          of(
            PlatformException(
              code: 'Unexpected security result code',
              details: status,
            ),
            mac,
          ),
          KeyStoreFailure.locked,
          reason: '$status',
        );
      }
      expect(
        of(
          PlatformException(
            code: 'Unexpected security result code',
            details: -34018,
          ),
          mac,
        ),
        KeyStoreFailure.unknown,
      );
    });

    test('Windows: a failed decryption or a corrupt file is undecryptable', () {
      const win = KeyStorePlatform.windows;
      expect(of(_SampleWindowsException(), win), KeyStoreFailure.undecryptable);
      expect(
        of(const FormatException('bad json'), win),
        KeyStoreFailure.undecryptable,
      );
      expect(of(StateError('other'), win), KeyStoreFailure.unknown);
    });

    test('a failure on another platform is never read as a Windows one', () {
      expect(
        of(const FormatException('x'), KeyStorePlatform.linux),
        KeyStoreFailure.unknown,
      );
    });
  });

  test('the exception is logged by its kind, with no plugin text', () {
    const e = SecretStoreException(KeyStoreFailure.notRunning);
    expect(describeError(e), 'SecretStoreException(notRunning)');
    expect(
      describeError(
        const SecretStoreException(
          KeyStoreFailure.locked,
          action: KeyStoreAction.checkBeforeSave,
        ),
      ),
      'SecretStoreException(locked, checkBeforeSave)',
    );
  });
}
