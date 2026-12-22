import 'dart:math' as math;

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
  const PaletteItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.icon,
    required this.run,
    this.detail,
    this.keywords = const [],
    this.shortcut,
  });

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
}

/// How well [query] matches [text], higher is better; null when it doesn't.
///
/// Case is folded in Dart (SQLite folds ASCII only). Every word of the query
/// must appear in [text], as a run of letters or as letters in order with
/// gaps. A run beats letters in order; at the start of [text] beats at the
/// start of a word, which beats the middle of one. A blank query matches
/// anything with 0. With [lettersInOrder] false, only runs count.
int? fuzzyScore(String query, String text, {bool lettersInOrder = true}) {
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return 0;
  final t = text.toLowerCase();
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
/// word must appear as a run (letters scattered across several keywords
/// find too much); ties go by kind order, then label.
List<PaletteItem> rankItems(
  String query,
  List<PaletteItem> items, {
  int limit = 50,
}) {
  if (query.trim().isEmpty) return items.take(limit).toList();
  final scored = <(PaletteItem, int)>[];
  for (final item in items) {
    var s = fuzzyScore(query, item.label);
    if (s == null && item.keywords.isNotEmpty) {
      final viaKeywords = fuzzyScore(
        query,
        '${item.label} ${item.keywords.join(' ')}',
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
    return a.$1.label.toLowerCase().compareTo(b.$1.label.toLowerCase());
  });
  return [for (final (item, _) in scored.take(limit)) item];
}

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
