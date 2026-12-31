import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

/// Approved time blocks: calendar events made in one go from today's
/// planned tasks, and their Undo, which removes only the untouched ones
/// for good.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late EventRepository events;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    final reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders),
    );
    projects = ProjectRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
  });
  tearDown(() => db.close());

  // A fixed day, never the real date.
  final day = DateTime(2026, 3, 31);
  DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 31, h, m);
  final window = (from: day, to: DateTime(2026, 4, 1));

  EventsCompanion block(String taskId, String title, DateTime start, int min) =>
      EventsCompanion(
        title: Value(title),
        taskId: Value(taskId),
        startAt: Value(start),
        endAt: Value(start.add(Duration(minutes: min))),
      );

  Future<List<Event>> all() => db.select(db.events).get();

  Future<List<ActivityLog>> eventHistory() => (db.select(
    db.activityLogs,
  )..where((a) => a.entityType.equalsValue(EntityType.event))).get();

  group('createBlocks', () {
    test('one event per block, linked to its task, side and project, with '
        'no reminder and not all-day', () async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final draft = await tasks.create(
        title: 'Draft the timeline',
        environment: LifeEnvironment.work,
        projectId: project,
      );
      final plants = await tasks.create(
        title: 'Water the plants',
        environment: LifeEnvironment.personal,
      );

      final made = await events.createBlocks([
        block(draft, 'Draft the timeline', at(9), 90),
        block(plants, 'Water the plants', at(11), 30),
      ]);

      expect(made, hasLength(2));
      final saved = await all();
      expect(saved, hasLength(2));
      final a = saved.firstWhere((e) => e.taskId == draft);
      expect(a.title, 'Draft the timeline');
      expect(a.environment, LifeEnvironment.work);
      expect(a.projectId, project);
      expect(a.startAt, at(9));
      expect(a.endAt, at(10, 30));
      expect(a.reminderMinutesBefore, isNull);
      expect(a.allDay, isFalse);
      expect(a.recurrence, isNull);
      expect(a.category, EventRepository.timeBlockCategory);
      final b = saved.firstWhere((e) => e.taskId == plants);
      expect(b.environment, LifeEnvironment.personal);
      expect(b.projectId, isNull);
      // No reminder rows and nothing queued.
      expect(await db.select(db.reminders).get(), isEmpty);
      expect(await db.select(db.notificationQueue).get(), isEmpty);
      // Each one is in its history, like an event made by hand.
      expect(await eventHistory(), hasLength(2));
    });

    test('a failure part-way writes nothing', () async {
      final a = await tasks.create(
        title: 'First',
        environment: LifeEnvironment.work,
      );
      final b = await tasks.create(
        title: 'Second',
        environment: LifeEnvironment.work,
      );
      final broken = EventsCompanion(
        title: const Value('Second'),
        taskId: Value(b),
        startAt: Value(at(11)),
        endAt: Value(at(10)), // ends before it starts
      );
      await expectLater(
        events.createBlocks([block(a, 'First', at(9), 30), broken]),
        throwsArgumentError,
      );
      expect(await all(), isEmpty);
      expect(await eventHistory(), isEmpty);
    });

    test('a task that is gone or deleted gets no block', () async {
      final kept = await tasks.create(
        title: 'Kept',
        environment: LifeEnvironment.work,
      );
      final deleted = await tasks.create(
        title: 'Deleted',
        environment: LifeEnvironment.work,
      );
      await tasks.softDelete([deleted]);
      final skipped = <String, BlockSkip>{};
      final made = await events.createBlocks([
        block(kept, 'Kept', at(9), 30),
        block(deleted, 'Deleted', at(10), 30),
        block('no-such-task', 'Gone', at(11), 30),
      ], onSkipped: (id, why) => skipped[id] = why);
      expect(made.map((e) => e.taskId), [kept]);
      // Each block left out is reported, with why.
      expect(skipped, {
        deleted: BlockSkip.taskGone,
        'no-such-task': BlockSkip.taskGone,
      });
      expect(await all(), hasLength(1));
    });

    test('approving twice adds nothing more: a task with an event in the '
        'window is skipped', () async {
      final t = await tasks.create(
        title: 'Draft the timeline',
        environment: LifeEnvironment.work,
      );
      final first = await events.createBlocks([
        block(t, 'Draft the timeline', at(9), 60),
      ], skipLinkedIn: window);
      final second = await events.createBlocks([
        block(t, 'Draft the timeline', at(13), 60),
      ], skipLinkedIn: window);
      expect(first, hasLength(1));
      expect(second, isEmpty);
      expect(await all(), hasLength(1));
    });

    test('an event made by hand for the task that day counts too; one on '
        'another day or deleted does not', () async {
      final t = await tasks.create(
        title: 'Draft the timeline',
        environment: LifeEnvironment.work,
      );
      final other = await tasks.create(
        title: 'Other',
        environment: LifeEnvironment.work,
      );
      final deleted = await tasks.create(
        title: 'Deleted one',
        environment: LifeEnvironment.work,
      );
      await events.create(
        title: 'By hand',
        environment: LifeEnvironment.work,
        startAt: at(16),
        endAt: at(17),
        taskId: t,
      );
      await events.create(
        title: 'Tomorrow',
        environment: LifeEnvironment.work,
        startAt: DateTime(2026, 4, 1, 9),
        endAt: DateTime(2026, 4, 1, 10),
        taskId: other,
      );
      final gone = await events.create(
        title: 'Deleted',
        environment: LifeEnvironment.work,
        startAt: at(9),
        endAt: at(10),
        taskId: deleted,
      );
      await events.softDelete(gone);
      final made = await events.createBlocks([
        block(t, 'Draft the timeline', at(9), 60),
        block(other, 'Other', at(10), 30),
        block(deleted, 'Deleted one', at(11), 30),
      ], skipLinkedIn: window);
      expect(made.map((e) => e.taskId), unorderedEquals([other, deleted]));
    });

    group('an event on another day', () {
      Future<String> task() => tasks.create(
        title: 'Carried over',
        environment: LifeEnvironment.work,
      );

      Future<List<Event>> approve(String t) => events.createBlocks([
        block(t, 'Carried over', at(9), 60),
      ], skipLinkedIn: window);

      test(
        'yesterday’s block for the same task does not stop today’s',
        () async {
          final t = await task();
          await events.create(
            title: 'Carried over',
            environment: LifeEnvironment.work,
            startAt: DateTime(2026, 3, 30, 9),
            endAt: DateTime(2026, 3, 30, 10),
            taskId: t,
          );
          expect(await approve(t), hasLength(1));
        },
      );

      test('an event last month does not either', () async {
        final t = await task();
        await events.create(
          title: 'Carried over',
          environment: LifeEnvironment.work,
          startAt: DateTime(2026, 2, 27, 14),
          endAt: DateTime(2026, 2, 27, 15),
          taskId: t,
        );
        expect(await approve(t), hasLength(1));
      });

      test('a repeating series with an occurrence today stops it', () async {
        final t = await task();
        final skipped = <String, BlockSkip>{};
        await events.create(
          title: 'Daily check-in',
          environment: LifeEnvironment.work,
          startAt: DateTime(2026, 3, 2, 16),
          endAt: DateTime(2026, 3, 2, 16, 30),
          recurrence: RecurrenceRule.daily,
          taskId: t,
        );
        final made = await events.createBlocks(
          [block(t, 'Carried over', at(9), 60)],
          skipLinkedIn: window,
          onSkipped: (id, why) => skipped[id] = why,
        );
        expect(made, isEmpty);
        expect(skipped, {t: BlockSkip.alreadyOnCalendar});
      });

      test('a repeating series with no occurrence today does not', () async {
        final t = await task();
        await events.create(
          title: 'Weekly on Mondays',
          environment: LifeEnvironment.work,
          // Monday 2 March: every Monday, and the 31st is a Tuesday.
          startAt: DateTime(2026, 3, 2, 16),
          endAt: DateTime(2026, 3, 2, 17),
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
          ),
          taskId: t,
        );
        expect(await approve(t), hasLength(1));
      });
    });

    test('a title longer than an event allows is cut to fit', () async {
      final long = List.filled(60, 'website ').join();
      final t = await tasks.create(
        title: long,
        environment: LifeEnvironment.work,
      );
      final made = await events.createBlocks([block(t, long, at(9), 30)]);
      expect(made.single.title.length, lessThanOrEqualTo(300));
      expect(long.trim().startsWith(made.single.title), isTrue);
    });

    test('an approved block follows its task to the other side', () async {
      final t = await tasks.create(
        title: 'Draft the timeline',
        environment: LifeEnvironment.work,
      );
      final made = await events.createBlocks([
        block(t, 'Draft the timeline', at(9), 60),
      ]);
      await tasks.moveToEnvironment([t], LifeEnvironment.personal);
      final e = await events.getEvent(made.single.id);
      expect(e!.environment, LifeEnvironment.personal);
      expect(e.taskId, t);
    });
  });

  group('purgeBlocks (Undo)', () {
    test('removes the untouched blocks for good, with their history: none '
        'is left in the Archive', () async {
      final a = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
      );
      final b = await tasks.create(
        title: 'B',
        environment: LifeEnvironment.work,
      );
      final made = await events.createBlocks([
        block(a, 'A', at(9), 30),
        block(b, 'B', at(10), 30),
      ]);
      final kept = await events.purgeBlocks(made);
      expect(kept, 0);
      expect(await all(), isEmpty);
      expect(await events.watchDeleted().first, isEmpty);
      expect(await eventHistory(), isEmpty);
    });

    test('keeps a block edited, moved or deleted since, and removes the '
        'rest', () async {
      final ids = [
        for (final n in ['A', 'B', 'C', 'D'])
          await tasks.create(title: n, environment: LifeEnvironment.work),
      ];
      final made = await events.createBlocks([
        for (final (i, id) in ids.indexed) block(id, 'T$i', at(9 + i), 30),
      ]);
      final edited = made[0].id, moved = made[1].id, deleted = made[2].id;
      await events.update(
        edited,
        const EventsCompanion(title: Value('Renamed by hand')),
      );
      await events.reschedule(moved, at(15));
      await events.softDelete(deleted);

      final kept = await events.purgeBlocks(made);

      expect(kept, 3);
      final left = {for (final e in await all()) e.id};
      expect(left, {edited, moved, deleted});
      // The untouched one is gone with its history; the others keep theirs.
      final history = await eventHistory();
      expect(history.where((h) => h.entityId == made[3].id), isEmpty);
      expect(history.where((h) => h.entityId == edited), isNotEmpty);
    });

    test('a block already gone is neither kept nor an error', () async {
      final a = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
      );
      final made = await events.createBlocks([block(a, 'A', at(9), 30)]);
      await events.purge(made.single.id);
      expect(await events.purgeBlocks(made), 0);
    });
  });
}
