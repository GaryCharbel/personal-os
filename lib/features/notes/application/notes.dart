import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// What the Notes page shows: the pinned notes, then the rest. Each most
/// recently edited first.
typedef NotesPage = ({List<Note> pinned, List<Note> others});

/// [notes] split into pinned and the rest, each most recently edited first
/// (ties by id, so the order never flickers); deleted ones left out. Pure.
NotesPage notesPageOf(List<Note> notes) {
  final live = [
    for (final n in notes)
      if (n.deletedAt == null) n,
  ];
  live.sort((a, b) {
    final c = b.updatedAt.compareTo(a.updatedAt);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return (
    pinned: [
      for (final n in live)
        if (n.pinned) n,
    ],
    others: [
      for (final n in live)
        if (!n.pinned) n,
    ],
  );
}

final _lineMark = RegExp(r'^\s*(#{1,6}\s+|>\s?|[-*+]\s+\[[ xX]\]\s+|[-*+]\s+)');
final _inlineMark = RegExp(r'(\*\*|__|`)(\S(?:.*?\S)?)\1');
final _onlyMarks = RegExp(r'^\s*([-*_#>=]\s*)+$');

/// [line] without the Markdown marks that start it (heading, quote, list,
/// checkbox) or wrap its words (bold, code): how it reads on a card. A
/// line of nothing but marks (a rule, an empty heading) reads as nothing.
String plainLine(String line) => _onlyMarks.hasMatch(line)
    ? ''
    : line
          .replaceFirst(_lineMark, '')
          .replaceAllMapped(_inlineMark, (m) => m[2]!)
          .trim();

/// The body's lines that say something, as they read on a card.
Iterable<String> _lines(Note n) =>
    n.body.split('\n').map(plainLine).where((l) => l.isNotEmpty);

/// What a note is called: its title, or else its first line of text.
String noteHeading(Note n) {
  final t = n.title.trim();
  if (t.isNotEmpty) return t;
  return _lines(n).firstOrNull ?? 'Untitled note';
}

/// The start of a note's text for its card (without the line that already
/// serves as its heading).
String notePreview(Note n, {int maxLines = 5}) {
  final lines = _lines(n);
  return (n.title.trim().isEmpty ? lines.skip(1) : lines)
      .take(maxLines)
      .join('\n');
}

/// When [n] was last edited, for its card: "Edited today 3:40 PM",
/// "Edited yesterday", "Edited 12 Dec".
String editedLabel(Note n, DateFormats formats, DateTime today) {
  final at = n.updatedAt.toLocal();
  // A time ahead of the clock (the clock was changed, or the data came
  // from another computer) is just a date.
  if (at.startOfDay.isAfter(today.startOfDay)) {
    return 'Edited ${formats.shortDate(at)}';
  }
  final day = formats.relativeDay(at, now: today);
  return switch (day) {
    'Today' => 'Edited today ${formats.time(at)}',
    'Yesterday' => 'Edited yesterday',
    _ => 'Edited $day',
  };
}

/// Every note in the current Work/Personal view.
final notesListProvider = StreamProvider.autoDispose<List<Note>>(
  (ref) => ref
      .watch(noteRepositoryProvider)
      .watchAll(environment: ref.watch(environmentFilterProvider).environment),
);

/// The Notes page, live.
final notesPageProvider = Provider.autoDispose<AsyncValue<NotesPage>>(
  (ref) => ref.watch(notesListProvider).whenData(notesPageOf),
);
