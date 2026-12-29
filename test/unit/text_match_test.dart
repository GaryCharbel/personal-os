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

/// Every word has a pattern that matches (each word may have several).
bool allMatch(List<List<String>> words, String text) =>
    words.every((alternatives) => alternatives.any((p) => glob(p, text)));

/// One of [alternatives] matches.
bool anyMatch(List<String>? alternatives, String text) =>
    alternatives!.any((p) => glob(p, text));

void main() {
  group('foldText', () {
    test('lower-cases and drops common Latin accents', () {
      expect(foldText('Été Café'), 'ete cafe');
      expect(foldText('Straße'), 'strasse');
    });
  });

  group('runGlobs', () {
    test('nothing to look for: no pattern', () {
      expect(runGlobs(''), isEmpty);
      expect(runGlobs('   '), isEmpty);
    });

    test('one pattern per word; each word unbroken, in any order', () {
      final p = runGlobs('launch  inv');
      expect(p, hasLength(2));
      expect(allMatch(p, 'Website relaunch: invoice'), isTrue);
      expect(allMatch(p, 'Invoice for the website relaunch'), isTrue);
      expect(allMatch(p, 'Website relaunch'), isFalse, reason: 'no "inv"');
      expect(allMatch(runGlobs('wlh'), 'Website relaunch'), isFalse);
    });

    test('ignores case and accents both ways', () {
      expect(allMatch(runGlobs('cafe'), 'CAFÉ CRÈME'), isTrue);
      expect(allMatch(runGlobs('CAFÉ'), 'cafe'), isTrue);
      expect(allMatch(runGlobs('ete'), 'Été plans'), isTrue);
      expect(allMatch(runGlobs('ca'), 'Ça va'), isTrue);
      expect(allMatch(runGlobs('istanbul'), 'İstanbul'), isTrue);
    });

    test('wildcard characters typed are looked for as themselves', () {
      expect(allMatch(runGlobs('a*b'), 'a*b'), isTrue);
      expect(allMatch(runGlobs('a*b'), 'axb'), isFalse);
      expect(allMatch(runGlobs('?'), 'why?'), isTrue);
      expect(allMatch(runGlobs('?'), 'why'), isFalse);
      expect(allMatch(runGlobs('[x]'), 'a [x] b'), isTrue);
      expect(allMatch(runGlobs('[x]'), 'x'), isFalse);
    });

    test('lets through everything with each word unbroken once folded', () {
      // (the ranking in Dart is exact; this only has to be no stricter)
      const texts = [
        'Website relaunch',
        'Café crème',
        'ÉTÉ PLANS',
        'Straße 12',
        'Œuvre complète',
        'Renew the gym membership',
      ];
      const queries = [
        'web',
        'launch',
        'cafe',
        'été',
        'strasse',
        'oeuvre',
        'renew gym',
      ];
      for (final q in queries) {
        for (final t in texts) {
          final words = foldText(q).split(' ').where((w) => w.isNotEmpty);
          if (words.every(foldText(t).contains)) {
            expect(allMatch(runGlobs(q), t), isTrue, reason: '$q $t');
          }
        }
      }
    });
  });

  group('prefixGlob, and runs with ligatures', () {
    test('a prefix is the first word at the start', () {
      expect(anyMatch(prefixGlob('WEB re'), 'Website relaunch'), isTrue);
      expect(anyMatch(prefixGlob('relaunch'), 'Website relaunch'), isFalse);
      expect(anyMatch(prefixGlob('cafe'), 'Café crème'), isTrue);
      expect(prefixGlob('  '), isNull);
    });

    test('a run finds a letter pair typed for a ligature, and the '
        'ligature typed for a pair', () {
      expect(allMatch(runGlobs('strasse'), 'Straße 12'), isTrue);
      expect(allMatch(runGlobs('strasse'), 'STRASSE 12'), isTrue);
      expect(allMatch(runGlobs('aesop'), 'Æsop'), isTrue);
      expect(allMatch(runGlobs('straße'), 'Strasse'), isTrue);
      // Never one letter and anything: "does" isn't "do… s".
      expect(allMatch(runGlobs('does'), 'Do the documents'), isFalse);
      expect(allMatch(runGlobs('does'), 'Who does'), isTrue);
      // A prefix too.
      expect(anyMatch(prefixGlob('strasse'), 'Straße 12'), isTrue);
      expect(anyMatch(prefixGlob('strasse'), 'Strasse 12'), isTrue);
      expect(anyMatch(prefixGlob('does'), 'Do the documents'), isFalse);
    });
  });
}
