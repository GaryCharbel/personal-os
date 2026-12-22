/// Matching typed text against names, without regard to case or common
/// Latin accents, in Dart ([foldText]) and as SQLite GLOB patterns that
/// narrow a table down before Dart ranks what is left ([runGlobs]). SQLite's own LIKE
/// folds ASCII case only, so "cafe" would never find "Café" there.
library;

/// [text] in lower case without common Latin accents ("Été" becomes "ete",
/// "Straße" becomes "strasse"), for matching what was typed without them.
String foldText(String text) {
  final out = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    // Combining marks (a decomposed accent, the dot of a lower-cased İ).
    if (rune >= 0x300 && rune <= 0x36f) continue;
    final ch = String.fromCharCode(rune);
    out.write(_unaccented[ch] ?? ch);
  }
  return out.toString();
}

/// The folded, non-empty words of [query].
List<String> foldedWords(String query) =>
    foldText(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

const _accented = [
  ('àáâãäåāăą', 'a'),
  ('çćĉċč', 'c'),
  ('ďđ', 'd'),
  ('èéêëēĕėęě', 'e'),
  ('ĝğġģ', 'g'),
  ('ĥħ', 'h'),
  ('ìíîïĩīĭįı', 'i'),
  ('ĵ', 'j'),
  ('ķ', 'k'),
  ('ĺļľŀł', 'l'),
  ('ñńņňŉ', 'n'),
  ('òóôõöøōŏő', 'o'),
  ('ŕŗř', 'r'),
  ('śŝşšș', 's'),
  ('ţťŧț', 't'),
  ('ùúûüũūŭůűų', 'u'),
  ('ŵ', 'w'),
  ('ýÿŷ', 'y'),
  ('źżž', 'z'),
];

/// Letters written as two when folded: the pair typed finds the one.
const _ligatures = {'ss': 'ßẞ', 'ae': 'æÆ', 'oe': 'œŒ'};

final Map<String, String> _unaccented = {
  for (final (from, to) in _accented)
    for (final ch in from.split('')) ch: to,
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
};

/// Folded letter → every character that folds to it (both cases).
final Map<String, String> _variants = () {
  final out = <String, Set<String>>{};
  void add(String folded, String ch) {
    final set = out.putIfAbsent(folded, () => {folded, ?_upper(folded)});
    set.add(ch);
    final upper = _upper(ch);
    if (upper != null) set.add(upper);
  }

  for (final (from, to) in _accented) {
    for (final ch in from.split('')) {
      add(to, ch);
    }
  }
  add('i', 'İ');
  return {for (final e in out.entries) e.key: e.value.join()};
}();

/// [ch] in upper case when that is one different character.
String? _upper(String ch) {
  final u = ch.toUpperCase();
  return u != ch && u.runes.length == 1 ? u : null;
}

/// One GLOB element matching any character that folds to [ch] (and, with
/// [extra], those characters too).
String _globChar(String ch, [String extra = '']) {
  final set = (_variants[ch] ?? '$ch${_upper(ch) ?? ''}') + extra;
  if (set.runes.length > 1) return '[$set]';
  // GLOB's own marks are looked for as themselves.
  return switch (ch) {
    '*' || '?' || '[' => '[$ch]',
    _ => ch,
  };
}

/// [word] (folded) as GLOB elements, one per letter. With [ligatures],
/// each letter pair that one character folds to ("ss" for ß) is that
/// character instead.
String _globWord(String word, {required bool ligatures}) {
  final chars = [for (final r in word.runes) String.fromCharCode(r)];
  final out = StringBuffer();
  for (var i = 0; i < chars.length; i++) {
    final pair = i + 1 < chars.length ? chars[i] + chars[i + 1] : '';
    final ligature = ligatures ? _ligatures[pair] : null;
    if (ligature != null) {
      out.write('[$ligature]');
      i++;
    } else {
      out.write(_globChar(chars[i]));
    }
  }
  return out.toString();
}

/// [word] (folded) as GLOB runs: the letters as typed, and, when it has a
/// letter pair that a ligature folds to ("ss", "ae", "oe"), also with
/// those pairs as the ligature ("Straße" for "strasse").
List<String> _globAlternatives(String word) {
  final plain = _globWord(word, ligatures: false);
  final joined = _globWord(word, ligatures: true);
  return [plain, if (joined != plain) joined];
}

/// The GLOB patterns for each word of [query]: the word appears unbroken,
/// in any case and with or without accents. A word may have two patterns
/// (as typed, or with a ligature for a letter pair), either of which will
/// do. Together they let through every name that has each word unbroken
/// once folded, so they can narrow a table in SQL before the exact ranking
/// in Dart. None for a blank query.
List<List<String>> runGlobs(String query) => [
  for (final w in foldedWords(query))
    [for (final g in _globAlternatives(w)) '*$g*'],
];

/// GLOB patterns, either of which will do, for names that start with the
/// first word of [query]; null for a blank query.
List<String>? prefixGlob(String query) {
  final words = foldedWords(query);
  if (words.isEmpty) return null;
  return [for (final g in _globAlternatives(words.first)) '$g*'];
}
