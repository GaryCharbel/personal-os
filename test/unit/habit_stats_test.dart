import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/habits/application/habit_stats.dart';
import 'package:personal_os/features/habits/application/habits.dart';

Habit habit({
  String id = 'h',
  String name = 'Gym',
  HabitSchedule schedule = HabitSchedule.daily,
  int timesPerWeek = 3,
  int weekdayMask = 127,
  DateTime? added,
  DateTime? archived,
}) {
  final at = added ?? DateTime(2026);
  return Habit(
    id: id,
    createdAt: at,
    updatedAt: at,
    name: name,
    environment: LifeEnvironment.personal,
    icon: 0xe5ca,
    color: 0xFF4D8DFF,
    schedule: schedule,
    timesPerWeek: timesPerWeek,
    weekdayMask: weekdayMask,
    sortOrder: 0,
    archivedAt: archived,
  );
}

/// Every day from [from] to [to], as keys.
Set<String> span(DateTime from, DateTime to) {
  final keys = <String>{};
  for (var i = 0; ; i++) {
    final d = DateTime(from.year, from.month, from.day + i);
    if (d.isAfter(to)) return keys;
    keys.add(dayKey(d));
  }
}

void main() {
  // Wednesday 11 March 2026; its week is Monday 9 to Sunday 15. Habits
  // here were added on 1 January 2026 unless they say otherwise.
  final today = DateTime(2026, 3, 11);
  Set<String> march(List<int> days) => {
    for (final d in days) dayKey(DateTime(2026, 3, d)),
  };
  Set<String> february(List<int> days) => {
    for (final d in days) dayKey(DateTime(2026, 2, d)),
  };
  final monWedFri = habit(
    schedule: HabitSchedule.custom,
    weekdayMask: maskOf([1, 3, 5]),
  );
  final twiceAWeek = habit(schedule: HabitSchedule.weekly, timesPerWeek: 2);
  // Weeks of 16 Feb (2: reached), 23 Feb (3: reached), 2 Mar (1: not) and
  // this one (2: reached).
  final twiceDone = {
    ...february([16, 17, 23, 25, 27]),
    ...march([3, 9, 10]),
  };
  // The weeks the clocks change in 2026 where they do (late March, late
  // October): a day there is 23 or 25 hours long.
  final afterSpring = DateTime(2026, 4, 1);
  final afterAutumn = DateTime(2026, 10, 28);

  group('the day a habit started', () {
    test('the day it was added, even when a day before it is ticked', () {
      expect(habitStart(habit()), DateTime(2026));
      expect(
        habitStart(habit(added: DateTime(2026, 3, 9, 15))),
        DateTime(2026, 3, 9),
      );
    });

    // Added on 10 December, with a tick on 24 November and every day
    // since it was added: the days in between were never asked of it.
    final added = DateTime(2025, 12, 10);
    final h = habit(added: added);
    final decemberToday = DateTime(2025, 12, 22);
    final done = {
      dayKey(DateTime(2025, 11, 24)),
      ...span(added, decemberToday),
    };

    test('a day before it was added counts only when ticked, never missed', () {
      final gap = heatCellOf(h, done, DateTime(2025, 11, 30), decemberToday);
      expect(
        (gap.state, gap.label, gap.canTick),
        (HeatState.off, 'before it started', true),
      );
      expect(
        heatCellOf(h, done, DateTime(2025, 11, 24), decemberToday).state,
        HeatState.done,
      );
      // 13 days since it was added, and the tick before: all done.
      final recent = recentCompletion(h, done, decemberToday);
      expect((recent.done, recent.of), (14, 14));
      expect(percentLabel(recent.done, recent.of), '100%');
      expect(
        heatCells(
          h,
          done,
          DateTime(2025, 11, 24),
          decemberToday,
          decemberToday,
        ).where((c) => c.state == HeatState.missed),
        isEmpty,
      );
    });

    test('a tick before it was added feeds the best streak', () {
      final early = habit(added: DateTime(2026, 3, 9));
      expect(bestStreakOf(early, march([6, 7, 8, 9, 10]), today).count, 5);
      expect(streakOf(early, march([6, 7, 8, 9, 10]), today).count, 5);
    });

    test('a number of times a week: a week before it was added counts only '
        'when it reached its number', () {
      // Added Monday 2 March; the week of 23 February reached 2, the one
      // before it didn't (one tick), and earlier weeks weren't ticked.
      final weekly = habit(
        schedule: HabitSchedule.weekly,
        timesPerWeek: 2,
        added: DateTime(2026, 3, 2),
      );
      final recent = recentCompletion(weekly, {
        ...february([17, 24, 26]),
        ...march([3, 4]),
      }, today);
      // Last 4 full weeks: 2 Mar (reached), 23 Feb (reached, before it
      // was added), 16 Feb (not: doesn't count), 9 Feb (nothing).
      expect((recent.done, recent.of), (2, 2));
    });
  });

  group('an archived habit', () {
    // Archived on Friday 20 February, after being done every day from
    // the 10th: three weeks before the fixed today.
    final archivedOn = DateTime(2026, 2, 20, 21, 30);
    final archived = habit(archived: archivedOn.toUtc());
    final done = span(DateTime(2026, 2, 10), DateTime(2026, 2, 20));

    test('ends on the day it was archived (in local time)', () {
      expect(habitEnd(habit(), today), today);
      expect(habitEnd(archived, today), DateTime(2026, 2, 20));
      // (archived later the same day as "today": today)
      expect(
        habitEnd(habit(archived: DateTime(2026, 3, 11, 9).toUtc()), today),
        today,
      );
    });

    test('its streaks and last 30 days stop on that day', () {
      expect(streakOf(archived, done, today), (count: 11, inWeeks: false));
      expect(bestStreakOf(archived, done, today).count, 11);
      final recent = recentCompletion(archived, done, today);
      // 22 January to 20 February.
      expect((recent.done, recent.of), (11, 30));
    });

    test('its weeks end with the week it was archived', () {
      final weeks = weekCounts(archived, done, today);
      expect(weeks.last.start, DateTime(2026, 2, 16));
      expect(weeks.last.done, 5);
    });

    test('the days after it was archived are neither missed nor tickable', () {
      for (final day in [DateTime(2026, 2, 23), DateTime(2026, 3, 9), today]) {
        final c = heatCellOf(archived, done, day, today);
        expect(
          (c.state, c.label, c.canTick),
          (HeatState.afterArchive, 'after it was archived', false),
        );
      }
      final last = heatCellOf(archived, done, DateTime(2026, 2, 20), today);
      expect((last.state, last.canTick), (HeatState.done, false));
      final before = heatCellOf(archived, done, DateTime(2026, 2, 9), today);
      expect(before.state, HeatState.missed);
    });

    test('the day it was archived, not ticked: like today, not missed', () {
      // Done 10 to 19 February, archived on the 20th without a tick.
      final h = habit(archived: DateTime(2026, 2, 20, 21).toUtc());
      final done = span(DateTime(2026, 2, 10), DateTime(2026, 2, 19));
      expect(streakOf(h, done, today), (count: 10, inWeeks: false));
      final last = heatCellOf(h, done, DateTime(2026, 2, 20), today);
      expect(
        (last.state, last.label, last.canTick),
        (HeatState.off, 'archived that day, not done', false),
      );
      expect(
        heatCellOf(h, done, DateTime(2026, 2, 21), today).state,
        HeatState.afterArchive,
      );
      // (archived today, not ticked: the same, not "not done yet")
      final todayArchived = habit(archived: DateTime(2026, 3, 11, 9).toUtc());
      expect(
        heatCellOf(todayArchived, const {}, today, today).label,
        'archived that day, not done',
      );
    });

    test('its average never says it starts next week', () {
      // Archived in the first week it had.
      final h = habit(
        added: DateTime(2026, 2, 16),
        archived: DateTime(2026, 2, 18, 12).toUtc(),
      );
      expect(
        averageLabel(weekCounts(h, march([]), today), archived: true),
        'No full week before it was archived.',
      );
    });

    test('unarchived: the gap counts as missed again', () {
      final back = heatCellOf(habit(), done, DateTime(2026, 3, 9), today);
      expect(back.state, HeatState.missed);
      expect(streakOf(habit(), done, today).count, 0);
    });
  });

  group('the best streak ever', () {
    test('nothing ticked: none', () {
      expect(bestStreakOf(habit(), const {}, today), (
        count: 0,
        inWeeks: false,
      ));
      expect(bestStreakOf(twiceAWeek, const {}, today), (
        count: 0,
        inWeeks: true,
      ));
    });

    test('the longest run, even when it’s over', () {
      final done = march([1, 2, 3, 4, 9, 10]);
      expect(bestStreakOf(habit(), done, today).count, 4);
      expect(streakOf(habit(), done, today).count, 2);
    });

    test('the run going now, when that’s the longest', () {
      expect(bestStreakOf(habit(), march([2, 8, 9, 10, 11]), today).count, 4);
      // (today still open takes nothing from it)
      expect(bestStreakOf(habit(), march([9, 10]), today).count, 2);
    });

    test('on chosen days: other days neither break it nor count', () {
      // Wed 25 Feb, (Fri 27 missed), Mon 2, Wed 4, Fri 6, Mon 9; and a
      // Tuesday, which isn't one of its days.
      final done = {
        ...february([25]),
        ...march([2, 3, 4, 6, 9]),
      };
      expect(bestStreakOf(monWedFri, done, today), (count: 4, inWeeks: false));
    });

    test('a number of times a week: the weeks in a row that reached it', () {
      expect(bestStreakOf(twiceAWeek, twiceDone, today), (
        count: 2,
        inWeeks: true,
      ));
      expect(streakOf(twiceAWeek, twiceDone, today).count, 1);
    });

    test('weeks follow the day the week starts on', () {
      // Saturday 28 February and Sunday 1 March: one week from Monday,
      // two from Sunday.
      final done = {
        ...february([28]),
        ...march([1]),
      };
      expect(bestStreakOf(twiceAWeek, done, today).count, 1);
      expect(
        bestStreakOf(twiceAWeek, done, today, weekStart: DateTime.sunday).count,
        0,
      );
    });

    test('runs through the weeks the clocks change', () {
      final spring = span(DateTime(2026, 3, 23), DateTime(2026, 3, 31));
      expect(bestStreakOf(habit(), spring, afterSpring).count, 9);
      expect(streakOf(habit(), spring, afterSpring).count, 9);
      final autumn = span(DateTime(2026, 10, 19), DateTime(2026, 10, 27));
      expect(bestStreakOf(habit(), autumn, afterAutumn).count, 9);
      expect(streakOf(habit(), autumn, afterAutumn).count, 9);
    });

    test('the days done that count: on chosen days, only those days', () {
      final done = march([9, 10, 11]);
      expect(countedDays(habit(), done), done);
      expect(countedDays(twiceAWeek, done), done);
      // (Tuesday the 10th isn't one of its days)
      expect(countedDays(monWedFri, done), march([9, 11]));
      expect(countedDays(monWedFri, const {}), isEmpty);
    });

    test('a streak as a figure', () {
      expect(streakFigure((count: 0, inWeeks: false)), '0 days');
      expect(streakFigure((count: 1, inWeeks: false)), '1 day');
      expect(streakFigure((count: 12, inWeeks: false)), '12 days');
      expect(streakFigure((count: 1, inWeeks: true)), '1 week');
      expect(streakFigure((count: 3, inWeeks: true)), '3 weeks');
    });
  });

  group('week by week', () {
    test('the last 8 weeks, oldest first, ending with this one', () {
      final counts = weekCounts(habit(), march([2, 3, 4, 9, 10]), today);
      expect(
        [for (final c in counts) dayKey(c.start)],
        [
          '2026-01-19',
          '2026-01-26',
          '2026-02-02',
          '2026-02-09',
          '2026-02-16',
          '2026-02-23',
          '2026-03-02',
          '2026-03-09',
        ],
      );
      expect([for (final c in counts) c.done], [0, 0, 0, 0, 0, 0, 3, 2]);
      expect(counts.every((c) => c.target == 7), isTrue);
      // (this week is still open)
      expect(
        [for (final c in counts) c.full],
        [true, true, true, true, true, true, true, false],
      );
    });

    test('nothing ticked: every week is empty', () {
      final counts = weekCounts(habit(), const {}, today, weeks: 3);
      expect([for (final c in counts) c.done], [0, 0, 0]);
    });

    test('weeks from before it started aren’t full weeks', () {
      // Added on Wednesday 25 February: the week of 2 March is its first
      // whole one (the one it started in isn't).
      final h = habit(added: DateTime(2026, 2, 25));
      expect(
        [for (final c in weekCounts(h, const {}, today)) c.full],
        [false, false, false, false, false, false, true, false],
      );
      // Added on a Monday: that week is whole.
      expect(
        [
          for (final c in weekCounts(
            habit(added: DateTime(2026, 2, 23)),
            const {},
            today,
          ))
            c.full,
        ],
        [false, false, false, false, false, true, true, false],
      );
    });

    test('on chosen days: only those days count, of how many there are', () {
      final counts = weekCounts(monWedFri, march([2, 3, 4, 9]), today);
      expect((counts[6].done, counts[6].target), (2, 3));
      expect((counts[7].done, counts[7].target), (1, 3));
    });

    test('a number of times a week: can be done more often than meant', () {
      final counts = weekCounts(
        twiceAWeek,
        march([2, 3, 4, 5, 6]),
        today,
        weeks: 2,
      );
      expect((counts[0].done, counts[0].target), (5, 2));
    });

    test('weeks follow the day the week starts on', () {
      // Sunday 8 March: last week from Monday, this week from Sunday.
      final done = march([8]);
      final monday = weekCounts(habit(), done, today, weeks: 2);
      expect([for (final c in monday) c.done], [1, 0]);
      final sunday = weekCounts(
        habit(),
        done,
        today,
        weeks: 2,
        weekStart: DateTime.sunday,
      );
      expect(
        [for (final c in sunday) dayKey(c.start)],
        ['2026-03-01', '2026-03-08'],
      );
      expect([for (final c in sunday) c.done], [0, 1]);
    });

    test('the weeks the clocks change are whole weeks', () {
      final spring = weekCounts(
        habit(),
        span(DateTime(2026, 3, 23), DateTime(2026, 3, 31)),
        afterSpring,
        weeks: 3,
      );
      expect(
        [for (final c in spring) dayKey(c.start)],
        ['2026-03-16', '2026-03-23', '2026-03-30'],
      );
      expect([for (final c in spring) c.done], [0, 7, 2]);
      final autumn = weekCounts(
        habit(),
        span(DateTime(2026, 10, 19), DateTime(2026, 10, 27)),
        afterAutumn,
        weeks: 3,
      );
      expect(
        [for (final c in autumn) dayKey(c.start)],
        ['2026-10-12', '2026-10-19', '2026-10-26'],
      );
      expect([for (final c in autumn) c.done], [0, 7, 2]);
      for (final c in [...spring, ...autumn]) {
        expect(c.start, c.start.startOfDay);
      }
    });

    test('the average is over the full weeks', () {
      // Added on a Monday: 2 in its first week, 3 in the next; this week
      // isn't in it.
      final h = habit(added: DateTime(2026, 2, 23));
      final counts = weekCounts(h, {
        ...february([23, 24]),
        ...march([2, 3, 4, 9, 10, 11]),
      }, today);
      expect(averagePerWeek(counts), 2.5);
      expect(
        averageLabel(counts),
        'On average 2.5 of 7 a week, over the last 2 full weeks.',
      );
    });

    test('the week it started part-way through isn’t in the average', () {
      // Added on Wednesday 25 February: its 2 days that week don't pull
      // the average down.
      final h = habit(added: DateTime(2026, 2, 25));
      final counts = weekCounts(h, {
        ...february([25, 26]),
        ...march([2, 3, 4, 9, 10, 11]),
      }, today);
      expect(averagePerWeek(counts), 3);
      expect(
        averageLabel(counts),
        'On average 3 of 7 a week, over the last full week.',
      );
    });

    test('added on a Saturday and never missed: 7 of 7, once there’s a '
        'whole week', () {
      final h = habit(added: DateTime(2026, 2, 28));
      final done = span(DateTime(2026, 2, 28), DateTime(2026, 3, 10));
      // That weekend: no average yet (not "2 of 7"), and not next week
      // either: its first whole week only starts then.
      final weekend = weekCounts(h, done, DateTime(2026, 3, 1));
      expect(averagePerWeek(weekend), isNull);
      expect(
        averageLabel(weekend),
        'No full week yet: the average starts once its first whole week '
        'is over.',
      );
      // All of the week after, its first whole one, still open: next week.
      for (final day in [DateTime(2026, 3, 2), DateTime(2026, 3, 8)]) {
        final open = weekCounts(h, done, day);
        expect(averagePerWeek(open), isNull);
        expect(
          averageLabel(open),
          'No full week yet: the average starts next week.',
        );
      }
      // The Monday after that: there it is.
      expect(
        averageLabel(weekCounts(h, done, DateTime(2026, 3, 9))),
        'On average 7 of 7 a week, over the last full week.',
      );
      final counts = weekCounts(h, done, today);
      expect(
        [for (final c in counts.skip(5)) (c.done, c.full)],
        [(2, false), (7, true), (2, false)],
      );
      expect(
        averageLabel(counts),
        'On average 7 of 7 a week, over the last full week.',
      );
    });

    test('a number of times a week, added on a Saturday: its weekend isn’t '
        'a week', () {
      final h = habit(
        schedule: HabitSchedule.weekly,
        timesPerWeek: 3,
        added: DateTime(2026, 2, 28),
      );
      final done = {
        ...february([28]),
        ...march([1, 2, 3, 4]),
      };
      expect(averagePerWeek(weekCounts(h, done, DateTime(2026, 3, 4))), isNull);
      expect(
        averageLabel(weekCounts(h, done, today)),
        'On average 3 of 3 a week, over the last full week.',
      );
    });

    test(
      'a whole average has no decimals; one week is "the last full week"',
      () {
        final h = habit(added: DateTime(2026, 3, 2));
        final counts = weekCounts(h, march([2, 3, 4]), today);
        expect(averagePerWeek(counts), 3);
        expect(
          averageLabel(counts),
          'On average 3 of 7 a week, over the last full week.',
        );
      },
    );

    test('no full week yet: it says so', () {
      final counts = weekCounts(
        habit(added: DateTime(2026, 3, 10)),
        march([10]),
        today,
      );
      expect(averagePerWeek(counts), isNull);
      // (added on the Tuesday: this week isn't its first whole one)
      expect(
        averageLabel(counts),
        'No full week yet: the average starts once its first whole week '
        'is over.',
      );
      // Added on the Monday: this week is, and next week it's over.
      expect(
        averageLabel(
          weekCounts(habit(added: DateTime(2026, 3, 9)), march([10]), today),
        ),
        'No full week yet: the average starts next week.',
      );
    });
  });

  group('the calendar', () {
    HeatCell cell(Habit h, Set<String> done, DateTime day) =>
        heatCellOf(h, done, day, today);

    test('a daily habit: done, missed, today, to come', () {
      final done = march([10]);
      expect(cell(habit(), done, DateTime(2026, 3, 10)), (
        day: DateTime(2026, 3, 10),
        state: HeatState.done,
        label: 'done',
        canTick: true,
      ));
      final missed = cell(habit(), done, DateTime(2026, 3, 9));
      expect(
        (missed.state, missed.label, missed.canTick),
        (HeatState.missed, 'missed', true),
      );
      final open = cell(habit(), done, today);
      expect(
        (open.state, open.label, open.canTick),
        (HeatState.open, 'not done yet', true),
      );
      final next = cell(habit(), done, DateTime(2026, 3, 12));
      expect(
        (next.state, next.label, next.canTick),
        (HeatState.upcoming, 'still to come', false),
      );
    });

    test('nothing ticked: its days since it was added are missed', () {
      final h = habit(added: DateTime(2026, 3, 9));
      expect(cell(h, const {}, DateTime(2026, 3, 9)).state, HeatState.missed);
      expect(cell(h, const {}, DateTime(2026, 3, 10)).state, HeatState.missed);
    });

    test('days before it started aren’t missed, but can be ticked', () {
      final h = habit(added: DateTime(2026, 3, 9));
      final before = cell(h, const {}, DateTime(2026, 3, 6));
      expect(
        (before.state, before.label, before.canTick),
        (HeatState.off, 'before it started', true),
      );
      // Ticked: that day is done, and the days between it and the day it
      // was added still aren't missed.
      final done = march([6]);
      expect(cell(h, done, DateTime(2026, 3, 6)).state, HeatState.done);
      final between = cell(h, done, DateTime(2026, 3, 7));
      expect(
        (between.state, between.label),
        (HeatState.off, 'before it started'),
      );
    });

    test('on chosen days: other days can’t be ticked, only unticked', () {
      final tuesday = DateTime(2026, 3, 10);
      final off = cell(monWedFri, const {}, tuesday);
      expect(
        (off.state, off.label, off.canTick),
        (HeatState.off, 'not one of its days', false),
      );
      // (also when it's still to come)
      final later = cell(monWedFri, const {}, DateTime(2026, 3, 17));
      expect((later.state, later.canTick), (HeatState.off, false));
      // A tick left from before its days were changed.
      final left = cell(monWedFri, march([10]), tuesday);
      expect((left.state, left.canTick), (HeatState.done, true));
      expect(
        cell(monWedFri, const {}, DateTime(2026, 3, 9)).state,
        HeatState.missed,
      );
      expect(
        cell(monWedFri, const {}, DateTime(2026, 3, 13)).state,
        HeatState.upcoming,
      );
    });

    test('a number of times a week: a day not done isn’t missed', () {
      final not = cell(twiceAWeek, march([9]), DateTime(2026, 3, 10));
      expect(
        (not.state, not.label, not.canTick),
        (HeatState.off, 'not done', true),
      );
      expect(cell(twiceAWeek, march([9]), today).state, HeatState.off);
      expect(
        cell(twiceAWeek, march([9]), DateTime(2026, 3, 9)).state,
        HeatState.done,
      );
    });

    test('archived: no day can be ticked or unticked; what it was stays', () {
      final h = habit(archived: DateTime(2026, 3, 10));
      final done = march([9]);
      final ticked = cell(h, done, DateTime(2026, 3, 9));
      expect((ticked.state, ticked.canTick), (HeatState.done, false));
      final missed = cell(h, done, DateTime(2026, 3, 6));
      expect((missed.state, missed.canTick), (HeatState.missed, false));
      expect(cell(h, done, today).canTick, isFalse);
      expect(
        heatCells(
          h,
          done,
          DateTime(2026, 3, 1),
          today,
          today,
        ).where((c) => c.canTick),
        isEmpty,
      );
    });

    test('a range of days, a cell each', () {
      final cells = heatCells(
        habit(),
        march([9]),
        DateTime(2026, 3, 9),
        DateTime(2026, 3, 15),
        today,
      );
      expect(
        [for (final c in cells) dayKey(c.day)],
        [
          for (var d = 9; d <= 15; d++)
            '2026-03-${d.toString().padLeft(2, '0')}',
        ],
      );
      expect(
        [for (final c in cells) c.state],
        [
          HeatState.done,
          HeatState.missed,
          HeatState.open,
          HeatState.upcoming,
          HeatState.upcoming,
          HeatState.upcoming,
          HeatState.upcoming,
        ],
      );
    });

    test('a range through the days the clocks change skips none', () {
      final spring = heatCells(
        habit(),
        const {},
        DateTime(2026, 3, 27),
        DateTime(2026, 3, 31),
        afterSpring,
      );
      expect(
        [for (final c in spring) dayKey(c.day)],
        ['2026-03-27', '2026-03-28', '2026-03-29', '2026-03-30', '2026-03-31'],
      );
      final autumn = heatCells(
        habit(),
        const {},
        DateTime(2026, 10, 23),
        DateTime(2026, 10, 27),
        afterAutumn,
      );
      expect(
        [for (final c in autumn) dayKey(c.day)],
        ['2026-10-23', '2026-10-24', '2026-10-25', '2026-10-26', '2026-10-27'],
      );
    });

    test('26 weeks in columns, ending with this week', () {
      final weeks = heatmapWeeks(habit(), march([10]), today);
      expect(weeks.length, 26);
      expect(weeks.every((w) => w.length == 7), isTrue);
      expect(dayKey(weeks.first.first.day), '2025-09-15');
      expect(dayKey(weeks.last.first.day), '2026-03-09');
      expect(dayKey(weeks.last.last.day), '2026-03-15');
      expect(weeks.last[1].state, HeatState.done);
      expect(heatmapWeeks(habit(), const {}, today, weeks: 4).length, 4);
    });

    test('the first row is the day the week starts on', () {
      final weeks = heatmapWeeks(
        habit(),
        const {},
        today,
        weekStart: DateTime.sunday,
      );
      expect(
        weeks.every((w) => w.first.day.weekday == DateTime.sunday),
        isTrue,
      );
      expect(dayKey(weeks.last.first.day), '2026-03-08');
    });

    test('every day once, through the weeks the clocks change', () {
      for (final day in [afterSpring, afterAutumn]) {
        final cells = [
          for (final w in heatmapWeeks(habit(), const {}, day)) ...w,
        ];
        expect({for (final c in cells) dayKey(c.day)}.length, 182);
        for (var i = 1; i < cells.length; i++) {
          final before = cells[i - 1].day;
          expect(
            cells[i].day,
            DateTime(before.year, before.month, before.day + 1),
          );
        }
        expect(cells.where((c) => c.day.isSameDay(day)).length, 1);
      }
    });

    test('a month is named over its first week', () {
      final weeks = heatmapWeeks(habit(), const {}, today);
      final marks = monthMarks([for (final w in weeks) w.first.day]);
      // (September's two weeks leave no room for its name before October)
      expect([for (final m in marks) m.column], [2, 6, 11, 15, 19, 23]);
      expect([for (final m in marks) m.month.month], [10, 11, 12, 1, 2, 3]);
    });

    test('the first column is named when the next month is far enough', () {
      final marks = monthMarks([
        for (var i = 0; i < 6; i++) DateTime(2026, 3, 2 + 7 * i),
      ]);
      expect([for (final m in marks) m.column], [0, 4]);
      expect(
        [for (final m in marks) m.month],
        [DateTime(2026, 3), DateTime(2026, 4)],
      );
    });
  });

  group('lately', () {
    test('nothing ticked: none of its days, today not held against it', () {
      expect(recentCompletion(habit(), const {}, today), (
        done: 0,
        of: 29,
        inWeeks: false,
      ));
    });

    test('the last 30 days, today once it’s done', () {
      expect(recentCompletion(habit(), march([9, 10, 11]), today), (
        done: 3,
        of: 30,
        inWeeks: false,
      ));
      // (the 31st day back isn't in it)
      expect(recentCompletion(habit(), february([9, 10]), today), (
        done: 1,
        of: 29,
        inWeeks: false,
      ));
    });

    test('only since it started', () {
      final h = habit(added: DateTime(2026, 3, 5));
      expect(recentCompletion(h, march([9, 10]), today), (
        done: 2,
        of: 6,
        inWeeks: false,
      ));
    });

    test('on chosen days: of those days', () {
      // 12 Mondays, Wednesdays and Fridays from 11 February to 9 March.
      expect(recentCompletion(monWedFri, march([2, 3, 4, 6, 9]), today), (
        done: 4,
        of: 12,
        inWeeks: false,
      ));
    });

    test('a number of times a week: the last 4 full weeks that reached '
        'it', () {
      expect(recentCompletion(twiceAWeek, twiceDone, today), (
        done: 2,
        of: 4,
        inWeeks: true,
      ));
      expect(recentCompletion(twiceAWeek, const {}, today), (
        done: 0,
        of: 4,
        inWeeks: true,
      ));
    });

    test('a number of times a week: only the whole weeks since it '
        'started', () {
      const weekly = HabitSchedule.weekly;
      // Added on Monday 2 March: last week is its one whole week.
      expect(
        recentCompletion(
          habit(schedule: weekly, added: DateTime(2026, 3, 2)),
          const {},
          today,
        ),
        (done: 0, of: 1, inWeeks: true),
      );
      // Added on the Wednesday: that week isn't one.
      expect(
        recentCompletion(
          habit(schedule: weekly, added: DateTime(2026, 3, 4)),
          const {},
          today,
        ),
        (done: 0, of: 0, inWeeks: true),
      );
    });

    test('a number of times a week, added on a Saturday: no week yet, '
        'then its first whole one', () {
      final h = habit(
        schedule: HabitSchedule.weekly,
        timesPerWeek: 3,
        added: DateTime(2026, 2, 28),
      );
      final done = {
        ...february([28]),
        ...march([1, 2, 3, 4]),
      };
      // (not "0 of 1 weeks on target")
      expect(recentCompletion(h, done, DateTime(2026, 3, 4)), (
        done: 0,
        of: 0,
        inWeeks: true,
      ));
      expect(recentCompletion(h, done, today), (done: 1, of: 1, inWeeks: true));
    });

    test('weeks follow the day the week starts on', () {
      final done = {
        ...february([28]),
        ...march([1]),
      };
      expect(recentCompletion(twiceAWeek, done, today).done, 1);
      expect(
        recentCompletion(
          twiceAWeek,
          done,
          today,
          weekStart: DateTime.sunday,
        ).done,
        0,
      );
    });

    test('30 days through the days the clocks change', () {
      expect(
        recentCompletion(
          habit(),
          span(DateTime(2026, 3, 3), DateTime(2026, 3, 31)),
          afterSpring,
        ),
        (done: 29, of: 29, inWeeks: false),
      );
      expect(
        recentCompletion(
          habit(),
          span(DateTime(2026, 9, 29), DateTime(2026, 10, 27)),
          afterAutumn,
        ),
        (done: 29, of: 29, inWeeks: false),
      );
    });
  });

  group('the page summary', () {
    HabitEntry entry(Habit h, Set<String> done) => (habit: h, done: done);
    final gym = habit(id: 'gym');
    final reading = habit(
      id: 'reading',
      name: 'Reading',
      schedule: HabitSchedule.weekly,
      timesPerWeek: 2,
    );
    final boxing = habit(
      id: 'boxing',
      name: 'Boxing',
      schedule: HabitSchedule.custom,
      weekdayMask: maskOf([1, 3, 5]),
    );
    final yoga = habit(
      id: 'yoga',
      name: 'Yoga',
      schedule: HabitSchedule.custom,
      weekdayMask: maskOf([2, 4]),
    );

    test('no habits: nothing due, no streak', () {
      final s = habitsSummary(const [], today);
      expect((s.doneToday, s.dueToday, s.weekDone, s.weekTarget), (0, 0, 0, 0));
      expect(s.streakHabit, isNull);
      expect(percentLabel(s.weekDone, s.weekTarget), '–');
    });

    test('habits with nothing ticked: due, none done, no streak', () {
      final s = habitsSummary([
        entry(gym, const {}),
        entry(reading, const {}),
      ], today);
      expect((s.doneToday, s.dueToday, s.weekDone, s.weekTarget), (0, 2, 0, 9));
      expect(s.streakHabit, isNull);
      expect(percentLabel(s.weekDone, s.weekTarget), '0%');
    });

    test('today, this week and the longest streak', () {
      final s = habitsSummary([
        // Due, not done; 2 of 7 this week; 3 days in a row.
        entry(gym, march([8, 9, 10])),
        // Due (1 of 2 so far), not done; last week reached 2: 1 week.
        entry(reading, march([3, 5, 9])),
        // Due and done; 2 of 3; 2 days in a row.
        entry(boxing, march([9, 11])),
        // Not a Wednesday habit; 0 of 2.
        entry(yoga, const {}),
      ], today);
      expect((s.doneToday, s.dueToday), (1, 3));
      expect((s.weekDone, s.weekTarget), (5, 14));
      expect(percentLabel(s.weekDone, s.weekTarget), '36%');
      // (a week is longer than 3 days)
      expect(s.streakHabit, reading);
      expect(s.streak, (count: 1, inWeeks: true));
    });

    test('a number of times a week is due until the week reaches it', () {
      final reached = habitsSummary([
        entry(reading, march([9, 10])),
      ], today);
      expect((reached.doneToday, reached.dueToday), (0, 0));
      final today2 = habitsSummary([
        entry(reading, march([9, 11])),
      ], today);
      expect((today2.doneToday, today2.dueToday), (1, 1));
    });

    test('done more often than meant doesn’t make up for another', () {
      final s = habitsSummary([
        entry(reading, march([9, 10, 11])),
        entry(gym, const {}),
      ], today);
      expect((s.weekDone, s.weekTarget), (2, 9));
    });

    test('a tick on a day that isn’t one of its days doesn’t count', () {
      // (Yoga, ticked on a Wednesday)
      final s = habitsSummary([
        entry(yoga, march([11])),
      ], today);
      expect((s.doneToday, s.dueToday, s.weekDone), (0, 0, 0));
    });

    test('equal streaks: the first in the list', () {
      final other = habit(id: 'other', name: 'Other');
      final s = habitsSummary([
        entry(gym, march([10])),
        entry(other, march([10])),
      ], today);
      expect(s.streakHabit, gym);
      expect(s.streak, (count: 1, inWeeks: false));
    });

    test('the week follows the day the week starts on', () {
      final entries = [
        entry(gym, march([8])),
      ];
      expect(habitsSummary(entries, today).weekDone, 0);
      expect(
        habitsSummary(entries, today, weekStart: DateTime.sunday).weekDone,
        1,
      );
    });

    test('started this week: asked only for the days it has had', () {
      // Added on Tuesday 10 March: Tuesday to Sunday.
      final daily = habit(added: DateTime(2026, 3, 10));
      var s = habitsSummary([
        entry(daily, march([10])),
      ], today);
      expect((s.weekDone, s.weekTarget), (1, 6));
      // Mondays, Wednesdays and Fridays: Wednesday and Friday are left.
      final days = habit(
        schedule: HabitSchedule.custom,
        weekdayMask: maskOf([1, 3, 5]),
        added: DateTime(2026, 3, 10),
      );
      s = habitsSummary([
        entry(days, march([11])),
      ], today);
      expect((s.weekDone, s.weekTarget), (1, 2));
      // Ticked on the Monday, before it was added: it started then.
      s = habitsSummary([
        entry(daily, march([9, 10])),
      ], today);
      expect((s.weekDone, s.weekTarget), (2, 7));
    });

    test('a number of times a week that started this week isn’t in the '
        'week’s figure', () {
      HabitEntry weekly(DateTime added) => entry(
        habit(schedule: HabitSchedule.weekly, timesPerWeek: 2, added: added),
        march([10, 11]),
      );
      var s = habitsSummary([weekly(DateTime(2026, 3, 10))], today);
      expect((s.weekDone, s.weekTarget, s.weekWaiting), (0, 0, 1));
      // (still due, and done, today)
      expect((s.doneToday, s.dueToday), (1, 1));
      // Added on the Monday: the week is whole.
      s = habitsSummary([weekly(DateTime(2026, 3, 9))], today);
      expect((s.weekDone, s.weekTarget, s.weekWaiting), (2, 2, 0));
      // Next to a daily habit: the week's figure is the daily one's.
      s = habitsSummary([
        weekly(DateTime(2026, 3, 10)),
        entry(gym, march([9])),
      ], today);
      expect((s.weekDone, s.weekTarget, s.weekWaiting), (1, 7, 1));
    });

    test('archived habits aren’t in it', () {
      final archived = habit(
        id: 'old',
        name: 'Old',
        archived: DateTime(2026, 3, 2),
      );
      // (done today, and the longest streak by far, but archived)
      final s = habitsSummary([
        entry(gym, march([10])),
        entry(archived, {
          ...february([for (var d = 1; d <= 28; d++) d]),
          ...march([for (var d = 1; d <= 11; d++) d]),
        }),
      ], today);
      expect((s.doneToday, s.dueToday), (0, 1));
      expect((s.weekDone, s.weekTarget, s.weekWaiting), (1, 7, 0));
      expect(s.streakHabit, gym);
      expect(s.streak, (count: 1, inWeeks: false));
      // Only archived ones: as if there were none.
      final none = habitsSummary([
        entry(archived, march([11])),
      ], today);
      expect((none.doneToday, none.dueToday, none.weekTarget), (0, 0, 0));
      expect(none.streakHabit, isNull);
    });

    test('a share as a percentage', () {
      expect(percentLabel(24, 28), '86%');
      expect(percentLabel(4, 4), '100%');
      expect(percentLabel(0, 0), '–');
    });
  });

  group('completion over a window', () {
    // The 7 days Thursday 5 to Wednesday 11 March.
    final from = DateTime(2026, 3, 5);

    test('the last 30 days and 4 full weeks are the Habits page figure', () {
      final cases = <(Habit, Set<String>)>[
        (habit(), march([9, 10, 11])),
        (habit(), february([9, 10])),
        (habit(added: DateTime(2026, 3, 5)), march([9, 10])),
        (monWedFri, march([2, 3, 4, 6, 9])),
        (twiceAWeek, twiceDone),
        (twiceAWeek, const {}),
        (
          habit(archived: DateTime(2026, 2, 20, 21, 30).toUtc()),
          span(DateTime(2026, 2, 10), DateTime(2026, 2, 20)),
        ),
      ];
      for (final (h, done) in cases) {
        final end = habitEnd(h, today);
        expect(
          completionOver(
            h,
            done,
            end,
            from: DateTime(end.year, end.month, end.day - 29),
            fullWeeks: 4,
          ),
          recentCompletion(h, done, today),
          reason: '${h.schedule} $done',
        );
      }
    });

    test('every day from the first day to today, both included', () {
      expect(
        completionOver(
          habit(),
          march([5, 6, 9, 10, 11]),
          today,
          from: from,
          fullWeeks: 1,
        ),
        (done: 5, of: 7, inWeeks: false),
      );
      // A tick the day before the window isn't in it.
      expect(
        completionOver(
          habit(),
          march([4, 5, 6, 9, 10, 11]),
          today,
          from: from,
          fullWeeks: 1,
        ),
        (done: 5, of: 7, inWeeks: false),
      );
    });

    test('today counts only once it is done', () {
      expect(
        completionOver(
          habit(),
          march([5, 6, 7, 8, 9, 10]),
          today,
          from: from,
          fullWeeks: 1,
        ),
        (done: 6, of: 6, inWeeks: false),
      );
    });

    test('from the day it was added; a tick before that counts as done', () {
      final h = habit(added: DateTime(2026, 3, 8));
      expect(
        completionOver(h, march([9, 11]), today, from: from, fullWeeks: 1),
        (done: 2, of: 4, inWeeks: false),
      );
      expect(
        completionOver(h, march([6, 9, 11]), today, from: from, fullWeeks: 1),
        (done: 3, of: 5, inWeeks: false),
      );
    });

    test('on chosen days: only those days', () {
      // Fri 6, Mon 9 and Wed 11 (today, open); Saturday's tick isn't one.
      expect(
        completionOver(
          monWedFri,
          march([6, 7, 9]),
          today,
          from: from,
          fullWeeks: 1,
        ),
        (done: 2, of: 2, inWeeks: false),
      );
    });

    test('archived: up to the day it was archived, that day only if done', () {
      final h = habit(archived: DateTime(2026, 3, 7, 21).toUtc());
      expect(
        completionOver(h, march([5, 6]), today, from: from, fullWeeks: 1),
        (done: 2, of: 2, inWeeks: false),
      );
      expect(
        completionOver(h, march([5, 6, 7]), today, from: from, fullWeeks: 1),
        (done: 3, of: 3, inWeeks: false),
      );
      // Archived before the window: nothing in it.
      expect(
        completionOver(
          habit(archived: DateTime(2026, 2, 20, 21).toUtc()),
          february([18, 19, 20]),
          today,
          from: from,
          fullWeeks: 1,
        ),
        (done: 0, of: 0, inWeeks: false),
      );
    });

    test('a number of times a week: the full weeks before this one', () {
      // Last week (2 March) had one tick of two.
      expect(
        completionOver(twiceAWeek, twiceDone, today, from: from, fullWeeks: 1),
        (done: 0, of: 1, inWeeks: true),
      );
      // Eleven weeks back reaches 22 December; it was added on 1 January,
      // so the weeks of 22 and 29 December aren't its own (not reached).
      expect(
        completionOver(twiceAWeek, twiceDone, today, from: from, fullWeeks: 11),
        (done: 2, of: 9, inWeeks: true),
      );
    });

    test('a number of times a week, archived: the weeks before the week it '
        'was archived', () {
      final h = habit(
        schedule: HabitSchedule.weekly,
        timesPerWeek: 2,
        archived: DateTime(2026, 2, 25, 9).toUtc(),
      );
      // 2 March and 23 February aren't in it; 16 Feb reached, 9 Feb not.
      expect(completionOver(h, twiceDone, today, from: from, fullWeeks: 4), (
        done: 1,
        of: 2,
        inWeeks: true,
      ));
    });

    test('a week through the days the clocks change has seven days', () {
      // (Only a machine in such a zone can fail this; on UTC it passes.)
      expect(
        completionOver(
          habit(),
          span(DateTime(2026, 3, 25), DateTime(2026, 3, 31)),
          DateTime(2026, 3, 31),
          from: DateTime(2026, 3, 25),
          fullWeeks: 1,
        ),
        (done: 7, of: 7, inWeeks: false),
      );
      expect(
        completionOver(
          habit(),
          span(DateTime(2026, 10, 21), DateTime(2026, 10, 27)),
          DateTime(2026, 10, 27),
          from: DateTime(2026, 10, 21),
          fullWeeks: 1,
        ),
        (done: 7, of: 7, inWeeks: false),
      );
    });
  });
}
