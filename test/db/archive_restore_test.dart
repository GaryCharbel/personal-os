import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

/// What the Archive page relies on: every restore says whether something
/// came back, and every deleted list is newest-deleted first.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late EventRepository events;
  late ReminderRepository reminders;
  late NoteRepository notes;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
    notes = NoteRepository(db, activity);
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  final start = DateTime(2030, 3, 4, 10);

  Future<String> task(String title) =>
      tasks.create(title: title, environment: work);
  Future<String> project(String name) =>
      projects.create(name: name, environment: work);
  Future<String> event(String title) => events.create(
    title: title,
    environment: work,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
  );
  Future<String> reminder(String title, {DateTime? at}) =>
      reminders.create(title: title, environment: work, remindAt: at ?? start);
  Future<String> note(String title) =>
      notes.create(environment: work, title: title);

  group('restore says whether it came back', () {
    test('a task', () async {
      final id = await task('Send the invoice');
      expect(await tasks.restore([id]), isFalse, reason: 'never deleted');
      await tasks.softDelete([id]);
      expect(await tasks.restore([id]), isTrue);
      expect((await tasks.getTask(id))!.deletedAt, isNull);
      expect(await tasks.restore([id]), isFalse, reason: 'already back');
      await tasks.softDelete([id]);
      await tasks.purge([id]);
      expect(await tasks.restore([id]), isFalse, reason: 'deleted for good');
    });

    test('a project', () async {
      final id = await project('Website relaunch');
      expect(await projects.restore(id), isFalse);
      await projects.softDelete(id);
      expect(await projects.restore(id), isTrue);
      expect((await projects.getProject(id))!.deletedAt, isNull);
      expect(await projects.restore(id), isFalse);
      await projects.softDelete(id);
      await projects.purge(id);
      expect(await projects.restore(id), isFalse);
    });

    test('an event', () async {
      final id = await event('Design review');
      expect(await events.restore(id), isFalse);
      await events.softDelete(id);
      expect(await events.restore(id), isTrue);
      expect((await events.getEvent(id))!.deletedAt, isNull);
      expect(await events.restore(id), isFalse);
      await events.softDelete(id);
      await events.purge(id);
      expect(await events.restore(id), isFalse);
    });

    test('a reminder', () async {
      final id = await reminder('Call the bank');
      expect(await reminders.restore(id), isFalse);
      await reminders.softDelete(id);
      expect(await reminders.restore(id), isTrue);
      expect((await reminders.getReminder(id))!.deletedAt, isNull);
      expect(await reminders.restore(id), isFalse);
      await reminders.softDelete(id);
      await reminders.purge(id);
      expect(await reminders.restore(id), isFalse);
    });

    test('a note', () async {
      final id = await note('Ideas');
      expect(await notes.restore(id), isFalse);
      await notes.softDelete(id);
      expect(await notes.restore(id), isTrue);
      expect((await notes.getNote(id))!.deletedAt, isNull);
      expect(await notes.restore(id), isFalse);
      await notes.softDelete(id);
      await notes.purge(id);
      expect(await notes.restore(id), isFalse);
    });
  });

  group('a restored reminder', () {
    final now = DateTime(2030, 3, 4, 12);

    Future<List<QueuedNotification>> pending(String id) =>
        (db.select(db.notificationQueue)..where(
              (q) =>
                  q.reminderId.equals(id) &
                  q.status.equalsValue(QueueStatus.pending),
            ))
            .get();

    test('whose one-time moment passed does not notify', () async {
      final id = await reminder('Call the bank', at: DateTime(2030, 3, 4, 9));
      await reminders.softDelete(id);
      expect(await reminders.restore(id, now: now), isTrue);
      final r = (await reminders.getReminder(id))!;
      expect(r.status, ReminderStatus.active);
      expect(ReminderRepository.nextFireTime(r), isNull);
      expect(await pending(id), isEmpty);
    });

    test('still ahead is armed again', () async {
      final at = DateTime(2030, 3, 4, 15);
      final id = await reminder('Call the bank', at: at);
      await reminders.softDelete(id);
      expect(await pending(id), isEmpty);
      expect(await reminders.restore(id, now: now), isTrue);
      expect((await pending(id)).single.fireAt.isAtSameMomentAs(at), isTrue);
    });
  });

  group('watchDeleted is newest-deleted first', () {
    /// Stamps [table]'s row [id] as deleted at [at] (deletes made in one
    /// second would tie).
    Future<void> deletedAt(String table, String id, DateTime at) =>
        db.customUpdate(
          'UPDATE $table SET deleted_at = ? WHERE id = ?',
          variables: [Variable.withDateTime(at), Variable.withString(id)],
        );

    final early = DateTime(2030, 1, 1, 9);
    final middle = DateTime(2030, 1, 5, 9);
    final late = DateTime(2030, 2, 1, 9);

    Future<void> check(
      String table,
      Future<String> Function(String) make,
      Stream<List<Object>> Function() watch,
      String Function(Object) idOf,
    ) async {
      final a = await make('A'), b = await make('B'), c = await make('C');
      await deletedAt(table, a, middle);
      await deletedAt(table, b, early);
      await deletedAt(table, c, late);
      final ids = (await watch().first).map(idOf).toList();
      expect(ids, [c, a, b]);
    }

    test('tasks', () async {
      await check('tasks', task, tasks.watchDeleted, (t) => (t as Task).id);
    });
    test('projects', () async {
      await check(
        'projects',
        project,
        projects.watchDeleted,
        (p) => (p as Project).id,
      );
    });
    test('events', () async {
      await check('events', event, events.watchDeleted, (e) => (e as Event).id);
    });
    test('reminders', () async {
      await check(
        'reminders',
        reminder,
        reminders.watchDeleted,
        (r) => (r as Reminder).id,
      );
    });
    test('notes', () async {
      await check('notes', note, notes.watchDeleted, (n) => (n as Note).id);
    });
  });
}
