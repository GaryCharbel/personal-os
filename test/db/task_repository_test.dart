import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/gap_zone.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late TagRepository tags;

  setUp(() {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
    tags = TagRepository(db);
  });
  tearDown(() => db.close());

  test('create + query by environment and status', () async {
    await tasks.create(title: 'Ship Acme', environment: LifeEnvironment.work);
    await tasks.create(title: 'Gym', environment: LifeEnvironment.personal);
    final work = await tasks.fetch(
      const TaskQuery(environment: LifeEnvironment.work),
    );
    expect(work.map((t) => t.title), ['Ship Acme']);
    final all = await tasks.fetch(const TaskQuery());
    expect(all, hasLength(2));
  });

  test(
    'completing sets completedAt; reopening clears it and logs activity',
    () async {
      final id = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
      );
      await tasks.setStatus(id, TaskStatus.completed);
      expect((await tasks.getTask(id))!.completedAt, isNotNull);
      await tasks.setStatus(id, TaskStatus.todo);
      expect((await tasks.getTask(id))!.completedAt, isNull);
      final log = await db.select(db.activityLogs).get();
      expect(
        log.map((l) => l.action),
        containsAll(['created', 'completed', 'reopened']),
      );
    },
  );

  test(
    'completing a recurring task spawns the next occurrence with its checklist',
    () async {
      final due = DateTime.now().add(const Duration(hours: 2));
      final id = await tasks.create(
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        dueAt: due,
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      await tasks.addSubtask(id, 'Balcony');
      final spawned = await tasks.setStatus(id, TaskStatus.completed);
      expect(spawned, isNotNull);
      final next = (await tasks.getTask(spawned!))!;
      expect(next.status, TaskStatus.todo);
      expect(
        next.dueAt!.toLocal(),
        due
            .add(const Duration(days: 1))
            .copyWith(second: due.second, millisecond: 0, microsecond: 0),
      );
      expect(next.recurrenceParentId, id);
      final subtasks = await tasks.watchSubtasks(spawned).first;
      expect(subtasks.single.title, 'Balcony');
      expect(subtasks.single.isDone, isFalse);
    },
  );

  test(
    'completing an overdue daily task schedules the next one in the future',
    () async {
      final overdue = DateTime.now().subtract(const Duration(days: 5));
      final id = await tasks.create(
        title: 'Journal',
        environment: LifeEnvironment.personal,
        dueAt: DateTime(overdue.year, overdue.month, overdue.day),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final spawned = await tasks.setStatus(id, TaskStatus.completed);
      final next = (await tasks.getTask(spawned!))!;
      expect(next.dueAt!.toLocal().isAfter(DateTime.now()), isTrue);
    },
  );

  test(
    'soft delete hides, restore brings back, delete forever removes',
    () async {
      final id = await tasks.create(
        title: 'X',
        environment: LifeEnvironment.work,
      );
      await tasks.softDelete([id]);
      expect(await tasks.fetch(const TaskQuery()), isEmpty);
      expect(await tasks.watchDeleted().first, hasLength(1));
      await tasks.restore([id]);
      expect(await tasks.fetch(const TaskQuery()), hasLength(1));
      await tasks.softDelete([id]);
      await ArchivePurgeRepository(
        db,
        AttachmentRepository(db, () async => Directory.systemTemp),
      ).purge(EntityType.task, id);
      expect(await tasks.getTask(id), isNull);
    },
  );

  test('archived tasks are excluded unless requested', () async {
    final id = await tasks.create(
      title: 'Old',
      environment: LifeEnvironment.work,
    );
    await tasks.archive([id]);
    expect(await tasks.fetch(const TaskQuery()), isEmpty);
    expect(
      await tasks.fetch(const TaskQuery(includeArchived: true)),
      hasLength(1),
    );
  });

  test(
    'moving to another environment drops project, category and foreign tags',
    () async {
      final workTag = await tags.getOrCreate('sales', LifeEnvironment.work);
      final id = await tasks.create(
        title: 'Call client',
        environment: LifeEnvironment.work,
        category: 'Sales',
        tagIds: [workTag.id],
      );
      await tasks.moveToEnvironment([id], LifeEnvironment.personal);
      final t = (await tasks.getTask(id))!;
      expect(t.environment, LifeEnvironment.personal);
      expect(t.category, isNull);
      expect(await tasks.watchTaskTags(id).first, isEmpty);
    },
  );

  test('dependencies reject self-links and cycles', () async {
    final a = await tasks.create(title: 'A', environment: LifeEnvironment.work);
    final b = await tasks.create(title: 'B', environment: LifeEnvironment.work);
    final c = await tasks.create(title: 'C', environment: LifeEnvironment.work);
    await tasks.addDependency(a, b);
    await tasks.addDependency(b, c);
    expect(() => tasks.addDependency(a, a), throwsArgumentError);
    expect(() => tasks.addDependency(c, a), throwsArgumentError);
    expect((await tasks.watchDependencies(a).first).single.id, b);
  });

  test('duplicate copies subtasks and tags', () async {
    final tag = await tags.getOrCreate('deep-work', LifeEnvironment.work);
    final id = await tasks.create(
      title: 'Plan',
      environment: LifeEnvironment.work,
      tagIds: [tag.id],
    );
    await tasks.addSubtask(id, 'Outline');
    final copy = await tasks.duplicate(id);
    expect((await tasks.getTask(copy))!.title, 'Plan (copy)');
    expect(await tasks.watchSubtasks(copy).first, hasLength(1));
    expect((await tasks.watchTaskTags(copy).first).single.name, 'deep-work');
  });

  test('tags are added and removed one at a time', () async {
    final id = await tasks.create(
      title: 'Tagged',
      environment: LifeEnvironment.work,
    );
    final a = await tags.getOrCreate('alpha', LifeEnvironment.work);
    final b = await tags.getOrCreate('beta', LifeEnvironment.work);
    // Two adds that don't know about each other keep both tags.
    await Future.wait([tasks.addTag(id, a.id), tasks.addTag(id, b.id)]);
    await tasks.addTag(id, a.id); // adding twice is harmless
    Future<List<String>> names() async =>
        (await tasks.watchTaskTags(id).first).map((t) => t.name).toList()
          ..sort();
    expect(await names(), ['alpha', 'beta']);
    await tasks.removeTag(id, a.id);
    expect(await names(), ['beta']);
  });

  group('archive', () {
    test('unarchiving a finished task brings it back finished', () async {
      final id = await tasks.create(
        title: 'Report',
        environment: LifeEnvironment.work,
      );
      await tasks.setStatus(id, TaskStatus.completed);
      final doneAt = (await tasks.getTask(id))!.completedAt;
      await tasks.archive([id]);
      expect((await tasks.getTask(id))!.status, TaskStatus.archived);
      await tasks.unarchive([id]);
      final back = (await tasks.getTask(id))!;
      expect(back.status, TaskStatus.completed);
      expect(back.completedAt, doneAt, reason: 'same completion date');
      expect(back.archivedAt, isNull);
      expect(back.archivedFrom, isNull);
    });

    test('other statuses come back as they were', () async {
      for (final s in [
        TaskStatus.inProgress,
        TaskStatus.waiting,
        TaskStatus.inbox,
      ]) {
        final id = await tasks.create(
          title: s.name,
          environment: LifeEnvironment.work,
        );
        await tasks.setStatus(id, s);
        await tasks.archive([id]);
        await tasks.unarchive([id]);
        expect((await tasks.getTask(id))!.status, s, reason: s.name);
      }
    });

    test('unarchiving a finished recurring task makes no extra copy', () async {
      final id = await tasks.create(
        title: 'Weekly review',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now().add(const Duration(days: 1)),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      await tasks.setStatus(id, TaskStatus.completed); // spawns the next one
      final before = (await tasks.fetch(
        const TaskQuery(includeArchived: true),
      )).length;
      await tasks.archive([id]);
      await tasks.unarchive([id]);
      final after = (await tasks.fetch(
        const TaskQuery(includeArchived: true),
      )).length;
      expect(after, before);
    });

    test(
      'a pre-v3 archived finished task keeps its date, no new copy',
      () async {
        final id = await tasks.create(
          title: 'Old weekly',
          environment: LifeEnvironment.work,
          dueAt: DateTime.now().add(const Duration(days: 1)),
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
          ),
        );
        final done = DateTime(2026, 12, 1, 9);
        await tasks.update(
          id,
          TasksCompanion(
            status: const Value(TaskStatus.archived),
            completedAt: Value(done),
          ),
        );
        final before = (await tasks.fetch(
          const TaskQuery(includeArchived: true),
        )).length;
        await tasks.unarchive([id]);
        final back = (await tasks.getTask(id))!;
        expect(back.status, TaskStatus.completed);
        expect(back.completedAt, done);
        expect(
          (await tasks.fetch(const TaskQuery(includeArchived: true))).length,
          before,
        );
      },
    );

    test(
      'tasks archived before v3 come back by their completion date',
      () async {
        final done = await tasks.create(
          title: 'old done',
          environment: LifeEnvironment.work,
        );
        final open = await tasks.create(
          title: 'old open',
          environment: LifeEnvironment.work,
        );
        // As the v3 migration leaves them when nothing was recorded.
        await tasks.update(
          done,
          TasksCompanion(
            status: const Value(TaskStatus.archived),
            completedAt: Value(DateTime(2026, 12, 1)),
          ),
        );
        await tasks.update(
          open,
          const TasksCompanion(status: Value(TaskStatus.archived)),
        );
        await tasks.unarchive([done, open]);
        expect((await tasks.getTask(done))!.status, TaskStatus.completed);
        expect((await tasks.getTask(open))!.status, TaskStatus.todo);
      },
    );
  });

  group('shiftDays', () {
    test('moves due and start by whole days, keeping the time', () async {
      final id = await tasks.create(
        title: 'Workshop',
        environment: LifeEnvironment.work,
        startDate: DateTime(2027, 3, 26, 9),
        dueAt: DateTime(2027, 3, 27, 14, 30),
        hasDueTime: true,
      );
      // Across the late-March daylight-saving change in many timezones.
      expect(await tasks.shiftDays(id, 3), isTrue);
      final t = (await tasks.getTask(id))!;
      expect(t.dueAt!.toLocal(), DateTime(2027, 3, 30, 14, 30));
      expect(t.startDate!.toLocal(), DateTime(2027, 3, 29, 9));
    });

    test('a recurring series restarts from the new date', () async {
      final id = await tasks.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2027, 1, 4, 9),
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      await tasks.shiftDays(id, 2);
      expect(
        (await tasks.getTask(id))!.seriesStart!.toLocal(),
        DateTime(2027, 1, 6, 9),
      );
    });

    test('restoreDates puts back the exact original dates', () async {
      final due = DateTime(2027, 3, 27, 2, 30);
      final start = DateTime(2027, 3, 25, 8);
      final id = await tasks.create(
        title: 'Night job',
        environment: LifeEnvironment.work,
        startDate: start,
        dueAt: due,
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final before = (await tasks.getTask(id))!;
      await tasks.shiftDays(id, 1); // may land on a daylight-saving day
      await tasks.restoreDates(
        id,
        dueAt: before.dueAt,
        startDate: before.startDate,
        seriesStart: before.seriesStart,
      );
      final after = (await tasks.getTask(id))!;
      expect(after.dueAt, before.dueAt);
      expect(after.startDate, before.startDate);
      expect(after.seriesStart, before.seriesStart);
    });

    // Only bites in a zone whose clocks go forward at midnight; skipped
    // elsewhere, CI (UTC) included. The pure rule is checked everywhere in
    // test/unit/shift_across_gap_test.dart.
    final gap = hostMidnightGap();
    test(
      'a date-only task moved off a day with no midnight lands on day starts',
      () async {
        DateTime day(int offset) =>
            DateTime(gap!.year, gap.month, gap.day + offset);
        final id = await tasks.create(
          title: 'Website relaunch',
          environment: LifeEnvironment.work,
          startDate: day(0),
          dueAt: day(0), // that day's start: 01:00
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
          ),
        );
        await tasks.shiftDays(id, 2);
        final t = (await tasks.getTask(id))!;
        expect(t.hasDueTime, isFalse);
        expect(t.dueAt!.toLocal(), day(2));
        expect(t.startDate!.toLocal(), day(2));
        expect(t.seriesStart!.toLocal(), day(2));
        // Back onto it: its start there, 01:00.
        await tasks.shiftDays(id, -2);
        expect((await tasks.getTask(id))!.dueAt!.toLocal(), day(0));
      },
      skip: gap == null
          ? 'this time zone has no day without a midnight'
          : false,
    );

    test('a task without a due date is left alone', () async {
      final id = await tasks.create(
        title: 'Someday',
        environment: LifeEnvironment.work,
      );
      expect(await tasks.shiftDays(id, 1), isFalse);
      expect((await tasks.getTask(id))!.dueAt, isNull);
    });
  });

  group('dependencies and bulk dates', () {
    test('a task is blocked while what it waits for is unfinished', () async {
      final a = await tasks.create(
        title: 'Design',
        environment: LifeEnvironment.work,
      );
      final b = await tasks.create(
        title: 'Build',
        environment: LifeEnvironment.work,
      );
      await tasks.addDependency(b, a); // Build waits for Design
      expect(await tasks.watchBlockedIds().first, {b});
      await tasks.setStatus(a, TaskStatus.completed);
      expect(await tasks.watchBlockedIds().first, isEmpty);
      await tasks.setStatus(a, TaskStatus.todo);
      await tasks.softDelete([a]);
      expect(
        await tasks.watchBlockedIds().first,
        isEmpty,
        reason: 'a deleted blocker no longer blocks',
      );
    });

    test('moving a task drops blocked-by links across environments', () async {
      final a = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
      );
      final b = await tasks.create(
        title: 'B',
        environment: LifeEnvironment.work,
      );
      final c = await tasks.create(
        title: 'C',
        environment: LifeEnvironment.work,
      );
      await tasks.addDependency(a, b); // A waits for B
      await tasks.addDependency(c, a); // C waits for A
      final along = await tasks.moveToEnvironment([
        a,
      ], LifeEnvironment.personal);
      expect(along.links, 2);
      expect(await tasks.watchDependencies(a).first, isEmpty);
      expect(await tasks.watchDependencies(c).first, isEmpty);
      expect(await tasks.watchBlockedIds().first, isEmpty);
    });

    group('moving several tasks at once (regression: #280)', () {
      const work = LifeEnvironment.work;
      const personal = LifeEnvironment.personal;
      Future<String> task(String title) =>
          tasks.create(title: title, environment: work);
      Future<List<String>> waitsFor(String id) async => [
        for (final t in await tasks.watchDependencies(id).first) t.id,
      ];

      test('keeps the blocked-by link between two tasks that move '
          'together', () async {
        final design = await task('Design the home page');
        final build = await task('Build the home page');
        await tasks.addDependency(build, design); // build waits for design
        final along = await tasks.moveToEnvironment([design, build], personal);
        expect(along.links, 0);
        expect(await waitsFor(build), [design]);
        expect(await tasks.watchBlockedIds().first, {build});
        // The same in the other order: which one moves first doesn't matter.
        await tasks.moveToEnvironment([build, design], work);
        expect(await waitsFor(build), [design]);
      });

      test('drops a link to a task that stays, in both directions', () async {
        final design = await task('Design the home page');
        final build = await task('Build the home page');
        final brief = await task('Write the brief');
        final launch = await task('Announce the launch');
        await tasks.addDependency(build, design); // both move: kept
        await tasks.addDependency(design, brief); // brief stays: dropped
        await tasks.addDependency(launch, build); // launch stays: dropped
        final along = await tasks.moveToEnvironment([build, design], personal);
        expect(along.links, 2);
        expect(await waitsFor(build), [design]);
        expect(await waitsFor(design), isEmpty);
        expect(await waitsFor(launch), isEmpty);
        expect(await tasks.watchBlockedIds().first, {build});
      });

      test('a chain of three where two move keeps only their link', () async {
        final brief = await task('Write the brief');
        final design = await task('Design the home page');
        final build = await task('Build the home page');
        await tasks.addDependency(design, brief); // brief stays: dropped
        await tasks.addDependency(build, design); // both move: kept
        final along = await tasks.moveToEnvironment([design, build], personal);
        expect(along.links, 1);
        expect(await waitsFor(design), isEmpty);
        expect(await waitsFor(build), [design]);
        expect((await tasks.getTask(brief))!.environment, work);
      });

      test('a failure part-way leaves every task, link and tag as it '
          'was', () async {
        final design = await task('Design the home page');
        final build = await task('Build the home page');
        final brief = await task('Write the brief');
        await tasks.addDependency(build, design);
        await tasks.addDependency(design, brief);
        final tag = await tags.getOrCreate('client', work);
        await tasks.setTags(design, [tag.id]);
        // Removing a blocked-by link (the last step, after every task has
        // switched side) fails.
        await db.customStatement(
          'CREATE TRIGGER no_unlink BEFORE DELETE ON task_dependencies '
          "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
        );
        await expectLater(
          tasks.moveToEnvironment([design, build], personal),
          throwsA(anything),
        );
        for (final id in [design, build, brief]) {
          expect((await tasks.getTask(id))!.environment, work);
        }
        expect(await waitsFor(build), [design]);
        expect(await waitsFor(design), [brief]);
        expect(await tasks.watchTaskTags(design).first, hasLength(1));
      });
    });

    test('bulk completion reports the recurring copies it made', () async {
      final once = await tasks.create(
        title: 'Once',
        environment: LifeEnvironment.work,
      );
      final weekly = await tasks.create(
        title: 'Weekly',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now().add(const Duration(days: 1)),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final spawned = await tasks.setStatusMany([
        once,
        weekly,
      ], TaskStatus.completed);
      expect(spawned, hasLength(1));
      expect((await tasks.getTask(spawned[weekly]!))!.title, 'Weekly');
    });

    test('setPriorities restores each task its own priority', () async {
      final a = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
        priority: Priority.low,
      );
      final b = await tasks.create(
        title: 'B',
        environment: LifeEnvironment.work,
        priority: Priority.critical,
      );
      await tasks.setPriority([a, b], Priority.medium);
      await tasks.setPriorities({a: Priority.low, b: Priority.critical});
      expect((await tasks.getTask(a))!.priority, Priority.low);
      expect((await tasks.getTask(b))!.priority, Priority.critical);
    });

    test('setDueMany is undone exactly by restoreDatesMany', () async {
      final a = await tasks.create(
        title: 'A',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2027, 1, 5, 9, 15),
        hasDueTime: true,
      );
      final b = await tasks.create(
        title: 'B',
        environment: LifeEnvironment.work,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
        dueAt: DateTime(2027, 1, 7),
      );
      final before = [(await tasks.getTask(a))!, (await tasks.getTask(b))!];
      final snapshot = await tasks.setDueMany([a, b], DateTime(2027, 2, 1));
      expect((await tasks.getTask(a))!.dueAt!.toLocal(), DateTime(2027, 2, 1));
      await tasks.restoreDatesMany(snapshot);
      for (final t in before) {
        final now = (await tasks.getTask(t.id))!;
        expect(now.dueAt, t.dueAt);
        expect(now.hasDueTime, t.hasDueTime);
        expect(now.seriesStart, t.seriesStart);
      }
    });
  });

  group('board moves', () {
    Future<List<String>> column(TaskStatus s) async => (await tasks.fetch(
      TaskQuery(statuses: {s}),
    )).map((t) => t.title).toList();

    test(
      'dropping into the same gap again and again keeps a strict order',
      () async {
        final top = await tasks.create(
          title: 'top',
          environment: LifeEnvironment.work,
        );
        final bottom = await tasks.create(
          title: 'bottom',
          environment: LifeEnvironment.work,
        );
        await tasks.move(top, after: null, before: null);
        final topOrder = (await tasks.getTask(top))!.sortOrder;
        await tasks.move(bottom, after: topOrder, before: null);
        // Each new card goes right under "top": the gap halves every time,
        // until there's no number left and the column is renumbered.
        var lastTitle = 'bottom';
        for (var i = 0; i < 70; i++) {
          final id = await tasks.create(
            title: 'n$i',
            environment: LifeEnvironment.work,
          );
          final above = (await tasks.getTask(top))!.sortOrder;
          final below = (await tasks.fetch(
            const TaskQuery(statuses: {TaskStatus.todo}),
          )).firstWhere((t) => t.sortOrder > above && t.id != id).sortOrder;
          await tasks.move(id, after: above, before: below);
          lastTitle = 'n$i';
        }
        final titles = await column(TaskStatus.todo);
        expect(titles.first, 'top');
        expect(
          titles[1],
          lastTitle,
          reason: 'the newest drop sits right under top',
        );
        expect(titles.last, 'bottom');
        final orders = (await tasks.fetch(
          const TaskQuery(statuses: {TaskStatus.todo}),
        )).map((t) => t.sortOrder).toList();
        expect(orders.toSet(), hasLength(orders.length), reason: 'no ties');
      },
    );

    test('a drop with no visible neighbours goes above hidden cards', () async {
      final hidden = await tasks.create(
        title: 'hidden',
        environment: LifeEnvironment.work,
      );
      await tasks.update(hidden, const TasksCompanion(sortOrder: Value(0)));
      final moved = await tasks.create(
        title: 'moved',
        environment: LifeEnvironment.work,
      );
      await tasks.move(moved);
      expect(await column(TaskStatus.todo), ['moved', 'hidden']);
    });

    test(
      'moving a recurring task to Completed returns its next copy',
      () async {
        final id = await tasks.create(
          title: 'weekly',
          environment: LifeEnvironment.work,
          dueAt: DateTime.now().add(const Duration(days: 1)),
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
          ),
        );
        final spawned = await tasks.move(id, status: TaskStatus.completed);
        expect(spawned, isNotNull);
        expect((await tasks.getTask(id))!.status, TaskStatus.completed);
      },
    );
  });

  test('search treats %, _ and backslash literally', () async {
    for (final title in [
      'Raise price 50%',
      'Raise price 500',
      r'Path C:\temp',
      'snake_case rename',
      'snakeXcase rename',
    ]) {
      await tasks.create(title: title, environment: LifeEnvironment.work);
    }
    Future<List<String>> find(String q) async =>
        (await tasks.fetch(TaskQuery(search: q))).map((t) => t.title).toList();

    expect(await find('50%'), ['Raise price 50%']);
    expect(await find('snake_case'), ['snake_case rename']);
    expect(await find(r'C:\temp'), [r'Path C:\temp']);
    expect(await find('raise'), hasLength(2), reason: 'case-insensitive');
  });

  test('search, priority sort and tag filter', () async {
    await tasks.create(
      title: 'low thing',
      environment: LifeEnvironment.work,
      priority: Priority.low,
    );
    final tag = await tags.getOrCreate('urgent', LifeEnvironment.work);
    await tasks.create(
      title: 'fire',
      environment: LifeEnvironment.work,
      priority: Priority.critical,
      tagIds: [tag.id],
    );
    final sorted = await tasks.fetch(const TaskQuery(sort: TaskSort.priority));
    expect(sorted.first.title, 'fire');
    expect(
      (await tasks.fetch(const TaskQuery(search: 'thing'))).single.title,
      'low thing',
    );
    expect((await tasks.fetch(TaskQuery(tagId: tag.id))).single.title, 'fire');
  });

  test('tags are unique per environment, case-insensitively', () async {
    final a = await tags.getOrCreate('Gym', LifeEnvironment.personal);
    final b = await tags.getOrCreate('#gym', LifeEnvironment.personal);
    final c = await tags.getOrCreate('gym', LifeEnvironment.work);
    expect(b.id, a.id);
    expect(c.id, isNot(a.id));
  });

  group('recurring series (regression: review of PR #1)', () {
    Future<List<Task>> completeChain(String firstId, int times) async {
      final spawned = <Task>[];
      var id = firstId;
      for (var i = 0; i < times; i++) {
        final next = await tasks.setStatus(id, TaskStatus.completed);
        if (next == null) break;
        final t = (await tasks.getTask(next))!;
        spawned.add(t);
        id = next;
      }
      return spawned;
    }

    test('a count-limited series ends after its last occurrence', () async {
      final first = DateTime.now().add(const Duration(days: 1));
      final day = DateTime(first.year, first.month, first.day, 9);
      final id = await tasks.create(
        title: 'Physio exercises',
        environment: LifeEnvironment.personal,
        dueAt: day,
        hasDueTime: true,
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          count: 3,
        ),
      );
      final spawned = await completeChain(id, 10);
      // 3 occurrences total: the original + 2 spawned copies, then it stops.
      expect(spawned, hasLength(2));
      expect(spawned.map((t) => t.dueAt!.toLocal()), [
        day.add(const Duration(days: 1)),
        day.add(const Duration(days: 2)),
      ]);
    });

    test(
      'a monthly series on the 31st returns to the 31st after February',
      () async {
        final now = DateTime.now();
        // A Jan 31 in the future so every copy is due after "now".
        final jan31 = DateTime(now.year + 1, 1, 31, 10);
        final id = await tasks.create(
          title: 'Pay rent',
          environment: LifeEnvironment.personal,
          dueAt: jan31,
          hasDueTime: true,
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
          ),
        );
        final spawned = await completeChain(id, 3);
        expect(spawned.map((t) => t.dueAt!.toLocal()), [
          DateTime(jan31.year, 3, 0, 10), // last day of February
          DateTime(jan31.year, 3, 31, 10),
          DateTime(jan31.year, 4, 30, 10),
        ]);
      },
    );

    test('rescheduling a recurring task restarts the series there', () async {
      final now = DateTime.now();
      final start = DateTime(now.year + 1, 3, 10, 8);
      final id = await tasks.create(
        title: 'Review',
        environment: LifeEnvironment.work,
        dueAt: start,
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final moved = DateTime(now.year + 1, 3, 12, 8);
      await tasks.setDue(id, moved, hasTime: true);
      final next = await tasks.setStatus(id, TaskStatus.completed);
      expect(
        (await tasks.getTask(next!))!.dueAt!.toLocal(),
        DateTime(now.year + 1, 3, 19, 8),
      );
    });
  });

  group('regressions from PR #9 review', () {
    test('complete, reopen, complete again spawns only one copy', () async {
      final now = DateTime.now();
      final id = await tasks.create(
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        dueAt: DateTime(now.year + 1, 5, 4, 9),
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final first = await tasks.setStatus(id, TaskStatus.completed);
      expect(first, isNotNull);
      await tasks.setStatus(id, TaskStatus.todo); // mis-click: reopen
      final second = await tasks.setStatus(id, TaskStatus.completed);
      expect(second, isNull, reason: 'the next occurrence already exists');
      final copies = (await db.select(db.tasks).get())
          .where((t) => t.id != id)
          .toList();
      expect(copies, hasLength(1));
      expect(copies.single.dueAt!.toLocal(), DateTime(now.year + 1, 5, 5, 9));
    });

    test('archiving a completed task keeps its completion time', () async {
      final id = await tasks.create(
        title: 'Ship report',
        environment: LifeEnvironment.work,
      );
      await tasks.setStatus(id, TaskStatus.completed);
      final done = (await tasks.getTask(id))!.completedAt;
      expect(done, isNotNull);
      await tasks.setStatus(id, TaskStatus.archived);
      final archived = (await tasks.getTask(id))!;
      expect(archived.completedAt, done);
      expect(archived.archivedAt, isNotNull);
      await tasks.setStatus(id, TaskStatus.todo); // reopening clears it
      expect((await tasks.getTask(id))!.completedAt, isNull);
    });
  });

  group('undo completing', () {
    late String id;
    late Task before;

    /// Completes a repeating, In progress task with a checklist; returns
    /// the next copy as undo needs it.
    Future<Map<String, ({String id, String fingerprint})>> complete() async {
      id = await tasks.create(
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        dueAt: DateTime.now().add(const Duration(hours: 2)),
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      await tasks.addSubtask(id, 'Balcony');
      await tasks.setStatus(id, TaskStatus.inProgress);
      before = (await tasks.getTask(id))!;
      final copy = (await tasks.setStatusMany([id], TaskStatus.completed))[id]!;
      return {id: (id: copy, fingerprint: await tasks.fingerprint(copy))};
    }

    Future<List<Task>> series() async => (await tasks.fetch(
      const TaskQuery(),
    )).where((t) => t.title == 'Water plants').toList();

    test('restores status, completion date and place; drops the next copy, '
        'its checklist and history', () async {
      final spawned = await complete();
      final copy = spawned[id]!.id;
      await tasks.update(id, const TasksCompanion(sortOrder: Value(99)));

      expect(await tasks.undoComplete([before], spawned), 0);

      final back = (await tasks.getTask(id))!;
      expect(back.status, TaskStatus.inProgress, reason: 'not To do');
      expect(back.completedAt, isNull);
      expect(back.sortOrder, before.sortOrder, reason: 'back in its place');
      expect(await tasks.getTask(copy), isNull);
      expect(await tasks.watchSubtasks(copy).first, isEmpty);
      expect(
        await (db.select(
          db.activityLogs,
        )..where((a) => a.entityId.equals(copy))).get(),
        isEmpty,
      );
      expect((await tasks.watchSubtasks(id).first).single.title, 'Balcony');
      // Completing again makes exactly one next copy.
      await tasks.setStatus(id, TaskStatus.completed);
      expect(await series(), hasLength(2));
    });

    test('keeps a next copy that was changed meanwhile', () async {
      final spawned = await complete();
      final copy = spawned[id]!.id;
      await tasks.addSubtask(copy, 'Kitchen');

      expect(await tasks.undoComplete([before], spawned), 1);

      expect((await tasks.getTask(id))!.status, TaskStatus.inProgress);
      expect(
        (await tasks.watchSubtasks(copy).first).map((s) => s.title),
        containsAll(['Balcony', 'Kitchen']),
      );
    });

    test('leaves a task archived meanwhile alone, and its next copy', () async {
      final spawned = await complete();
      await tasks.archive([id]);

      expect(await tasks.undoComplete([before], spawned), 1);

      expect((await tasks.getTask(id))!.status, TaskStatus.archived);
      expect(await tasks.getTask(spawned[id]!.id), isNotNull);
    });

    test('bulk: only the copies of tasks actually reopened go', () async {
      final spawned = await complete();
      final other = await tasks.create(
        title: 'Stretch',
        environment: LifeEnvironment.personal,
        dueAt: DateTime.now().add(const Duration(hours: 1)),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      final otherBefore = (await tasks.getTask(other))!;
      final otherCopy = (await tasks.setStatusMany([
        other,
      ], TaskStatus.completed))[other]!;
      await tasks.softDelete([id]);

      await tasks.undoComplete(
        [before, otherBefore],
        {
          ...spawned,
          other: (
            id: otherCopy,
            fingerprint: await tasks.fingerprint(otherCopy),
          ),
        },
      );

      expect((await tasks.getTask(other))!.status, TaskStatus.todo);
      expect(await tasks.getTask(otherCopy), isNull);
      expect(
        await tasks.getTask(spawned[id]!.id),
        isNotNull,
        reason: "the deleted task wasn't reopened, so its series keeps it",
      );
    });
  });

  test(
    'a change whose history entry can’t be saved is not saved either',
    () async {
      final failing = TaskRepository(db, _FailingActivity(db));
      final id = await TaskRepository(
        db,
        ActivityRepository(db),
      ).create(title: 'Report', environment: LifeEnvironment.work);
      await expectLater(
        failing.update(
          id,
          const TasksCompanion(title: Value('Changed')),
          activity: 'renamed',
        ),
        throwsStateError,
      );
      final task = await (db.select(
        db.tasks,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(task.title, 'Report');
    },
  );
}

/// History that can't be written (a full disk, say).
class _FailingActivity extends ActivityRepository {
  _FailingActivity(super.db);

  @override
  Future<void> log(
    EntityType type,
    String entityId,
    String action, {
    String details = '',
    String? projectId,
  }) => throw StateError('history is unavailable');
}
