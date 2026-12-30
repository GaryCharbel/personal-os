import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'archive_purge_repository.dart';
import 'event_repository.dart';
import 'note_repository.dart';
import 'reminder_repository.dart';
import 'task_repository.dart';

/// What Inbox items became (a task, note, reminder or event): how each is
/// now, and taking one away again when organising it is undone.
class InboxResults {
  InboxResults(
    this._db, {
    required TaskRepository tasks,
    required NoteRepository notes,
    required ReminderRepository reminders,
    required EventRepository events,
    required ArchivePurgeRepository archive,
  }) : _archive = archive,
       _tasks = tasks,
       _notes = notes,
       _reminders = reminders,
       _events = events;

  final AppDatabase _db;
  final ArchivePurgeRepository _archive;
  final TaskRepository _tasks;
  final NoteRepository _notes;
  final ReminderRepository _reminders;
  final EventRepository _events;

  Future<int> _files(EntityType type, String id) async =>
      (await (_db.select(_db.attachments)..where(
                (a) => a.ownerType.equalsValue(type) & a.ownerId.equals(id),
              ))
              .get())
          .length;

  /// A summary of [type] [id] as it is now: two summaries are equal when
  /// nothing about it changed in between (its text, time, tags, files,
  /// reminders, being deleted). '' when it's gone.
  Future<String> state(EntityType type, String id) async {
    switch (type) {
      case EntityType.task:
        return _tasks.fingerprint(id);
      case EntityType.note:
        final n = await (_db.select(
          _db.notes,
        )..where((x) => x.id.equals(id))).getSingleOrNull();
        if (n == null) return '';
        final tags = [
          for (final t in await (_db.select(
            _db.noteTags,
          )..where((x) => x.noteId.equals(id))).get())
            t.tagId,
        ]..sort();
        return [
          n.updatedAt.toIso8601String(),
          '${n.deletedAt}',
          n.title,
          n.body,
          '${n.pinned}/${n.taskId}/${n.projectId}',
          ...tags,
          'files:${await _files(type, id)}',
        ].join('|');
      case EntityType.reminder:
        final r = await _reminders.getReminder(id);
        if (r == null) return '';
        return [
          r.updatedAt.toIso8601String(),
          '${r.deletedAt}',
          r.status.name,
          r.remindAt.toIso8601String(),
          '${r.snoozedUntil}/${r.lastFiredAt}',
        ].join('|');
      case EntityType.event:
        final e = await _events.getEvent(id);
        if (e == null) return '';
        final reminders = await (_db.select(
          _db.reminders,
        )..where((r) => r.eventId.equals(id))).get();
        return [
          e.updatedAt.toIso8601String(),
          '${e.deletedAt}',
          for (final r in reminders) '${r.id}/${r.updatedAt.toIso8601String()}',
          'files:${await _files(type, id)}',
        ].join('|');
      // (never the result of organising an Inbox item)
      case EntityType.project ||
          EntityType.habit ||
          EntityType.inbox ||
          EntityType.finance:
        return '';
    }
  }

  /// Takes [type] [id] away: deletes it (to the Archive; its reminders
  /// and queued notifications go with it), and when it's as it was made
  /// ([madeState], see [state]) deletes it for good from there, through the
  /// Archive's own delete forever (with its reminders' history too), so
  /// the Archive holds no copy that could come back as a duplicate. One
  /// changed since stays in the Archive. In one transaction.
  Future<void> remove(EntityType type, String id, {String? madeState}) =>
      _db.transaction(() async {
        final untouched =
            madeState != null &&
            madeState.isNotEmpty &&
            await state(type, id) == madeState;
        switch (type) {
          case EntityType.task:
            await _tasks.softDelete([id]);
          case EntityType.note:
            await _notes.softDelete(id);
          case EntityType.reminder:
            await _reminders.softDelete(id);
          case EntityType.event:
            await _events.softDelete(id);
          case EntityType.project ||
              EntityType.habit ||
              EntityType.inbox ||
              EntityType.finance:
            throw StateError('an Inbox item never becomes a ${type.code}');
        }
        // (an untouched one has no files, so none are left to remove after
        // this transaction)
        if (untouched) await _archive.purge(type, id);
      });
}
