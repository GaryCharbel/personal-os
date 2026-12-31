import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';

void main() {
  group('keyStoreMessage', () {
    String read(KeyStoreFailure f, KeyStorePlatform p) =>
        keyStoreMessage(f, platform: p, action: KeyStoreAction.read);

    test('Windows: a key that cannot be decrypted says why and to paste '
        'it again', () {
      expect(
        read(KeyStoreFailure.undecryptable, KeyStorePlatform.windows),
        "The saved key can't be decrypted on this Windows account (it was "
        'saved by another user or on another PC). Paste your key again.',
      );
    });

    test('Linux: the keyring is locked or not running', () {
      for (final f in [
        KeyStoreFailure.locked,
        KeyStoreFailure.notRunning,
        KeyStoreFailure.unknown,
      ]) {
        expect(
          read(f, KeyStorePlatform.linux),
          'The system keyring is locked or not running. Unlock it, then '
          'try again.',
        );
      }
    });

    test('macOS: Keychain did not release the key', () {
      for (final f in [KeyStoreFailure.locked, KeyStoreFailure.unknown]) {
        expect(
          read(f, KeyStorePlatform.macos),
          "Keychain didn't release the key. Unlock your keychain, then try "
          'again.',
        );
      }
    });

    test('a failed check for a saved key before saving is a read failure, '
        "with that platform's advice (not the disk-space one)", () {
      String check(KeyStoreFailure f, KeyStorePlatform p) => keyStoreMessage(
        f,
        platform: p,
        action: KeyStoreAction.checkBeforeSave,
      );
      for (final f in [KeyStoreFailure.locked, KeyStoreFailure.unknown]) {
        expect(
          check(f, KeyStorePlatform.windows),
          "Windows couldn't open the app's saved key file to check for a key "
          'saved before, so the new key was not saved. Restart Personal OS, '
          'then try again.',
        );
        expect(
          check(f, KeyStorePlatform.linux),
          "The system keyring is locked or not running, so the app couldn't "
          'check for a saved key and the new key was not saved. Unlock it, '
          'then try again.',
        );
        expect(
          check(f, KeyStorePlatform.macos),
          "Keychain didn't let the app check for a saved key, so the new key "
          'was not saved. Unlock your keychain, then try again.',
        );
        for (final p in KeyStorePlatform.values) {
          expect(check(f, p), isNot(contains('free space')));
        }
      }
    });

    test('no message talks about another platform', () {
      for (final a in KeyStoreAction.values) {
        for (final f in KeyStoreFailure.values) {
          final win = keyStoreMessage(
            f,
            platform: KeyStorePlatform.windows,
            action: a,
          );
          expect(win.toLowerCase(), isNot(contains('keyring')), reason: win);
          expect(win.toLowerCase(), isNot(contains('keychain')), reason: win);
          final mac = keyStoreMessage(
            f,
            platform: KeyStorePlatform.macos,
            action: a,
          );
          expect(mac, isNot(contains('Windows')), reason: mac);
          expect(mac.toLowerCase(), isNot(contains('keyring')), reason: mac);
          final linux = keyStoreMessage(
            f,
            platform: KeyStorePlatform.linux,
            action: a,
          );
          expect(linux, isNot(contains('Windows')), reason: linux);
          expect(linux, isNot(contains('Keychain')), reason: linux);
        }
      }
    });

    test('every message says what happened and what to do', () {
      for (final p in KeyStorePlatform.values) {
        for (final a in KeyStoreAction.values) {
          for (final f in KeyStoreFailure.values) {
            final m = keyStoreMessage(f, platform: p, action: a);
            expect(m.split('. ').length, greaterThanOrEqualTo(2), reason: m);
            expect(m, endsWith('.'), reason: m);
          }
        }
      }
    });
  });

  group('keyWasCleared', () {
    test('only after a failure that removes the entry, and only when the '
        'retry finds nothing', () {
      expect(
        keyWasCleared(lastFailure: KeyStoreFailure.undecryptable, found: false),
        isTrue,
      );
      expect(
        keyWasCleared(lastFailure: KeyStoreFailure.undecryptable, found: true),
        isFalse,
      );
      expect(
        keyWasCleared(lastFailure: KeyStoreFailure.locked, found: false),
        isFalse,
      );
      expect(keyWasCleared(lastFailure: null, found: false), isFalse);
    });

    test('only an undecryptable entry is removed by the store itself', () {
      for (final f in KeyStoreFailure.values) {
        expect(f.clearsEntry, f == KeyStoreFailure.undecryptable, reason: '$f');
      }
    });
  });

  group('keyClearedMessage', () {
    test('says the key was cleared and what to do', () {
      expect(
        keyClearedMessage(KeyStorePlatform.windows),
        "The saved key couldn't be decrypted on this Windows account, so it "
        'was cleared. Paste your key again.',
      );
      for (final p in KeyStorePlatform.values) {
        expect(keyClearedMessage(p), contains('cleared'));
        expect(keyClearedMessage(p), endsWith('Paste your key again.'));
      }
    });
  });
}
