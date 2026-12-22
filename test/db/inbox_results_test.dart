import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/inbox_results.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late InboxRepository inbox;
  late TaskRepository tasks;
  late NoteRepository notes;
  late ReminderRepository reminders;
  late EventRepository events;
  late InboxResults results;
  late Directory store;

  setUp(() async {
    db = newTestDatabase();
    store = await Directory.systemTemp.createTemp('pos_inbox_results');
    inbox = InboxRepository(db);
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders),
    );
    notes = NoteRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
    results = InboxResults(
      db,
      tasks: tasks,
      notes: notes,
      reminders: reminders,
      events: events,
      archive: ArchivePurgeRepository(
        db,
        AttachmentRepository(db, () async => store),
        reminders: reminders,
      ),
    );
  });
  tearDown(() async {
    await db.close();
    await store.delete(recursive: true);
  });

  Future<Task?> taskRow(String id) =>
      (db.select(db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Organises a new item into what [create] makes; its id and the state it
  /// was made in.
  Future<({String item, String made, String state})> organise(
    EntityType type,
    Future<String> Function() create,
  ) async {
    final item = await inbox.add('Plan the offsite');
    final made = (await inbox.organise(item, type, create))!;
    return (item: item, made: made, state: await results.state(type, made));
  }

  Future<bool> undo(String item, String state) => inbox.unorganise(
    item,
    (type, id) => results.remove(type, id, madeState: state),
  );

  Future<int> activityFor(String id) async => (await (db.select(
    db.activityLogs,
  )..where((a) => a.entityId.equals(id))).get()).length;

  test('undo of an untouched task removes it for good: nothing left to '
      'restore as a copy', () async {
    final o = await organise(
      EntityType.task,
      () => tasks.create(title: 'Plan', environment: LifeEnvironment.work),
    );
    expect(await undo(o.item, o.state), isTrue);
    expect(await tasks.getTask(o.made), isNull);
    expect(await activityFor(o.made), 0);
    expect((await inbox.getItem(o.item))!.processedAt, isNull);
  });

  test('undo of a note changed since it was made only deletes it (it '
      'stays in the Archive)', () async {
    final o = await organise(
      EntityType.note,
      () => notes.create(environment: LifeEnvironment.work, title: 'Plan'),
    );
    await notes.edit(o.made, title: 'Plan, with the venue', body: 'More');
    expect(await undo(o.item, o.state), isTrue);
    final n = await (db.select(
      db.notes,
    )..where((x) => x.id.equals(o.made))).getSingleOrNull();
    expect(n, isNotNull);
    expect(n!.deletedAt, isNotNull);
  });

  test('a note given a tag since counts as changed', () async {
    final o = await organise(
      EntityType.note,
      () => notes.create(environment: LifeEnvironment.work, title: 'Plan'),
    );
    await notes.edit(o.made, title: 'Plan', body: '', tags: ['venue']);
    expect(await results.state(EntityType.note, o.made), isNot(o.state));
  });

  test('undo of an untouched reminder removes it and its queued '
      'notification', () async {
    final o = await organise(
      EntityType.reminder,
      () => reminders.create(
        title: 'Call Alex Doe',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    Future<int> queued() async => (await (db.select(
      db.notificationQueue,
    )..where((q) => q.reminderId.equals(o.made))).get()).length;
    expect(await queued(), 1);
    expect(await undo(o.item, o.state), isTrue);
    expect(await queued(), 0);
    expect(await reminders.getReminder(o.made), isNull);
  });

  test(
    'undo of a changed reminder deletes it and cancels its notification',
    () async {
      final o = await organise(
        EntityType.reminder,
        () => reminders.create(
          title: 'Call Alex Doe',
          environment: LifeEnvironment.personal,
          remindAt: DateTime.now().add(const Duration(days: 1)),
        ),
      );
      await reminders.edit(
        o.made,
        title: 'Call Alex Doe back',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().add(const Duration(days: 2)),
        recurrence: null,
        notes: '',
      );
      expect(await undo(o.item, o.state), isTrue);
      final pending =
          await (db.select(db.notificationQueue)..where(
                (q) =>
                    q.reminderId.equals(o.made) &
                    q.status.equalsValue(QueueStatus.pending),
              ))
              .get();
      expect(pending, isEmpty);
      expect((await reminders.getReminder(o.made))!.deletedAt, isNotNull);
    },
  );

  test('undo of an untouched event with a reminder removes both', () async {
    final start = DateTime.now().add(const Duration(days: 2));
    final o = await organise(
      EntityType.event,
      () => events.create(
        title: 'Lunch with Alex Doe',
        environment: LifeEnvironment.personal,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        reminderMinutesBefore: 15,
      ),
    );
    expect(await undo(o.item, o.state), isTrue);
    expect(await events.getEvent(o.made), isNull);
    final left = await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(o.made))).get();
    expect(left, isEmpty);
  });

  test('two organises of one item at once make one thing', () async {
    final item = await inbox.add('Plan the offsite');
    final made = await Future.wait([
      for (var i = 0; i < 2; i++)
        inbox.organise(
          item,
          EntityType.note,
          () => notes.create(environment: LifeEnvironment.work, title: 'P$i'),
        ),
    ]);
    expect(made.whereType<String>(), hasLength(1));
    final live = await (db.select(
      db.notes,
    )..where((n) => n.deletedAt.isNull())).get();
    expect(live, hasLength(1));
  });

  group('a task changed after it was made is kept (in the Archive)', () {
    Future<({String item, String made, String state})> plan() => organise(
      EntityType.task,
      () => tasks.create(title: 'Plan', environment: LifeEnvironment.work),
    );

    Future<void> keptInArchive(String item, String state, String made) async {
      expect(await undo(item, state), isTrue);
      final t = await taskRow(made);
      expect(t, isNotNull);
      expect(t!.deletedAt, isNotNull);
    }

    test('a subtask added', () async {
      final o = await plan();
      await tasks.addSubtask(o.made, 'Book the room');
      await keptInArchive(o.item, o.state, o.made);
    });

    test('a dependency added', () async {
      final o = await plan();
      final other = await tasks.create(
        title: 'Budget',
        environment: LifeEnvironment.work,
      );
      await tasks.addDependency(o.made, other);
      await keptInArchive(o.item, o.state, o.made);
    });

    test('a note linked to it', () async {
      final o = await plan();
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue ideas',
        taskId: o.made,
      );
      await keptInArchive(o.item, o.state, o.made);
    });

    test('an event linked to it', () async {
      final o = await plan();
      final start = DateTime.now().add(const Duration(days: 3));
      await events.create(
        title: 'Walk the venue',
        environment: LifeEnvironment.work,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        taskId: o.made,
      );
      await keptInArchive(o.item, o.state, o.made);
    });

    test('untouched: gone, not in the Archive either', () async {
      final o = await plan();
      expect(await undo(o.item, o.state), isTrue);
      expect(await taskRow(o.made), isNull);
    });
  });

  test(
    'undo of an untouched event leaves no history for its reminder',
    () async {
      final start = DateTime.now().add(const Duration(days: 2));
      final o = await organise(
        EntityType.event,
        () => events.create(
          title: 'Lunch with Alex Doe',
          environment: LifeEnvironment.personal,
          startAt: start,
          endAt: start.add(const Duration(hours: 1)),
          reminderMinutesBefore: 15,
        ),
      );
      final reminderIds = [
        for (final r in await (db.select(
          db.reminders,
        )..where((r) => r.eventId.equals(o.made))).get())
          r.id,
      ];
      expect(reminderIds, isNotEmpty);
      expect(await undo(o.item, o.state), isTrue);
      for (final id in [o.made, ...reminderIds]) {
        expect(await activityFor(id), 0, reason: id);
      }
    },
  );
}
