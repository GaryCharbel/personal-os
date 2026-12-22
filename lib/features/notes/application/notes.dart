import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// What the Notes page shows: the pinned notes, then the rest (each most
/// recently edited first), and how many notes the search or tag filter
/// left out.
typedef NotesPage = ({List<Note> pinned, List<Note> others, int hidden});

/// Whether [n] (with its [tags]) has every word of [query], in its title,
/// text or tag names; capitals don't matter. An empty query matches.
bool noteMatches(Note n, List<Tag> tags, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) {
    return w.isNotEmpty;
  });
  if (words.isEmpty) return true;
  final text = [
    n.title,
    n.body,
    for (final t in tags) '#${t.name}',
  ].join('\n').toLowerCase();
  return words.every(text.contains);
}

/// [notes] split into pinned and the rest, each most recently edited first
/// (ties by id, so the order never flickers); deleted ones left out. With
/// [query] and/or [tagId], only the notes that match. Pure.
NotesPage notesPageOf(
  List<Note> notes, {
  Map<String, List<Tag>> tags = const {},
  String query = '',
  String? tagId,
}) {
  final all = [
    for (final n in notes)
      if (n.deletedAt == null) n,
  ];
  final live = [
    for (final n in all)
      if ((tagId == null ||
              (tags[n.id] ?? const []).any((t) => t.id == tagId)) &&
          noteMatches(n, tags[n.id] ?? const [], query))
        n,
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
    hidden: all.length - live.length,
  );
}

/// The tags [notes] use, by name, each with how many of them have it.
List<({Tag tag, int count})> tagsInUse(
  List<Note> notes,
  Map<String, List<Tag>> tags,
) {
  final byId = <String, ({Tag tag, int count})>{};
  for (final n in notes) {
    if (n.deletedAt != null) continue;
    for (final t in tags[n.id] ?? const <Tag>[]) {
      byId[t.id] = (tag: t, count: (byId[t.id]?.count ?? 0) + 1);
    }
  }
  return byId.values.toList()..sort((a, b) {
    final c = a.tag.name.toLowerCase().compareTo(b.tag.name.toLowerCase());
    return c != 0 ? c : a.tag.id.compareTo(b.tag.id);
  });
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

/// The notes linked to one project (both pinned and not), live.
final projectNotesProvider = StreamProvider.autoDispose
    .family<List<Note>, String>(
      (ref, projectId) =>
          ref.watch(noteRepositoryProvider).watchAll(projectId: projectId),
    );

/// The notes linked to one task, live.
final taskNotesProvider = StreamProvider.autoDispose.family<List<Note>, String>(
  (ref, taskId) => ref.watch(noteRepositoryProvider).watchAll(taskId: taskId),
);

/// One task, live, for naming it on its notes (null once it's gone;
/// deleted ones still come, with their `deletedAt`).
final noteTaskProvider = StreamProvider.autoDispose.family<Task?, String>(
  (ref, taskId) => ref.watch(taskRepositoryProvider).watchTask(taskId),
);

/// noteId → its tags, live.
final noteTagsProvider = StreamProvider.autoDispose<Map<String, List<Tag>>>(
  (ref) => ref.watch(noteRepositoryProvider).watchTagsByNote(),
);

/// What's typed in the Notes page's search.
class NotesSearch extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final notesSearchProvider = NotifierProvider<NotesSearch, String>(
  NotesSearch.new,
);

/// The tag the Notes page is narrowed to (its id), or null.
class NotesTagFilter extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? tagId) => state = tagId;
}

final notesTagFilterProvider = NotifierProvider<NotesTagFilter, String?>(
  NotesTagFilter.new,
);

/// The tags the notes in view use, for the page's filter.
final notesTagsInUseProvider =
    Provider.autoDispose<List<({Tag tag, int count})>>((ref) {
      final notes = ref.watch(notesListProvider).value ?? const <Note>[];
      final tags = ref.watch(noteTagsProvider).value ?? const {};
      return tagsInUse(notes, tags);
    });

/// The tag the page is actually narrowed to: the chosen one while a note
/// in view has it (the other side's tag, or one just taken off its last
/// note, narrows nothing; it applies again when it's back in view).
final notesActiveTagProvider = Provider.autoDispose<String?>((ref) {
  final wanted = ref.watch(notesTagFilterProvider);
  if (wanted == null) return null;
  return ref.watch(notesTagsInUseProvider).any((t) => t.tag.id == wanted)
      ? wanted
      : null;
});

/// The Notes page, live: once both the notes and their tags are in, and an
/// error in either is the page's error.
final notesPageProvider = Provider.autoDispose<AsyncValue<NotesPage>>((ref) {
  final tags = ref.watch(noteTagsProvider);
  final list = ref.watch(notesListProvider);
  final query = ref.watch(notesSearchProvider);
  final tagId = ref.watch(notesActiveTagProvider);
  if (!tags.hasValue) {
    return tags.hasError
        ? AsyncError(tags.error!, tags.stackTrace!)
        : const AsyncLoading();
  }
  return list.whenData(
    (list) => notesPageOf(list, tags: tags.value!, query: query, tagId: tagId),
  );
});
