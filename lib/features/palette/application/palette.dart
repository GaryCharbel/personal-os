import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/sections.dart';

/// What a palette entry is. The order here is the order ties are broken in,
/// so later kinds (commands, tasks, projects, notes, events, reminders) are
/// added in the order they should rank.
enum PaletteKind {
  section('Page');

  const PaletteKind(this.label);

  /// Shown on the row, so the kind isn't told by its icon alone.
  final String label;
}

/// Where an entry runs: the app shell that opened the palette, after the
/// palette has closed.
class PaletteContext {
  const PaletteContext({required this.context, required this.router});

  /// The shell's context, for opening a dialog or reading providers.
  final BuildContext context;
  final GoRouter router;
}

/// One thing the palette can find and run.
class PaletteItem {
  /// Folds [label] and [keywords] once here, so typing never re-folds them.
  PaletteItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.icon,
    required this.run,
    this.detail,
    this.keywords = const [],
    this.shortcut,
  }) : foldedLabel = foldText(label),
       foldedWithKeywords = foldText('$label ${keywords.join(' ')}');

  /// Unique among all entries; used for the row's key.
  final String id;
  final PaletteKind kind;
  final String label;
  final IconData icon;

  /// A second line (a date, a project); none for a page.
  final String? detail;

  /// Other words that find it, ranked below a match on [label].
  final List<String> keywords;

  /// The key combination that does the same, e.g. 'Ctrl + 3'.
  final String? shortcut;
  final void Function(PaletteContext ctx) run;

  /// [label] through [foldText].
  final String foldedLabel;

  /// [label] and [keywords] through [foldText], for keyword matches.
  final String foldedWithKeywords;
}

/// How well [query] matches [text], higher is better; null when it doesn't.
///
/// Case and common Latin accents are folded in Dart ([foldText]; SQLite
/// folds ASCII only), so "cafe" finds "Café". Every word of the query
/// must appear in [text], as a run of letters or as letters in order with
/// gaps. A run beats letters in order; at the start of [text] beats at the
/// start of a word, which beats the middle of one. A blank query matches
/// anything with 0. With [lettersInOrder] false, only runs count.
int? fuzzyScore(String query, String text, {bool lettersInOrder = true}) =>
    _scoreFolded(
      _queryWords(query),
      foldText(text),
      lettersInOrder: lettersInOrder,
    );

