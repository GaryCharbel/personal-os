import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';
import 'package:personal_os/features/analytics/application/breakdowns.dart';
import 'package:personal_os/features/habits/application/habit_stats.dart';

Habit _habit(
  String id, {
  String? name,
  HabitSchedule schedule = HabitSchedule.daily,
  int timesPerWeek = 3,
  DateTime? added,
  DateTime? archived,
}) {
  final at = added ?? DateTime(2025, 6, 1);
  return Habit(
    id: id,
    createdAt: at,
    updatedAt: at,
    name: name ?? id,
    environment: LifeEnvironment.personal,
    icon: 0xe5ca,
    color: 0xFF4D8DFF,
    schedule: schedule,
    timesPerWeek: timesPerWeek,
    weekdayMask: 127,
    sortOrder: 0,
    archivedAt: archived,
  );
}

Project _project(
  String id, {
  String? name,
  ProjectStatus status = ProjectStatus.active,
}) {
  final at = DateTime(2026);
  return Project(
    id: id,
    createdAt: at,
    updatedAt: at,
    name: name ?? id,
    description: '',
    environment: LifeEnvironment.work,
    status: status,
    priority: Priority.none,
    color: 0xFF4D8DFF,
    notes: '',
    sortOrder: 0,
  );
}

ProjectProgress _progress(int completed, int total) =>
    ProjectProgress(total: total, completed: completed, overdue: 0);

CompletedTask _done(DateTime at, String? projectId) => (
  completedAt: at,
  environment: LifeEnvironment.work,
  projectId: projectId,
  estimatedMinutes: null,
  actualMinutes: null,
);

/// Every day from [from] to [to], as keys.
Set<String> _span(DateTime from, DateTime to) => {
  for (var d = from; !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1))
    dayKey(d),
};

