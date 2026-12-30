import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The days of the week (1 = Monday … 7 = Sunday) set in [mask].
List<int> weekdaysOf(int mask) => [
  for (var d = 1; d <= 7; d++)
    if (mask & (1 << (d - 1)) != 0) d,
];

/// [weekdays] (1 = Monday … 7 = Sunday) as a mask.
int maskOf(Iterable<int> weekdays) =>
    weekdays.fold(0, (m, d) => m | (1 << (d - 1)));

/// Whether [h] is meant to be done on [day]. "A number of times a week"
/// can be done on any day.
bool isScheduledOn(Habit h, DateTime day) => switch (h.schedule) {
  HabitSchedule.daily || HabitSchedule.weekly => true,
  HabitSchedule.custom => h.weekdayMask & (1 << (day.weekday - 1)) != 0,
};

/// How many times a week [h] is meant to be done.
int weekTarget(Habit h) => switch (h.schedule) {
  HabitSchedule.daily => 7,
  HabitSchedule.weekly => h.timesPerWeek.clamp(1, 7),
  HabitSchedule.custom => weekdaysOf(h.weekdayMask).length.clamp(1, 7),
};

/// [h]'s schedule in words: "Every day", "3 times a week", "Mon, Wed, Fri",
/// "Mon–Fri".
String scheduleLabel(Habit h) {
  switch (h.schedule) {
    case HabitSchedule.daily:
      return 'Every day';
    case HabitSchedule.weekly:
      final n = h.timesPerWeek.clamp(1, 7);
      return switch (n) {
        1 => 'Once a week',
        2 => 'Twice a week',
        // ("7 times a week", not "Every day": its streak is in weeks)
        _ => '$n times a week',
      };
    case HabitSchedule.custom:
      final days = weekdaysOf(h.weekdayMask);
      if (days.length == 7 || days.isEmpty) return 'Every day';
      // Three or more days in a row are a range ("Mon–Fri"): the list
      // stays short enough to read in a row of the page.
      final parts = <String>[];
      for (var i = 0; i < days.length;) {
        var j = i;
        while (j + 1 < days.length && days[j + 1] == days[j] + 1) {
          j++;
        }
        if (j - i >= 2) {
          parts.add(
            '${_weekdayNames[days[i] - 1]}–${_weekdayNames[days[j] - 1]}',
          );
        } else {
          for (var k = i; k <= j; k++) {
            parts.add(_weekdayNames[days[k] - 1]);
          }
        }
        i = j + 1;
      }
      return parts.join(', ');
  }
}

/// [h]'s schedule in short, for a row where room is tight: "3×/week" for
/// a number of times a week; otherwise as [scheduleLabel] says it.
String scheduleShort(Habit h) => h.schedule == HabitSchedule.weekly
    ? '${h.timesPerWeek.clamp(1, 7)}×/week'
    : scheduleLabel(h);

/// The last day [h] is counted up to: [today], or for an archived habit the
/// day it was archived (in local time) when that's earlier. Its figures
/// stop there rather than falling day by day while it's put away. Pure.
DateTime habitEnd(Habit h, DateTime today) {
  final now = today.startOfDay;
  final at = h.archivedAt;
  if (at == null) return now;
  final day = at.toLocal().startOfDay;
  return day.isBefore(now) ? day : now;
}

/// A habit's run of success up to today: in days, or in weeks for "a
/// number of times a week".
typedef Streak = ({int count, bool inWeeks});

/// How long [h] has been kept up, given the days it was done ([done]:
/// yyyy-MM-dd keys).
///
/// By day: the scheduled days done in a row, back from today (days it
/// isn't scheduled on don't break it). By week: the weeks in a row that
/// reached the target. Today, or this week, still being open doesn't
/// break a streak: it just isn't counted yet. An archived habit's streak
/// is counted up to the day it was archived ([habitEnd]). Pure.
Streak streakOf(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weekStart = DateTime.monday,
}) {
  final now = habitEnd(h, today);
  if (h.schedule == HabitSchedule.weekly) {
    final target = weekTarget(h);
    final thisWeek = now.startOfWeek(weekStart);
    var count = 0;
    // (ten years back is as far as it looks)
    for (var w = thisWeek, i = 0; i < 520; w = w.addDays(-7), i++) {
      var n = 0;
      for (var d = 0; d < 7; d++) {
        if (done.contains(dayKey(w.addDays(d)))) n++;
      }
      if (n >= target) {
        count++;
      } else if (w != thisWeek) {
        break;
      }
    }
    return (count: count, inWeeks: true);
  }
  var count = 0;
  for (var d = now, i = 0; i < 3660; d = d.addDays(-1), i++) {
    if (!isScheduledOn(h, d)) continue;
    if (done.contains(dayKey(d))) {
      count++;
    } else if (d != now) {
      break;
    }
  }
  return (count: count, inWeeks: false);
}

