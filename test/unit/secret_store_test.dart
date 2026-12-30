import 'package:flutter/services.dart';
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

void main() {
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
  });
}
