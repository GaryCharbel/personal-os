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
    /// A made-up key of [n] characters: a, b, c… so each shown character
    /// can be counted.
    String keyOf(int n) =>
        String.fromCharCodes([for (var i = 0; i < n; i++) 97 + i % 26]);
    int shown(String masked) => masked.replaceAll(maskDots, '').length;

    test('8 characters: only dots', () {
      expect(maskKey(keyOf(8)), maskDots);
    });

    test('11 characters, just under 12: only dots', () {
      expect(maskKey(keyOf(11)), maskDots);
    });

    test('12 characters: 3 shown, all at the end', () {
      final m = maskKey(keyOf(12));
      expect(shown(m), 3);
      expect(m, '${maskDots}jkl');
    });

    test('16 characters: the last 4', () {
      expect(maskKey(keyOf(16)), '${maskDots}mnop');
    });

    test('20 characters: 1 at the start, the last 4', () {
      expect(maskKey(keyOf(20)), 'a${maskDots}qrst');
    });

    test('100 and more: the first 6 and the last 4, no more', () {
      expect(maskKey(keyOf(108)), startsWith('abcdef$maskDots'));
      expect(shown(maskKey(keyOf(108))), 10);
      expect(shown(maskKey(keyOf(400))), 10);
    });

    test('never more than a quarter of the key', () {
      for (var n = 1; n <= 120; n++) {
        expect(
          shown(maskKey(keyOf(n))),
          lessThanOrEqualTo(n ~/ 4),
          reason: '$n',
        );
      }
    });

    test('the dots do not tell the length', () {
      expect(
        maskKey('sample-key-not-real-0001').length,
        maskKey('sample-key-not-real-0001-and-much-longer').length - 4,
        reason: 'only the shown start grows, up to 6',
      );
      expect(maskKey(keyOf(100)).length, maskKey(keyOf(300)).length);
    });

    test('a short key shows nothing of itself', () {
      expect(maskKey('short-key-1'), maskDots);
    });
  });

  group('maskedKeyLabel', () {
    test('reads the last 4 characters, or only "Saved key"', () {
      expect(
        maskedKeyLabel(maskKey('sample-key-not-real-0001')),
        'Saved key ending in 0001',
      );
      expect(maskedKeyLabel(maskKey('sample-key-1')), 'Saved key');
      expect(maskedKeyLabel(maskKey('short')), 'Saved key');
    });
  });
}