/// [s] in words: "5-day streak", "3-week streak", or that there's none yet.
String streakLabel(Streak s) => s.count == 0
    ? 'No streak yet'
    : '${s.count}-${s.inWeeks ? 'week' : 'day'} streak';

/// How many times [h] was done in the week of [today], counting what
/// counts for it: on chosen days, only those days (a tick left on another
/// day, from before its days were changed, isn't one of "N this week").
int doneThisWeek(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weekStart = DateTime.monday,
}) {
  final start = today.startOfWeek(weekStart);
  var n = 0;
  for (var d = 0; d < 7; d++) {
    final day = start.addDays(d);
    if (isScheduledOn(h, day) && done.contains(dayKey(day))) n++;
  }
  return n;
}

/// What deleting a habit with [days] days done does, for the question
/// asked first: it moves to the Archive with those days (they are kept)
/// and can be restored from there. Pure.
String habitDeleteMessage(int days) => switch (days) {
  0 => 'It moves to the Archive, where you can restore it.',
  1 =>
    'It moves to the Archive with the day you ticked, where you can '
        'restore it.',
  _ =>
    'It moves to the Archive with the $days days you ticked, where you can '
        'restore it.',
};

/// Whether [h] is archived: off the list and out of the figures, with
/// what it has done kept.
bool isArchived(Habit h) => h.archivedAt != null;

/// A habit with the days it was done.
typedef HabitEntry = ({Habit habit, Set<String> done});

/// What the Habits page lists: the active habits, the archived ones (only
/// while they're shown), and how many archived ones are hidden.
typedef HabitsPage = ({
  List<HabitEntry> active,
  List<HabitEntry> archived,
  int archivedHidden,
});

/// [entries] split into the active habits and the archived ones, each in
/// their order; the archived ones are listed only with [showArchived].
/// Pure.
HabitsPage habitsPageOf(
  List<HabitEntry> entries, {
  required bool showArchived,
}) {
  final active = <HabitEntry>[];
  final archived = <HabitEntry>[];
  for (final e in entries) {
    (isArchived(e.habit) ? archived : active).add(e);
  }
  return (
    active: active,
    archived: showArchived ? archived : const [],
    archivedHidden: showArchived ? 0 : archived.length,
  );
}

/// Whether the Habits page lists archived habits too.
class ShowArchivedHabits extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final showArchivedHabitsProvider = NotifierProvider<ShowArchivedHabits, bool>(
  ShowArchivedHabits.new,
);

/// Every habit in the current Work/Personal view, archived included, in
/// its order.
final habitsListProvider = StreamProvider.autoDispose<List<Habit>>(
  (ref) => ref
      .watch(habitRepositoryProvider)
      .watchAll(
        environment: ref.watch(environmentFilterProvider).environment,
        includeArchived: true,
      ),
);

/// How far back the page reads what was done (streaks are counted within
/// it).
const habitHistoryDays = 3660;

/// habitId → the days it was done, live.
final habitDoneDaysProvider =
    StreamProvider.autoDispose<Map<String, Set<String>>>((ref) {
      // (re-read when the day changes, so the window moves with it)
      final today = ref.watch(todayProvider);
      return ref
          .watch(habitRepositoryProvider)
          .watchLogs(since: today.addDays(-habitHistoryDays))
          .map((logs) {
            final map = <String, Set<String>>{};
            for (final l in logs) {
              map.putIfAbsent(l.habitId, () => {}).add(l.day);
            }
            return map;
          });
    });

/// The Habits page, live: once both the habits and what was done are in
/// (a habit never shows an empty week while that loads), and an error in
/// either is the page's error.
final habitsPageProvider = Provider.autoDispose<AsyncValue<HabitsPage>>((ref) {
  final done = ref.watch(habitDoneDaysProvider);
  final list = ref.watch(habitsListProvider);
  final showArchived = ref.watch(showArchivedHabitsProvider);
  if (!done.hasValue) {
    return done.hasError
        ? AsyncError(done.error!, done.stackTrace!)
        : const AsyncLoading();
  }
  return list.whenData(
    (list) => habitsPageOf([
      for (final h in list)
        (habit: h, done: done.value![h.id] ?? const <String>{}),
    ], showArchived: showArchived),
  );
});
