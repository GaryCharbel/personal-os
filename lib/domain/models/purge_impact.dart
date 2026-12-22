/// The kinds of things that go with a deleted item when it's deleted for
/// good from the Archive, or that stay but lose their link to it.
enum PurgePart {
  subtask,
  checklistItem,
  reminder,
  queuedNotification,
  attachment,
  history,
  tag,
  dependency,
  milestone,

  /// A project's tasks that are deleted too (in the Archive).
  deletedTask,

  /// A repeating event's occurrences that were changed or left out.
  changedOccurrence,

  /// A project's tasks that aren't deleted.
  liveTask,
  note,
  event,
  focusSession,

  /// A note's own task and project.
  ownTask,
  ownProject,
}

/// What deleting one archived item for good takes with it ([goes]) and what
/// stays without its link to it ([kept]); only parts with a count above
/// zero are in either map. Pure.
class PurgeImpact {
  const PurgeImpact({
    this.goes = const {},
    this.kept = const {},
    this.repeats = false,
  });

  final Map<PurgePart, int> goes;
  final Map<PurgePart, int> kept;

  /// An event that repeats: every occurrence of its series goes with it.
  final bool repeats;

  @override
  bool operator ==(Object other) =>
      other is PurgeImpact &&
      other.repeats == repeats &&
      _sameMap(other.goes, goes) &&
      _sameMap(other.kept, kept);

  @override
  int get hashCode => Object.hash(
    repeats,
    Object.hashAllUnordered(
      goes.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      kept.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() =>
      'PurgeImpact(goes: $goes, kept: $kept, repeats: $repeats)';
}

bool _sameMap(Map<PurgePart, int> a, Map<PurgePart, int> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// What a purge left behind: the attachment folders it couldn't remove from
/// disk (in use by another app, or outside the attachments folder), by
/// where they are. The database part is done either way.
class PurgeOutcome {
  const PurgeOutcome({this.leftFiles = const []});

  final List<String> leftFiles;
}