void main() {
  // Wednesday 18 March 2026; the 7 days are Thursday 12 to today.
  final today = DateTime(2026, 3, 18);

  group('fullWeeksIn', () {
    test('the full weeks each period stands for', () {
      expect(fullWeeksIn(AnalyticsPeriod.days7), 1);
      expect(fullWeeksIn(AnalyticsPeriod.days30), 4);
      // (the 12 weeks are this one, not over yet, and the 11 before it)
      expect(fullWeeksIn(AnalyticsPeriod.weeks12), 11);
    });
  });

  group('fullWeeksSpan', () {
    // (week starting Monday unless said otherwise)
    final sunday = DateTime(2026, 3, 15);
    final monday = DateTime(2026, 3, 16);

    test('7 days on a Sunday: the week before this one, wholly before the '
        'period', () {
      expect(fullWeeksSpan(AnalyticsPeriod.days7, sunday, DateTime.monday), (
        first: DateTime(2026, 3, 2),
        last: DateTime(2026, 3, 8),
      ));
    });

    test('7 days on a Monday: the week that just ended', () {
      expect(fullWeeksSpan(AnalyticsPeriod.days7, monday, DateTime.monday), (
        first: DateTime(2026, 3, 9),
        last: DateTime(2026, 3, 15),
      ));
    });

    test('30 days: the last 4; 12 weeks: the 11 before this one', () {
      expect(fullWeeksSpan(AnalyticsPeriod.days30, monday, DateTime.monday), (
        first: DateTime(2026, 2, 16),
        last: DateTime(2026, 3, 15),
      ));
      expect(fullWeeksSpan(AnalyticsPeriod.weeks12, monday, DateTime.monday), (
        first: DateTime(2025, 12, 29),
        last: DateTime(2026, 3, 15),
      ));
    });

    test('follows the day the week starts on', () {
      // Weeks from Sunday: on Sunday 15 March the last full one is 8-14.
      expect(fullWeeksSpan(AnalyticsPeriod.days7, sunday, DateTime.sunday), (
        first: DateTime(2026, 3, 8),
        last: DateTime(2026, 3, 14),
      ));
    });

    test('through the clock change: whole days', () {
      // (Only a machine in such a zone can fail this; on UTC it passes.)
      expect(
        fullWeeksSpan(
          AnalyticsPeriod.days7,
          DateTime(2026, 4, 6),
          DateTime.monday,
        ),
        (first: DateTime(2026, 3, 30), last: DateTime(2026, 4, 5)),
      );
    });

    test('dayRangeLabel: short, following the date order', () {
      const dayFirst = DateFormats();
      const monthFirst = DateFormats(dayFirst: false);
      final march = (first: DateTime(2026, 3, 9), last: DateTime(2026, 3, 15));
      final across = (
        first: DateTime(2026, 2, 16),
        last: DateTime(2026, 3, 15),
      );
      expect(dayRangeLabel(march, dayFirst), '9–15 Mar');
      expect(dayRangeLabel(march, monthFirst), 'Mar 9–15');
      expect(dayRangeLabel(across, dayFirst), '16 Feb–15 Mar');
      expect(dayRangeLabel(across, monthFirst), 'Feb 16–Mar 15');
      // Across the new year: still no year.
      final newYear = (
        first: DateTime(2025, 12, 29),
        last: DateTime(2026, 1, 4),
      );
      expect(dayRangeLabel(newYear, dayFirst), '29 Dec–4 Jan');
      expect(dayRangeLabel(newYear, monthFirst), 'Dec 29–Jan 4');
      final edge = (first: DateTime(2025, 12, 31), last: DateTime(2026, 1, 1));
      expect(dayRangeLabel(edge, dayFirst), '31 Dec–1 Jan');
    });
  });

  group('habitsCompletion', () {
    test('each habit over the period, best first, and the mean of them', () {
      final c = habitsCompletion(
        [
          // 7 of 7.
          (habit: _habit('read'), done: _span(DateTime(2026, 3, 12), today)),
          // 3 of 6 (today not done yet: open).
          (
            habit: _habit('walk'),
            done: {
              for (final d in [12, 14, 16]) dayKey(DateTime(2026, 3, d)),
            },
          ),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      expect([for (final r in c.shown) r.habit.id], ['read', 'walk']);
      expect([for (final r in c.shown) (r.done, r.of)], [(7, 7), (3, 6)]);
      expect(c.overall, closeTo((1 + 0.5) / 2, 1e-9));
      expect((c.moreCount, c.moreRate, c.notYet), (0, null, 0));
    });

    test('the first day of the period is in it, the day before is not', () {
      final c = habitsCompletion(
        [
          (
            habit: _habit('read'),
            done: {
              dayKey(DateTime(2026, 3, 11)),
              dayKey(DateTime(2026, 3, 12)),
            },
          ),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      expect((c.shown.single.done, c.shown.single.of), (1, 6));
    });

    test('30 days match the Habits page for the same days', () {
      final entries = [
        (
          habit: _habit('read'),
          done: _span(DateTime(2026, 2, 10), DateTime(2026, 3, 1)),
        ),
        (
          habit: _habit('gym', schedule: HabitSchedule.weekly),
          done: _span(DateTime(2026, 2, 16), DateTime(2026, 2, 20)),
        ),
        (habit: _habit('new', added: DateTime(2026, 3, 10)), done: <String>{}),
      ];
      final c = habitsCompletion(entries, AnalyticsPeriod.days30, today);
      for (final e in entries) {
        final r = c.shown.firstWhere((r) => r.habit.id == e.habit.id);
        final page = recentCompletion(e.habit, e.done, today);
        expect((r.done, r.of, r.inWeeks), (page.done, page.of, page.inWeeks));
      }
    });

    test('counts from the day it was added', () {
      final c = habitsCompletion(
        [
          (
            habit: _habit('new', added: DateTime(2026, 3, 16, 20)),
            done: {dayKey(DateTime(2026, 3, 16))},
          ),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      // Monday 16 (done) and Tuesday 17 (missed); today is still open.
      expect((c.shown.single.done, c.shown.single.of), (1, 2));
    });

    test('archived: counted up to its archive day; before the period, out', () {
      final c = habitsCompletion(
        [
          (
            habit: _habit('kept', archived: DateTime(2026, 3, 14, 21).toUtc()),
            done: _span(DateTime(2026, 3, 12), DateTime(2026, 3, 14)),
          ),
          (
            habit: _habit('gone', archived: DateTime(2026, 3, 1, 9).toUtc()),
            done: _span(DateTime(2026, 2, 1), DateTime(2026, 3, 1)),
          ),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      expect([for (final r in c.shown) r.habit.id], ['kept']);
      expect((c.shown.single.done, c.shown.single.of), (3, 3));
      // (archived habits are never "not counted yet": they're out of it)
      expect((c.notYet, c.outOfPeriod), (0, 1));
    });

    test('a habit with nothing to count yet is left out and counted', () {
      final c = habitsCompletion(
        [
          // Added today, not done yet.
          (habit: _habit('fresh', added: today), done: <String>{}),
          // A number of times a week added this week: no full week yet.
          (
            habit: _habit(
              'weekly',
              schedule: HabitSchedule.weekly,
              added: DateTime(2026, 3, 16),
            ),
            done: <String>{},
          ),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      expect(c.shown, isEmpty);
      expect(c.overall, isNull);
      expect((c.notYet, c.outOfPeriod), (2, 0));
    });

    test('a number of times a week: the full weeks the period stands for', () {
      // Two of three each week from 23 February; last week (9 March) one.
      final h = _habit('gym', schedule: HabitSchedule.weekly, timesPerWeek: 2);
      final done = {
        for (final d in [
          DateTime(2026, 2, 23),
          DateTime(2026, 2, 25),
          DateTime(2026, 3, 2),
          DateTime(2026, 3, 4),
          DateTime(2026, 3, 10),
        ])
          dayKey(d),
      };
      final week = habitsCompletion(
        [(habit: h, done: done)],
        AnalyticsPeriod.days7,
        today,
      );
      expect(
        (
          week.shown.single.done,
          week.shown.single.of,
          week.shown.single.inWeeks,
        ),
        (0, 1, true),
      );
      // The week it's measured on is named with the figures.
      expect(week.fullWeeks, (
        first: DateTime(2026, 3, 9),
        last: DateTime(2026, 3, 15),
      ));
      final month = habitsCompletion(
        [(habit: h, done: done)],
        AnalyticsPeriod.days30,
        today,
      );
      expect((month.shown.single.done, month.shown.single.of), (2, 4));
      final quarter = habitsCompletion(
        [(habit: h, done: done)],
        AnalyticsPeriod.weeks12,
        today,
      );
      expect((quarter.shown.single.done, quarter.shown.single.of), (2, 11));
    });

    test('ties: more days counted first, then by name ignoring case', () {
      final all = _span(DateTime(2026, 3, 12), today);
      final c = habitsCompletion(
        [
          (habit: _habit('b', name: 'beta'), done: all),
          // Also every day it had (2 of 2), but fewer days: after the others.
          (
            habit: _habit('s', name: 'Aardvark', added: DateTime(2026, 3, 17)),
            done: {dayKey(DateTime(2026, 3, 17)), dayKey(today)},
          ),
          (habit: _habit('a', name: 'Alpha'), done: all),
        ],
        AnalyticsPeriod.days7,
        today,
      );
      expect([for (final r in c.shown) r.habit.id], ['a', 'b', 's']);
    });

    test('capped, with the rest summed up', () {
      final c = habitsCompletion(
        [
          for (var i = 0; i < 8; i++)
            (
              habit: _habit('h$i'),
              done: {
                for (var d = 0; d < 7 - i; d++)
                  dayKey(DateTime(2026, 3, 12 + d)),
              },
            ),
        ],
        AnalyticsPeriod.days7,
        today,
        cap: 6,
      );
      expect(c.shown, hasLength(6));
      expect(c.moreCount, 2);
      // h6 did 1 of 6 (today open), h7 0 of 6.
      expect(c.moreRate, closeTo((1 / 6 + 0) / 2, 1e-9));
      expect(c.overall, isNotNull);
    });

    test('a week through the days the clocks change counts seven days', () {
      // (Only a machine in such a zone can fail this; on UTC it passes.)
      final c = habitsCompletion(
        [
          (
            habit: _habit('read'),
            done: _span(DateTime(2026, 3, 26), DateTime(2026, 4, 1)),
          ),
        ],
        AnalyticsPeriod.days7,
        DateTime(2026, 4, 1),
      );
      expect((c.shown.single.done, c.shown.single.of), (7, 7));
    });

    test('rateLabel: a whole percentage', () {
      expect(rateLabel(2 / 3), '67%');
      expect(rateLabel(1), '100%');
      expect(rateLabel(null), '–');
    });
  });

  group('projectsProgress', () {
    test('a project without tasks comes after one with all done', () {
      final p = projectsProgress(
        [_project('e', name: 'Aaa empty'), _project('d', name: 'Zed done')],
        {'d': _progress(4, 4)},
        const {},
      );
      expect([for (final r in p.shown) r.project.id], ['d', 'e']);
    });

    test('carries the period its counts are for', () {
      final p = projectsProgress(
        const [],
        const {},
        const {},
        period: AnalyticsPeriod.days30,
      );
      expect(p.period, AnalyticsPeriod.days30);
    });

    test('active projects only, most open tasks first', () {
      final p = projectsProgress(
        [
          _project('a', name: 'Website relaunch'),
          _project('b', name: 'Garden'),
          _project('c', name: 'Planned', status: ProjectStatus.planning),
          _project('d', name: 'Held', status: ProjectStatus.onHold),
          _project('e', name: 'Done', status: ProjectStatus.completed),
          _project('f', name: 'Old', status: ProjectStatus.archived),
          _project('g', name: 'Empty'),
        ],
        {
          'a': _progress(8, 10),
          'b': _progress(1, 6),
          'c': _progress(0, 9),
          'e': _progress(4, 4),
        },
        const {'a': 2},
      );
      expect([for (final r in p.shown) r.project.id], ['b', 'a', 'g']);
      expect(
        [for (final r in p.shown) (r.done, r.total, r.doneInPeriod)],
        [(1, 6, 0), (8, 10, 2), (0, 0, 0)],
      );
      expect(p.shown.first.open, 5);
      expect(p.moreCount, 0);
    });

    test('ties: by name ignoring case', () {
      final p = projectsProgress(
        [_project('z', name: 'zeta'), _project('y', name: 'Alpha')],
        {'z': _progress(1, 3), 'y': _progress(0, 2)},
        const {},
      );
      expect([for (final r in p.shown) r.project.id], ['y', 'z']);
    });

    test('capped, with the rest summed up', () {
      final p = projectsProgress(
        [for (var i = 0; i < 9; i++) _project('p$i')],
        {for (var i = 0; i < 9; i++) 'p$i': _progress(i, 20)},
        const {'p8': 3},
        cap: 6,
      );
      expect(p.shown, hasLength(6));
      expect(p.shown.first.project.id, 'p0');
      // p6, p7, p8: 6 + 7 + 8 done of 60.
      expect((p.moreCount, p.moreDone, p.moreTotal), (3, 21, 60));
      expect(p.moreDoneInPeriod, 3);
      // And all nine together.
      expect((p.count, p.done, p.total), (9, 36, 180));
    });

    test('no active project: nothing shown', () {
      final p = projectsProgress(
        [_project('c', status: ProjectStatus.planning)],
        {'c': _progress(0, 1)},
        const {},
      );
      expect(p.shown, isEmpty);
      expect(p.moreCount, 0);
    });
  });

  group('completedPerProject', () {
    final start = DateTime(2026, 3, 12);
    final end = DateTime(2026, 3, 19);

    test('counts per project inside the range, edges included/excluded', () {
      final m = completedPerProject(
        [
          _done(DateTime(2026, 3, 12), 'a'), // first moment: in
          _done(DateTime(2026, 3, 18, 23, 59), 'a'), // last day: in
          _done(DateTime(2026, 3, 19), 'a'), // the end: out
          _done(DateTime(2026, 3, 11, 23, 59), 'b'), // the day before: out
          _done(DateTime(2026, 3, 15, 9).toUtc(), 'b'),
          _done(DateTime(2026, 3, 15, 9), null), // no project
        ],
        start,
        end,
      );
      expect(m, {'a': 2, 'b': 1});
    });

    test('a range through the clock change keeps its days', () {
      // (Only a machine in such a zone can fail this; on UTC it passes.)
      final m = completedPerProject(
        [
          _done(DateTime(2026, 3, 26, 0, 30), 'a'),
          _done(DateTime(2026, 3, 29, 2, 30), 'a'),
          _done(DateTime(2026, 4, 1, 23, 30), 'a'),
        ],
        DateTime(2026, 3, 26),
        DateTime(2026, 4, 2),
      );
      expect(m, {'a': 3});
    });
  });
}
