import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/text_match.dart';

/// What SQLite's GLOB does, for the characters these patterns use: `*`
/// for any run, `[...]` for one of a set, anything else literally.
bool glob(String pattern, String text) {
  final re = StringBuffer('^');
  for (var i = 0; i < pattern.length; i++) {
    final c = pattern[i];
    if (c == '*') {
      re.write('.*');
    } else if (c == '[') {
      final end = pattern.indexOf(']', i + 2);
      final set = pattern.substring(i + 1, end);
      re.write('[${RegExp.escape(set)}]');
      i = end;
    } else {
      re.write(RegExp.escape(c));
    }
  }
  re.write(r'$');
  return RegExp(re.toString(), dotAll: true).hasMatch(text);
}

bool allMatch(List<String> patterns, String text) =>
    patterns.every((p) => glob(p, text));

void main() {
  group('foldText', () {
    test('lower-cases and drops common Latin accents', () {
      expect(foldText('Été Café'), 'ete cafe');
      expect(foldText('Straße'), 'strasse');
    });
  });

  group('lettersInOrderGlobs', () {
    test('nothing to look for: no pattern', () {
      expect(lettersInOrderGlobs(''), isEmpty);
      expect(lettersInOrderGlobs('   '), isEmpty);
    });

    test('one pattern per word, letters in order with gaps', () {
      final p = lettersInOrderGlobs('wr  inv');
      expect(p, hasLength(2));
      expect(allMatch(p, 'Website relaunch: invoice'), isTrue);
      expect(allMatch(p, 'Invoice for the website relaunch'), isTrue);
      expect(allMatch(p, 'Website relaunch'), isFalse, reason: 'no "inv"');
      expect(allMatch(lettersInOrderGlobs('wlh'), 'Website relaunch'), isTrue);
      expect(allMatch(lettersInOrderGlobs('rw'), 'Website relaunch'), isFalse);
      expect(allMatch(lettersInOrderGlobs('zz'), 'Website relaunch'), isFalse);
    });

    test('ignores case and accents both ways', () {
      expect(allMatch(lettersInOrderGlobs('cafe'), 'CAFÉ CRÈME'), isTrue);
      expect(allMatch(lettersInOrderGlobs('CAFÉ'), 'cafe'), isTrue);
      expect(allMatch(lettersInOrderGlobs('ete'), 'Été plans'), isTrue);
      expect(allMatch(lettersInOrderGlobs('ca'), 'Ça va'), isTrue);
      expect(allMatch(lettersInOrderGlobs('istanbul'), 'İstanbul'), isTrue);
    });

    test('a letter pair typed for a ligature still finds it', () {
      expect(allMatch(lettersInOrderGlobs('strasse'), 'Straße'), isTrue);
      expect(allMatch(lettersInOrderGlobs('aesop'), 'Æsop'), isTrue);
      expect(allMatch(lettersInOrderGlobs('oeuvre'), 'Œuvre'), isTrue);
    });

    test('wildcard characters typed are looked for as themselves', () {
      expect(allMatch(lettersInOrderGlobs('a*b'), 'a*b'), isTrue);
      expect(allMatch(lettersInOrderGlobs('a*b'), 'axb'), isFalse);
      expect(allMatch(lettersInOrderGlobs('?'), 'why?'), isTrue);
      expect(allMatch(lettersInOrderGlobs('?'), 'why'), isFalse);
      expect(allMatch(lettersInOrderGlobs('[x]'), 'a [x] b'), isTrue);
      expect(allMatch(lettersInOrderGlobs('[x]'), 'x'), isFalse);
    });

    test('lets through everything the palette ranking would match', () {
      // (the ranking in Dart is exact; this only has to be no stricter)
      const texts = [
        'Website relaunch',
        'Café crème',
        'ÉTÉ PLANS',
        'Straße 12',
        'Renew the gym membership',
      ];
      const queries = ['web', 'wbr', 'cafe', 'été', 'strasse', 'renew gym'];
      for (final q in queries) {
        for (final t in texts) {
          final words = foldText(q).split(' ').where((w) => w.isNotEmpty);
          final ranked = words.every((w) {
            var from = 0;
            for (final ch in w.split('')) {
              final i = foldText(t).indexOf(ch, from);
              if (i == -1) return false;
              from = i + 1;
            }
            return true;
          });
          if (ranked) {
            expect(
              allMatch(lettersInOrderGlobs(q), t),
              isTrue,
              reason: '$q $t',
            );
          }
        }
      }
    });
  });

  group('runGlobs and prefixGlob', () {
    test('a run is the word unbroken; a prefix is the first word at the '
        'start', () {
      expect(allMatch(runGlobs('relaunch web'), 'Website relaunch'), isTrue);
      expect(allMatch(runGlobs('rl'), 'Website relaunch'), isFalse);
      expect(glob(prefixGlob('WEB re')!, 'Website relaunch'), isTrue);
      expect(glob(prefixGlob('relaunch')!, 'Website relaunch'), isFalse);
      expect(glob(prefixGlob('cafe')!, 'Café crème'), isTrue);
      expect(prefixGlob('  '), isNull);
    });
  });
}
