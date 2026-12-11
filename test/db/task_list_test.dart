import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/tasks/application/task_list.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  // A fixed "now": Thursday 10 Dec 2026, 14:00 local.
  final now = DateTime(2026, 12, 10, 14);

  setUp(() {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
  });
  tearDown(() => db.close());

  Future<Task> make(
    String title, {
    DateTime? due,
    bool hasTime = false,
    TaskStatus status = TaskStatus.todo,
    Priority priority = Priority.none,
    LifeEnvironment env = LifeEnvironment.work,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: env,
      dueAt: due,
      hasDueTime: hasTime,
      status: status,
      priority: priority,
    );
    return (await tasks.getTask(id))!;
  }

  group('groupFor', () {
    test('a timed task is overdue once its time has passed', () async {
      expect(
        groupFor(
          await make('a', due: DateTime(2026, 12, 10, 9), hasTime: true),
          now,
        ),
        TaskGroup.overdue,
      );
      expect(
        groupFor(
          await make('b', due: DateTime(2026, 12, 10, 18), hasTime: true),
          now,
        ),
        TaskGroup.today,
      );
    });

    test('a date-only task due today is not overdue until tomorrow', () async {
      final t = await make('c', due: DateTime(2026, 12, 10));
      expect(groupFor(t, now), TaskGroup.today);
      expect(groupFor(t, DateTime(2026, 12, 11, 0, 1)), TaskGroup.overdue);
    });

    test('future, undated and finished tasks', () async {
      expect(
        groupFor(await make('d', due: DateTime(2026, 12, 12)), now),
        TaskGroup.upcoming,
      );
      expect(groupFor(await make('e'), now), TaskGroup.noDate);
      expect(
        groupFor(
          await make(
            'f',
            due: DateTime(2026, 12, 1),
            status: TaskStatus.completed,
          ),
          now,
        ),
        TaskGroup.completed,
        reason: 'a finished task is never overdue',
      );
    });
  });

  test('groupTasks keeps section order and skips empty sections', () async {
    final list = [
      await make('later', due: DateTime(2026, 12, 20)),
      await make('nodate'),
      await make('late', due: DateTime(2026, 12, 8)),
    ];
    final groups = groupTasks(list, now);
    expect(groups.map((g) => g.$1), [
      TaskGroup.overdue,
      TaskGroup.upcoming,
      TaskGroup.noDate,
    ]);
  });

  test('date windows', () async {
    final late = await make('late', due: DateTime(2026, 12, 8));
    final today = await make('today', due: DateTime(2026, 12, 10));
    final soon = await make('soon', due: DateTime(2026, 12, 16));
    final far = await make('far', due: DateTime(2026, 12, 30));
    final none = await make('none');
    List<String> pick(DuePreset p) => [
      for (final t in [late, today, soon, far, none])
        if (matchesDue(t, p, now)) t.title,
    ];
    expect(pick(DuePreset.any), hasLength(5));
    expect(pick(DuePreset.overdue), ['late']);
    expect(pick(DuePreset.today), ['late', 'today']);
    expect(pick(DuePreset.week), ['late', 'today', 'soon']);
    expect(pick(DuePreset.noDate), ['none']);
  });

  test('queryFor hides finished tasks unless asked, per environment', () async {
    await make('open work');
    await make('done work', status: TaskStatus.completed);
    await make('open personal', env: LifeEnvironment.personal);
    Future<List<String>> titles(TaskFilters f, LifeEnvironment? env) async =>
        (await tasks.fetch(queryFor(f, env))).map((t) => t.title).toList();

    expect(await titles(const TaskFilters(), LifeEnvironment.work), [
      'open work',
    ]);
    expect(
      await titles(
        const TaskFilters(showCompleted: true),
        LifeEnvironment.work,
      ),
      unorderedEquals(['open work', 'done work']),
    );
    expect(
      await titles(const TaskFilters(), null),
      unorderedEquals(['open work', 'open personal']),
      reason: 'ALL combines both environments',
    );
  });

  test('filters equality drives provider rebuilds', () {
    const a = TaskFilters(priorities: {Priority.high, Priority.low});
    const b = TaskFilters(priorities: {Priority.low, Priority.high});
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(const TaskFilters().isNarrowed, isFalse);
    expect(const TaskFilters(sort: TaskSort.priority).isNarrowed, isFalse);
    expect(const TaskFilters(due: DuePreset.today).isNarrowed, isTrue);
  });

  group('board', () {
    test(
      'columns follow status order; old completed and archived drop out',
      () async {
        final a = await make('a');
        final b = await make('b', status: TaskStatus.inProgress);
        final c = await make('c', status: TaskStatus.archived);
        final recentId = await tasks.create(
          title: 'recent',
          environment: LifeEnvironment.work,
        );
        await tasks.setStatus(recentId, TaskStatus.completed);
        final recent = (await tasks.getTask(recentId))!;
        final old = recent.copyWith(
          id: 'old',
          title: 'old',
          completedAt: Value(DateTime.now().subtract(const Duration(days: 30))),
        );
        final cols = boardColumns([a, b, c, recent, old], DateTime.now());
        expect(cols.keys, TaskStatus.board);
        expect(cols[TaskStatus.todo]!.map((t) => t.title), ['a']);
        expect(cols[TaskStatus.inProgress]!.map((t) => t.title), ['b']);
        expect(cols[TaskStatus.completed]!.map((t) => t.title), ['recent']);
        expect(
          cols.values.expand((c) => c).map((t) => t.title),
          isNot(contains('c')),
        );
      },
    );

    test(
      'neighbours for a drop, counted as the user sees the column',
      () async {
        Task at(String id, double order) => Task(
          id: id,
          title: id,
          description: '',
          environment: LifeEnvironment.work,
          priority: Priority.none,
          status: TaskStatus.todo,
          hasDueTime: false,
          notes: '',
          sortOrder: order,
          createdAt: now,
          updatedAt: now,
        );
        final col = [at('a', 1), at('b', 2), at('c', 3)];
        // From another column: between a and b.
        expect(neighboursAt(col, 1, 'x'), (after: 1.0, before: 2.0));
        // Top and end.
        expect(neighboursAt(col, 0, 'x'), (after: null, before: 1.0));
        expect(neighboursAt(col, 3, 'x'), (after: 3.0, before: null));
        // a moved down below c: slot 3 with a still counted.
        expect(neighboursAt(col, 3, 'a'), (after: 3.0, before: null));
        // a moved between b and c: slot 2.
        expect(neighboursAt(col, 2, 'a'), (after: 2.0, before: 3.0));
        // c moved to the top.
        expect(neighboursAt(col, 0, 'c'), (after: null, before: 1.0));
        // Empty column.
        expect(neighboursAt(const [], 0, 'x'), (after: null, before: null));
      },
    );
  });

  group('timeline and calendar helpers', () {
    Task t({DateTime? start, DateTime? due}) => Task(
      id: 'x',
      title: 'x',
      description: '',
      environment: LifeEnvironment.work,
      priority: Priority.none,
      status: TaskStatus.todo,
      hasDueTime: false,
      notes: '',
      sortOrder: 0,
      startDate: start,
      dueAt: due,
      createdAt: now,
      updatedAt: now,
    );
    final window = DateTime(2026, 12, 7); // a Monday

    test('a task with one date is a one-day bar', () {
      expect(timelineSpan(t(due: DateTime(2026, 12, 9, 15)), window, 14), (
        first: 2,
        last: 2,
        clippedStart: false,
        clippedEnd: false,
      ));
      expect(
        timelineSpan(t(start: DateTime(2026, 12, 8)), window, 14)?.first,
        1,
      );
    });

    test('start to due spans the days between, clipped at the edges', () {
      expect(
        timelineSpan(
          t(start: DateTime(2026, 12, 8), due: DateTime(2026, 12, 11)),
          window,
          14,
        ),
        (first: 1, last: 4, clippedStart: false, clippedEnd: false),
      );
      expect(
        timelineSpan(
          t(start: DateTime(2026, 12, 1), due: DateTime(2026, 12, 30)),
          window,
          14,
        ),
        (first: 0, last: 13, clippedStart: true, clippedEnd: true),
      );
    });

    test('outside the window, no dates, or dates in the wrong order', () {
      expect(timelineSpan(t(due: DateTime(2026, 12, 6)), window, 14), isNull);
      expect(timelineSpan(t(due: DateTime(2026, 12, 21)), window, 14), isNull);
      expect(timelineSpan(t(), window, 14), isNull);
      expect(
        timelineSpan(
          t(start: DateTime(2026, 12, 12), due: DateTime(2026, 12, 9)),
          window,
          14,
        ),
        (first: 2, last: 5, clippedStart: false, clippedEnd: false),
      );
    });

    test('tasks are grouped by local due day, undated ones left out', () {
      final byDay = tasksByDay([
        t(due: DateTime(2026, 12, 9, 8)),
        t(due: DateTime(2026, 12, 9, 23, 30)),
        t(due: DateTime(2026, 12, 10)),
        t(),
      ]);
      expect(byDay.keys, ['2026-12-09', '2026-12-10']);
      expect(byDay['2026-12-09'], hasLength(2));
    });

    test('the calendar grid starts on the week of the 1st', () {
      expect(
        calendarGridStart(DateTime(2026, 12, 15), DateTime.monday),
        DateTime(2026, 11, 30),
      );
      expect(
        calendarGridStart(DateTime(2026, 12, 15), DateTime.sunday),
        DateTime(2026, 11, 29),
      );
    });
  });
}
