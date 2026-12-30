import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/api_key.dart';

void main() {
  group('keyProblem', () {
    test('nothing typed, or only spaces, is empty', () {
      expect(keyProblem(''), ApiKeyProblem.empty);
      expect(keyProblem('   \n\t'), ApiKeyProblem.empty);
    });

    test('spaces around a pasted key are fine (they are trimmed)', () {
      expect(keyProblem('  sample-key-not-real-0001  '), isNull);
      expect(
        normalizeKey('  sample-key-not-real-0001\n'),
        'sample-key-not-real-0001',
      );
    });

    test('a space or line break inside the key is a problem', () {
      expect(keyProblem('sample-key not-real-0001'), ApiKeyProblem.hasSpaces);
      expect(keyProblem('sample-key-\nnot-real-0001'), ApiKeyProblem.hasSpaces);
    });

    test('something far too short to be a key', () {
      expect(keyProblem('abc123'), ApiKeyProblem.tooShort);
    });

    test('characters a key never has (quotes, accents, emoji)', () {
      expect(
        keyProblem('"sample-key-not-real-0001"'),
        ApiKeyProblem.wrongCharacters,
      );
      expect(
        keyProblem('sample-kéy-not-real-0001'),
        ApiKeyProblem.wrongCharacters,
      );
    });

    test('every problem has a message that says what to do', () {
      for (final p in ApiKeyProblem.values) {
        expect(p.message, isNotEmpty);
        expect(p.message, contains('.'));
      }
    });
  });

  group('looksLikeAnthropicKey', () {
    test('only a warning: the usual prefix, or not', () {
      expect(looksLikeAnthropicKey('sk-ant-sample-not-real'), isTrue);
      expect(looksLikeAnthropicKey('sample-key-not-real'), isFalse);
    });
  });

  group('maskKey', () {
    test('keeps only the first 6 and last 4 characters', () {
      final masked = maskKey('sample-key-not-real-0001');
      expect(masked, startsWith('sample'));
      expect(masked, endsWith('0001'));
      expect(masked, isNot(contains('not-real')));
    });

    test('the dots do not tell the length', () {
      expect(
        maskKey('sample-key-not-real-0001').length,
        maskKey('sample-key-not-real-0001-and-much-longer').length,
      );
    });

    test('a short key shows nothing of itself', () {
      expect(maskKey('short-key-12'), isNot(contains('short')));
      expect(maskKey('short-key-12'), isNot(contains('12')));
    });
  });
}
