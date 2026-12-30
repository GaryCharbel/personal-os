import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/habits/application/habit_draft.dart';
import 'package:personal_os/features/habits/application/habits.dart';

Habit habit({
  HabitSchedule schedule = HabitSchedule.daily,
  int timesPerWeek = 3,
  int weekdayMask = 127,
  DateTime? archived,
}) {
  final at = DateTime(2026);
  return Habit(
    id: 'h',
    createdAt: at,
    updatedAt: at,
    name: 'Gym',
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

void main() {
  // Wednesday 11 March 2026; its week is Monday 9 to Sunday 15.
  final today = DateTime(2026, 3, 11);
  Set<String> days(List<int> marchDays) => {
    for (final d in marchDays) dayKey(DateTime(2026, 3, d)),
  };

  test('days and masks', () {
    expect(weekdaysOf(maskOf([1, 3, 5])), [1, 3, 5]);
    expect(weekdaysOf(127), [1, 2, 3, 4, 5, 6, 7]);
    expect(maskOf(const []), 0);
  });

  test('the schedule in short, for a row: a number of times a week as '
      '"3×/week"', () {
    expect(
      scheduleShort(habit(schedule: HabitSchedule.weekly, timesPerWeek: 3)),
      '3×/week',
    );
    expect(
      scheduleShort(habit(schedule: HabitSchedule.weekly, timesPerWeek: 1)),
      '1×/week',
    );
    expect(scheduleShort(habit()), 'Every day');
    expect(
      scheduleShort(
        habit(schedule: HabitSchedule.custom, weekdayMask: maskOf([1, 3, 5])),
      ),
      'Mon, Wed, Fri',
    );
  });

  test('the schedule in words', () {
    expect(scheduleLabel(habit()), 'Every day');
    expect(
      scheduleLabel(habit(schedule: HabitSchedule.weekly, timesPerWeek: 1)),
      'Once a week',
    );
    expect(
      scheduleLabel(habit(schedule: HabitSchedule.weekly, timesPerWeek: 2)),
      'Twice a week',
    );
    expect(
      scheduleLabel(habit(schedule: HabitSchedule.weekly, timesPerWeek: 4)),
      '4 times a week',
    );
    // (in weeks, like its streak: not "Every day")
    expect(
      scheduleLabel(habit(schedule: HabitSchedule.weekly, timesPerWeek: 7)),
      '7 times a week',
    );
    expect(
      scheduleLabel(
        habit(schedule: HabitSchedule.custom, weekdayMask: maskOf([1, 3, 5])),
      ),
      'Mon, Wed, Fri',
    );
    expect(
      scheduleLabel(habit(schedule: HabitSchedule.custom, weekdayMask: 127)),
      'Every day',
    );
    // Three or more days in a row are a range; fewer stay a list.
    String chosen(List<int> days) => scheduleLabel(
      habit(schedule: HabitSchedule.custom, weekdayMask: maskOf(days)),
    );
    expect(chosen([1, 2, 3, 4, 5]), 'Mon–Fri');
    expect(chosen([1, 2, 3, 4, 5, 6]), 'Mon–Sat');
    expect(chosen([1, 2, 3, 5]), 'Mon–Wed, Fri');
    expect(chosen([1, 3, 4, 5, 6]), 'Mon, Wed–Sat');
    expect(chosen([1, 2, 3, 5, 6, 7]), 'Mon–Wed, Fri–Sun');
    expect(chosen([6, 7]), 'Sat, Sun');
    expect(chosen([1, 2, 4, 5]), 'Mon, Tue, Thu, Fri');
    expect(chosen([2, 4]), 'Tue, Thu');
    expect(chosen([3]), 'Wed');
  });

  test('how many times a week it is meant to be done', () {
    expect(weekTarget(habit()), 7);
    expect(
      weekTarget(habit(schedule: HabitSchedule.weekly, timesPerWeek: 4)),
      4,
    );
    expect(
      weekTarget(
        habit(schedule: HabitSchedule.custom, weekdayMask: maskOf([6, 7])),
      ),
      2,
    );
  });

  group('a daily streak', () {
    test('the days done in a row up to today', () {
      expect(streakOf(habit(), days([9, 10, 11]), today), (
        count: 3,
        inWeeks: false,
      ));
    });

    test('today still open doesn’t break it, and isn’t counted', () {
      expect(streakOf(habit(), days([9, 10]), today).count, 2);
    });

    test('a missed day ends it', () {
      expect(streakOf(habit(), days([7, 8, 10, 11]), today).count, 2);
      expect(streakOf(habit(), days([7, 8, 9]), today).count, 0);
      expect(streakOf(habit(), const {}, today).count, 0);
    });

    test('it runs across months', () {
      final done = {for (var i = 0; i < 40; i++) dayKey(today.addDays(-i))};
      expect(streakOf(habit(), done, today).count, 40);
    });
  });

  group('a streak on chosen days', () {
    final monWedFri = habit(
      schedule: HabitSchedule.custom,
      weekdayMask: maskOf([1, 3, 5]),
    );
    test('the days in between don’t break it', () {
      // Fri 6, Mon 9, Wed 11.
      expect(streakOf(monWedFri, days([6, 9, 11]), today).count, 3);
    });

    test('a scheduled day missed ends it', () {
      // (Mon 9 missed)
      expect(streakOf(monWedFri, days([6, 11]), today).count, 1);
    });

    test('a day that isn’t one of its days adds nothing', () {
      // (Tue 10 isn't scheduled)
      expect(streakOf(monWedFri, days([10, 11]), today).count, 1);
      expect(isScheduledOn(monWedFri, DateTime(2026, 3, 10)), isFalse);
    });
  });

  group('a streak by week', () {
    final twice = habit(schedule: HabitSchedule.weekly, timesPerWeek: 2);
    test('the weeks in a row that reached the number', () {
      // Last week (2–8): 3 and 5; the week before (23 Feb–1 Mar): 1 Mar
      // and 28 Feb.
      final done = {
        ...days([1, 3, 5]),
        dayKey(DateTime(2026, 2, 28)),
      };
      expect(streakOf(twice, done, today), (count: 2, inWeeks: true));
    });

    test('this week counts once it reaches the number', () {
      expect(streakOf(twice, days([3, 5, 9, 11]), today).count, 2);
      // (not there yet: last week still stands)
      expect(streakOf(twice, days([3, 5, 9]), today).count, 1);
    });

    test('a week that fell short ends it', () {
      expect(streakOf(twice, days([3]), today).count, 0);
    });

    test('weeks can start on Sunday', () {
      // Sun 8 and Mon 9 are one week when weeks start on Sunday.
      expect(
        streakOf(twice, days([8, 9]), today, weekStart: DateTime.sunday).count,
        1,
      );
      expect(streakOf(twice, days([8, 9]), today).count, 0);
    });
  });

  test('the streak in words', () {
    expect(streakLabel((count: 0, inWeeks: false)), 'No streak yet');
    expect(streakLabel((count: 1, inWeeks: false)), '1-day streak');
    expect(streakLabel((count: 12, inWeeks: false)), '12-day streak');
    expect(streakLabel((count: 3, inWeeks: true)), '3-week streak');
  });

  test('done this week: what counts for the habit', () {
    expect(doneThisWeek(habit(), days([8, 9, 11, 15, 16]), today), 3);
    expect(
      doneThisWeek(
        habit(),
        days([8, 9, 11, 15]),
        today,
        weekStart: DateTime.sunday,
      ),
      3,
    );
    // On chosen days, a tick left on another day isn't one of them.
    final monWedFri = habit(
      schedule: HabitSchedule.custom,
      weekdayMask: maskOf([1, 3, 5]),
    );
    expect(doneThisWeek(monWedFri, days([9, 10, 11, 12]), today), 2);
  });

  group('HabitDraft', () {
    const fresh = HabitDraft.fresh(LifeEnvironment.personal);
    test('needs a name, not too long', () {
      expect(fresh.problem, contains('name'));
      expect(fresh.copyWith(name: 'Gym').problem, isNull);
      expect(
        fresh.copyWith(name: 'x' * 121).problem,
        allOf(contains('121'), contains('at most 120')),
      );
    });

    test('chosen days need at least one day', () {
      final d = fresh.copyWith(
        name: 'Gym',
        schedule: HabitSchedule.custom,
        weekdays: {},
      );
      expect(d.problem, contains('at least one day'));
      expect(d.toggleWeekday(3).problem, isNull);
      expect(d.toggleWeekday(3).toggleWeekday(3).weekdays, isEmpty);
    });

    test('of a habit', () {
      final d = HabitDraft.of(
        habit(schedule: HabitSchedule.custom, weekdayMask: maskOf([2, 4])),
      );
      expect(d.weekdays, {2, 4});
      expect(d.schedule, HabitSchedule.custom);
      expect(d.name, 'Gym');
    });
  });

  group('archived habits on the page', () {
    final archivedOn = DateTime(2026, 3, 2);
    HabitEntry entry(String id, {bool archived = false}) => (
      habit: habit(
        archived: archived ? archivedOn : null,
      ).copyWith(id: id, name: id),
      done: const <String>{},
    );
    List<String> ids(List<HabitEntry> list) => [
      for (final e in list) e.habit.id,
    ];

    test('whether a habit is archived', () {
      expect(isArchived(habit()), isFalse);
      expect(isArchived(habit(archived: archivedOn)), isTrue);
    });

    test('hidden: only the active ones, and how many are hidden', () {
      final page = habitsPageOf([
        entry('gym'),
        entry('boxing', archived: true),
        entry('reading'),
        entry('yoga', archived: true),
      ], showArchived: false);
      expect(ids(page.active), ['gym', 'reading']);
      expect(page.archived, isEmpty);
      expect(page.archivedHidden, 2);
    });

    test('shown: in a group of their own, in their order', () {
      final page = habitsPageOf([
        entry('gym'),
        entry('boxing', archived: true),
        entry('reading'),
        entry('yoga', archived: true),
      ], showArchived: true);
      expect(ids(page.active), ['gym', 'reading']);
      expect(ids(page.archived), ['boxing', 'yoga']);
      expect(page.archivedHidden, 0);
    });

    test('nothing archived, or nothing at all', () {
      var page = habitsPageOf([entry('gym')], showArchived: false);
      expect(ids(page.active), ['gym']);
      expect(page.archived, isEmpty);
      expect(page.archivedHidden, 0);
      page = habitsPageOf(const [], showArchived: true);
      expect(page.active, isEmpty);
      expect(page.archived, isEmpty);
      expect(page.archivedHidden, 0);
    });

    test('only archived habits, hidden: nothing to list, all hidden', () {
      final page = habitsPageOf([
        entry('boxing', archived: true),
      ], showArchived: false);
      expect(page.active, isEmpty);
      expect(page.archived, isEmpty);
      expect(page.archivedHidden, 1);
    });
  });

  group('habitDeleteMessage', () {
    test('no days: it goes to the Archive and can be restored', () {
      expect(
        habitDeleteMessage(0),
        'It moves to the Archive, where you can restore it.',
      );
    });

    test('one day: singular', () {
      expect(
        habitDeleteMessage(1),
        'It moves to the Archive with the day you ticked, where you can '
        'restore it.',
      );
    });

    test('many days: plural, with the count', () {
      expect(
        habitDeleteMessage(12),
        'It moves to the Archive with the 12 days you ticked, where you can '
        'restore it.',
      );
    });
  });
}
