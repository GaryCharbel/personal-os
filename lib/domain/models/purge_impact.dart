import 'enums.dart';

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

  /// A habit's logged days (each day it was ticked).
  habitLog,

  /// A project's tasks that are deleted too (in the Archive): they stay
  /// there, without the project.
  deletedTask,

  /// A repeating event's dates left out of its series (deleted, or changed
  /// on their own: a changed one is a separate event, which stays). Counted
  /// among what stays, as the two can't be told apart.
  skippedOccurrence,

  /// A project's tasks that aren't deleted.
  liveTask,
  note,
  event,
  focusSession,

  /// A note's own task and project.
  ownTask,
  ownProject,

  /// Emptying the Archive: archived tasks shown on the page. They aren't
  /// deleted, so they stay.
  archivedTask,

  /// Emptying one side (Work or Personal): reminders of its tasks that are
  /// on the other side (a moved task's). They stay, without their task.
  otherSideReminder,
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

bool _sameMap<K>(Map<K, int> a, Map<K, int> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// What emptying the Archive (or one view of it) deletes for good: how many
/// archived items of each kind ([items]), what goes with them ([goes]) and
/// what stays without its link to them ([kept]), counted over all of them
/// at once (a reminder that goes with its task is counted once). Only
/// counts above zero are in the maps. [keys] names every item
/// (`task:<id>`), so a swap (one restored, another deleted) shows as a
/// change even when the totals match. Pure.
class EmptyImpact {
  const EmptyImpact({
    this.items = const {},
    this.goes = const {},
    this.kept = const {},
    this.repeating = 0,
    this.keys = const {},
    this.noSide = 0,
  });

  final Map<EntityType, int> items;
  final Map<PurgePart, int> goes;
  final Map<PurgePart, int> kept;

  /// Repeating events among them: each one's whole series goes.
  final int repeating;
  final Set<String> keys;

  /// In a Work or Personal view: how many of the Inbox items have no side.
  /// They show in both views and go, so the question says so.
  final int noSide;

  /// How many archived items go.
  int get total => items.values.fold(0, (a, b) => a + b);

  bool get isEmpty => total == 0;

  @override
  bool operator ==(Object other) =>
      other is EmptyImpact &&
      other.repeating == repeating &&
      other.noSide == noSide &&
      _sameMap(other.items, items) &&
      _sameMap(other.goes, goes) &&
      _sameMap(other.kept, kept) &&
      other.keys.length == keys.length &&
      other.keys.containsAll(keys);

  @override
  int get hashCode => Object.hash(
    repeating,
    noSide,
    Object.hashAllUnordered(
      items.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      goes.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      kept.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(keys),
  );

  @override
  String toString() =>
      'EmptyImpact(items: $items, goes: $goes, kept: $kept, '
      'repeating: $repeating, noSide: $noSide)';
}

/// Why an attachment file was left on disk by a purge.
enum LeftFileReason {
  /// It couldn't be removed (open in another app, say).
  inUse,

  /// Its record points outside Personal OS's attachments folder (an old
  /// record): such files are never touched.
  outsideFolder,

  /// The attachments folder couldn't be opened, so nothing was removed;
  /// [LeftFile.path] is then relative to that folder.
  noFolder,
}

/// An attachment file a purge left on disk, and why.
class LeftFile {
  const LeftFile(this.path, this.reason, {this.error});

  final String path;
  final LeftFileReason reason;

  /// What went wrong opening the attachments folder ([LeftFileReason.noFolder]).
  final String? error;

  @override
  bool operator ==(Object other) =>
      other is LeftFile && other.path == path && other.reason == reason;

  @override
  int get hashCode => Object.hash(path, reason);

  @override
  String toString() => 'LeftFile($path, ${reason.name})';
}

/// What a purge did. [changed]: what goes with the item was no longer what
/// the person was shown, so nothing was deleted. Otherwise the database
/// part is done and [leftFiles] are the attachment files it left on disk.
class PurgeOutcome {
  const PurgeOutcome({this.leftFiles = const []}) : changed = false;

  const PurgeOutcome.changed() : leftFiles = const [], changed = true;

  final List<LeftFile> leftFiles;
  final bool changed;
}
