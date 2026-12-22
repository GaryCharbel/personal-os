import 'package:drift/drift.dart';

import '../db/app_database.dart';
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
  }) : _tasks = tasks,
       _notes = notes,
       _reminders = reminders,
       _events = events;

  final AppDatabase _db;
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
      case EntityType.project || EntityType.habit:
        return '';
    }
  }

  /// Takes [type] [id] away: deletes it (its reminders and queued
  /// notifications go with it), and when it's as it was made
  /// ([madeState], see [state]) removes it for good, with its history, so
  /// the Archive holds no copy that could come back as a duplicate. One
  /// changed since is kept in the Archive. In one transaction.
  Future<void> remove(EntityType type, String id, {String? madeState}) =>
      _db.transaction(() async {
        final untouched =
            madeState != null &&
            madeState.isNotEmpty &&
            await state(type, id) == madeState;
        switch (type) {
          case EntityType.task:
            await _tasks.softDelete([id]);
            if (untouched) await _tasks.purge([id]);
          case EntityType.note:
            await _notes.softDelete(id);
            if (untouched) await _notes.purge(id);
          case EntityType.reminder:
            await _reminders.softDelete(id);
            if (untouched) await _reminders.purge(id);
          case EntityType.event:
            await _events.softDelete(id);
            if (untouched) await _events.purge(id);
          case EntityType.project || EntityType.habit:
            throw StateError('an Inbox item never becomes a ${type.code}');
        }
        if (untouched) {
          await (_db.delete(_db.activityLogs)..where(
                (a) => a.entityType.equalsValue(type) & a.entityId.equals(id),
              ))
              .go();
        }
      });
}