/// The folded, non-empty words of [query].
List<String> _queryWords(String query) =>
    foldText(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// [fuzzyScore] for words and text that are already folded.
int? _scoreFolded(
  List<String> words,
  String t, {
  required bool lettersInOrder,
}) {
  if (words.isEmpty) return 0;
  var total = 0;
  for (final w in words) {
    final s = _wordScore(w, t, lettersInOrder: lettersInOrder);
    if (s == null) return null;
    total += s;
  }
  if (t.startsWith(words.join(' '))) total += 40;
  return total;
}

/// Best score of one lower-cased query word in lower-cased [t].
int? _wordScore(String w, String t, {required bool lettersInOrder}) {
  int? best;
  for (var i = t.indexOf(w); i != -1; i = t.indexOf(w, i + 1)) {
    final s =
        100 +
        4 * w.length +
        (i == 0
            ? 60
            : _startsWord(t, i)
            ? 30
            : 0);
    best = math.max(best ?? s, s);
  }
  if (best != null || !lettersInOrder) return best;
  // Letters in order, with gaps: always below any run (capped under 100).
  var s = 10;
  var from = 0;
  var previous = -2;
  for (var k = 0; k < w.length; k++) {
    final i = t.indexOf(w[k], from);
    if (i == -1) return null;
    if (i == previous + 1) s += 3;
    if (i == 0 || _startsWord(t, i)) s += 5;
    previous = i;
    from = i + 1;
  }
  return math.min(s, 99);
}

/// Whether the character at [i] begins a word (follows a non-letter).
bool _startsWord(String t, int i) =>
    i == 0 || !_letterOrDigit.hasMatch(t[i - 1]);

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// The entries matching [query], best first, at most [limit].
///
/// A blank query keeps [items] in their given order. Otherwise a match on
/// the label ranks above one found only through the keywords, where each
/// word must appear as a substring (letters scattered across several
/// keywords find too much). Ties go by kind order, then label, then id, so
/// equal entries never swap places between keystrokes.
List<PaletteItem> rankItems(
  String query,
  List<PaletteItem> items, {
  int limit = 50,
}) {
  if (query.trim().isEmpty) return items.take(limit).toList();
  // The query is folded once; each item was folded when it was made.
  final words = _queryWords(query);
  final scored = <(PaletteItem, int)>[];
  for (final item in items) {
    var s = _scoreFolded(words, item.foldedLabel, lettersInOrder: true);
    if (s == null && item.keywords.isNotEmpty) {
      final viaKeywords = _scoreFolded(
        words,
        item.foldedWithKeywords,
        lettersInOrder: false,
      );
      if (viaKeywords != null) s = viaKeywords ~/ 2;
    }
    if (s != null) scored.add((item, s));
  }
  scored.sort((a, b) {
    final byScore = b.$2.compareTo(a.$2);
    if (byScore != 0) return byScore;
    final byKind = a.$1.kind.index.compareTo(b.$1.kind.index);
    if (byKind != 0) return byKind;
    final byLabel = a.$1.label.toLowerCase().compareTo(
      b.$1.label.toLowerCase(),
    );
    if (byLabel != 0) return byLabel;
    return a.$1.id.compareTo(b.$1.id);
  });
  return [for (final (item, _) in scored.take(limit)) item];
}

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

final Map<String, String> _unaccented = {
  for (final (from, to) in const [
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
  ])
    for (final ch in from.split('')) ch: to,
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
};

/// The key that opens the palette: Cmd+K on macOS (Ctrl+K edits text
/// there), Ctrl+K elsewhere (Win+K belongs to Windows).
SingleActivator paletteActivator(TargetPlatform platform) =>
    platform == TargetPlatform.macOS
    ? const SingleActivator(LogicalKeyboardKey.keyK, meta: true)
    : const SingleActivator(LogicalKeyboardKey.keyK, control: true);

/// [paletteActivator] as key caps, e.g. 'Ctrl + K'.
String paletteShortcutLabel(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ? '⌘ + K' : 'Ctrl + K';

/// What a screen reader says after the query changes.
String resultsAnnouncement(int count, String query) => switch (count) {
  0 => 'No page matches “${query.trim()}”',
  1 => '1 page',
  _ => '$count pages',
};

/// What a screen reader says when [item], at [index] of [count], is chosen.
String selectionAnnouncement(PaletteItem item, int index, int count) =>
    '${item.label}, ${item.kind.label}, ${index + 1} of $count';

/// A row's spoken label: name, kind and shortcut.
String rowLabel(PaletteItem item) =>
    [item.label, item.kind.label, ?item.shortcut].join(', ');

/// One entry per page, in sidebar order, with the shortcut that opens it.
List<PaletteItem> sectionItems(List<AppSection> sections) {
  var mainIndex = 0;
  return [
    for (final s in sections)
      PaletteItem(
        id: 'section:${s.id}',
        kind: PaletteKind.section,
        label: s.label,
        icon: s.icon,
        keywords: s.keywords,
        shortcut: s.group == SectionGroup.system
            ? (s.path == '/settings' ? 'Ctrl + ,' : null)
            : (++mainIndex <= 9 ? 'Ctrl + $mainIndex' : null),
        run: (ctx) => ctx.router.go(s.path),
      ),
  ];
}

/// Everything the palette can find. Each source joins this list: today the
/// pages; commands and records are added by later slices.
final paletteItemsProvider = Provider<List<PaletteItem>>(
  (ref) => [...sectionItems(appSections)],
);
