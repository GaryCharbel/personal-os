import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import 'habits.dart';

/// The day [n] days from [day], at midnight. (Not `addDays`, which keeps
/// the hour: where the clocks change at midnight that day starts at
/// 01:00, and every day counted on from it would start an hour late.)
DateTime _plus(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

/// The day [h] started: the day it was added. A day before it counts only
/// when it was ticked (as done), and is never held against it: not
/// "missed", not in "N of M" unless ticked.
DateTime habitStart(Habit h) => h.createdAt.toLocal().startOfDay;

/// The first day [h] is looked at from: the day it was added, or its first
/// tick when that's earlier.
DateTime _firstDay(Habit h, Set<String> done) {
  final added = habitStart(h);
  if (done.isEmpty) return added;
  // (yyyy-MM-dd keys sort like their days)
  final first = parseDayKey(done.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
  return first.isBefore(added) ? first : added;
}

/// The longest [h] was ever kept up, given the days it was done: in days,
/// or in weeks for "a number of times a week". Counted like [streakOf], so
/// it's never shorter than the streak it has now; ticks from before it
/// was added count too. An archived habit's is counted up to the day it
/// was archived. Pure.
Streak bestStreakOf(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weekStart = DateTime.monday,
}) {
  final weekly = h.schedule == HabitSchedule.weekly;
  if (done.isEmpty) return (count: 0, inWeeks: weekly);
  final now = habitEnd(h, today);
  final first = _firstDay(h, done);
  var best = 0;
  var run = 0;
  if (weekly) {
    final target = weekTarget(h);
    final thisWeek = now.startOfWeek(weekStart);
    for (
      var w = first.startOfWeek(weekStart);
      !w.isAfter(thisWeek);
      w = _plus(w, 7)
    ) {
      var n = 0;
      for (var d = 0; d < 7; d++) {
        if (done.contains(dayKey(_plus(w, d)))) n++;
      }
      run = n >= target ? run + 1 : 0;
      if (run > best) best = run;
    }
    return (count: best, inWeeks: true);
  }
  for (var d = first; !d.isAfter(now); d = _plus(d, 1)) {
    if (!isScheduledOn(h, d)) continue;
    run = done.contains(dayKey(d)) ? run + 1 : 0;
    if (run > best) best = run;
  }
  return (count: best, inWeeks: false);
}

/// The days [h] was done that count for it: on chosen days, only those
/// days (a tick left on another day, from before its days were changed,
/// doesn't), like [doneThisWeek].
Set<String> countedDays(Habit h, Set<String> done) =>
    h.schedule != HabitSchedule.custom
    ? done
    : {
        for (final k in done)
          if (isScheduledOn(h, parseDayKey(k))) k,
      };

/// [s] as a figure: "5 days", "1 week".
String streakFigure(Streak s) {
  final unit = s.inWeeks ? 'week' : 'day';
  return '${s.count} ${s.count == 1 ? unit : '${unit}s'}';
}

/// One week of a habit: the day it starts, how many times it was done (of
/// what counts for it) and how many it's meant to be. [full] when the week
/// is over and the habit had started by its first day: only those go in an
/// average (a week it started part-way through would pull it down).
///
/// [whole] when the habit had started by the week's first day, whether or
/// not the week is over yet.
typedef WeekCount = ({
  DateTime start,
  int done,
  int target,
  bool full,
  bool whole,
});

/// [h]'s last [weeks] weeks, oldest first, ending with the week of
/// [today] (for an archived habit, the week it was archived). Pure.
List<WeekCount> weekCounts(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weeks = 8,
  int weekStart = DateTime.monday,
}) {
  final thisWeek = habitEnd(h, today).startOfWeek(weekStart);
  final first = habitStart(h);
  final target = weekTarget(h);
  return [
    for (var i = weeks - 1; i >= 0; i--)
      () {
        final start = _plus(thisWeek, -7 * i);
        return (
          start: start,
          done: doneThisWeek(h, done, start, weekStart: weekStart),
          target: target,
          full: i > 0 && !start.isBefore(first),
          whole: !start.isBefore(first),
        );
      }(),
  ];
}

/// How many times a week it was done on average, over the [full] weeks of
/// [counts]. Null when there's no full week yet.
double? averagePerWeek(List<WeekCount> counts) {
  final full = [
    for (final c in counts)
      if (c.full) c,
  ];
  if (full.isEmpty) return null;
  return full.fold(0, (n, c) => n + c.done) / full.length;
}

/// The average of [counts] in words: "On average 4.5 of 7 a week, over the
/// last 7 full weeks." Before there's a full week it says when the average
/// starts: next week when this week is the habit's first whole one;
/// otherwise (it started part-way through this week) only once the whole
/// week after this one is over." An [archived] habit with no full week
/// says it had none before it was archived.
String averageLabel(List<WeekCount> counts, {bool archived = false}) {
  final avg = averagePerWeek(counts);
  if (avg == null) {
    if (archived) return 'No full week before it was archived.';
    return counts.last.whole
        ? 'No full week yet: the average starts next week.'
        : 'No full week yet: the average starts once its first whole week '
              'is over.';
  }
  final n = counts.where((c) => c.full).length;
  final target = counts.last.target;
  var figure = avg.toStringAsFixed(1);
  if (figure.endsWith('.0')) figure = figure.substring(0, figure.length - 2);
  return 'On average $figure of $target a week, over the last '
      '${n == 1 ? 'full week' : '$n full weeks'}.';
}

/// What a day is to a habit, on its calendar.
enum HeatState {
  /// It was done.
  done,

  /// One of its days, gone by without it.
  missed,

  /// Today, one of its days, not done yet.
  open,

  /// Nothing was expected: not one of its days, a day before it started
  /// or after it was archived, or (a number of times a week) simply a day
  /// it wasn't done.
  off,

  /// Still to come.
  upcoming,

  /// After an archived habit was put away: nothing was asked of it.
  afterArchive,
}

/// One day on a habit's calendar. [label] says what it is ("done",
/// "missed"…). [canTick] when clicking it may tick or untick it: a day
/// that has come and is one of its days, or a tick to take back.
typedef HeatCell = ({
  DateTime day,
  HeatState state,
  String label,
  bool canTick,
});

/// What [day] is to [h]. [start] is [habitStart], when the caller has it
/// already. An archived habit's days can't be ticked, and the days after
/// it was archived aren't missed. Pure.
HeatCell heatCellOf(
  Habit h,
  Set<String> done,
  DateTime day,
  DateTime today, {
  DateTime? start,
}) {
  final d = day.startOfDay;
  final now = today.startOfDay;
  final isDone = done.contains(dayKey(d));
  final scheduled = isScheduledOn(h, d);
  final archived = isArchived(h);
  // (an archived habit's "today" is the day it was archived)
  final end = habitEnd(h, today);
  final HeatState state;
  final String label;
  if (isDone) {
    (state, label) = (HeatState.done, 'done');
  } else if (archived && d.isAfter(end)) {
    (state, label) = (HeatState.afterArchive, 'after it was archived');
  } else if (!scheduled) {
    (state, label) = (HeatState.off, 'not one of its days');
  } else if (d.isAfter(now)) {
    (state, label) = (HeatState.upcoming, 'still to come');
  } else if (d.isBefore(start ?? habitStart(h))) {
    (state, label) = (HeatState.off, 'before it started');
  } else if (h.schedule == HabitSchedule.weekly) {
    (state, label) = (HeatState.off, 'not done');
  } else if (archived && d == end) {
    // (its last day, still open when it was put away: not a miss, as its
    // streak and last 30 days count it)
    (state, label) = (HeatState.off, 'archived that day, not done');
  } else if (d == now) {
    (state, label) = (HeatState.open, 'not done yet');
  } else {
    (state, label) = (HeatState.missed, 'missed');
  }
  return (
    day: d,
    state: state,
    label: label,
    // (an archived habit's days are only looked at)
    canTick: !archived && !d.isAfter(now) && (scheduled || isDone),
  );
}

/// [h]'s calendar from [from] to [to] (both included), a cell a day. Pure.
List<HeatCell> heatCells(
  Habit h,
  Set<String> done,
  DateTime from,
  DateTime to,
  DateTime today,
) {
  final start = habitStart(h);
  return [
    for (var d = from.startOfDay; !d.isAfter(to.startOfDay); d = _plus(d, 1))
      heatCellOf(h, done, d, today, start: start),
  ];
}

/// [h]'s calendar as columns of weeks: the last [weeks], oldest first,
/// ending with the week of [today]; each from the [weekStart] day down.
List<List<HeatCell>> heatmapWeeks(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weeks = 26,
  int weekStart = DateTime.monday,
}) {
  final thisWeek = today.startOfWeek(weekStart);
  return [
    for (var i = weeks - 1; i >= 0; i--)
      heatCells(
        h,
        done,
        _plus(thisWeek, -7 * i),
        _plus(thisWeek, -7 * i + 6),
        today,
      ),
  ];
}

/// Which columns of a calendar get a month's name over them: the first
/// week of each month ([weekStarts]: each column's first day). The first
/// column has one too, unless the next month starts within [room] columns
/// of it (the names would run into each other).
List<({int column, DateTime month})> monthMarks(
  List<DateTime> weekStarts, {
  int room = 3,
}) {
  final marks = <({int column, DateTime month})>[];
  for (var i = 0; i < weekStarts.length; i++) {
    // (the week's last day: a month starting mid-week is named over it)
    final end = _plus(weekStarts[i], 6);
    if (i == 0 || end.month != _plus(weekStarts[i - 1], 6).month) {
      marks.add((column: i, month: end.startOfMonth));
    }
  }
  if (marks.length > 1 && marks[1].column - marks[0].column < room) {
    marks.removeAt(0);
  }
  return marks;
}

/// How well a habit was kept up lately: [done] of [of], in scheduled days
/// or (a number of times a week) in weeks that reached the number.
typedef RecentCompletion = ({int done, int of, bool inWeeks});

/// [h] over the last 30 days up to [today]: the scheduled days done, of
/// the scheduled days since it was added (today only once it's done: it's
/// still open). For "a number of times a week": the weeks that reached the
/// number, of the last 4 full weeks (the week it was added part-way
/// through isn't one). A day (or week) before it was added counts only
/// when it was done. An archived habit's is counted up to the day it was
/// archived. Pure.
RecentCompletion recentCompletion(
  Habit h,
  Set<String> done,
  DateTime today, {
  int weekStart = DateTime.monday,
}) {
  final now = habitEnd(h, today);
  return completionOver(
    h,
    done,
    now,
    from: _plus(now, -29),
    fullWeeks: 4,
    weekStart: weekStart,
  );
}

/// [h] over a stretch of days ending [today]: the figure behind
/// [recentCompletion], for any window. Pure.
///
/// On days (every day, or chosen days): the scheduled days from [from] to
/// [today] (both included) that were done, of the scheduled days in them
/// since it was added. Today counts only once it's done (it's still open);
/// a day before it was added counts only when it was done.
///
/// A number of times a week: the weeks that reached its number, of the
/// [fullWeeks] full weeks before the week of [today] (a week before it was
/// added counts only when it reached it).
///
/// An archived habit is counted up to the day it was archived: the days
/// after it aren't in the window, that day counts like today (only once
/// done), and neither the week it was archived in nor any after it is one
/// of its full weeks. Days are stepped by date, so a clock change never
/// skips or repeats one.
RecentCompletion completionOver(
  Habit h,
  Set<String> done,
  DateTime today, {
  required DateTime from,
  required int fullWeeks,
  int weekStart = DateTime.monday,
}) {
  final end = habitEnd(h, today);
  final first = habitStart(h);
  var n = 0;
  var of = 0;
  if (h.schedule == HabitSchedule.weekly) {
    final target = weekTarget(h);
    final thisWeek = today.startOfDay.startOfWeek(weekStart);
    final endWeek = end.startOfWeek(weekStart);
    for (var i = 1; i <= fullWeeks; i++) {
      final w = _plus(thisWeek, -7 * i);
      // (an archived habit's last week, and any after it, aren't over for it)
      if (!w.isBefore(endWeek)) continue;
      final reached = doneThisWeek(h, done, w, weekStart: weekStart) >= target;
      if (w.isBefore(first) && !reached) continue;
      of++;
      if (reached) n++;
    }
    return (done: n, of: of, inWeeks: true);
  }
  for (var d = from.startOfDay; !d.isAfter(end); d = _plus(d, 1)) {
    if (!isScheduledOn(h, d)) continue;
    final isDone = done.contains(dayKey(d));
    if (d.isBefore(first) && !isDone) continue;
    if (isDone) n++;
    if (isDone || d != end) of++;
  }
  return (done: n, of: of, inWeeks: false);
}

/// The Habits page in three figures: of the habits due today, how many are
/// done; this week's times done of the times meant; and the habit with the
/// longest streak going (null when none has one). [weekWaiting]: the
/// habits not in the week's figure yet (a number of times a week, started
/// part-way through this week).
typedef HabitsSummary = ({
  int doneToday,
  int dueToday,
  int weekDone,
  int weekTarget,
  int weekWaiting,
  Habit? streakHabit,
  Streak streak,
});

/// The summary of [entries] on [today]. Pure.
///
/// Due today: scheduled today; "a number of times a week" is due until
/// its number is reached (and counts once done today). A habit done more
/// often than meant doesn't make up for another: each counts up to its
/// number. A habit that started this week is only asked for the scheduled
/// days it has had (a number of times a week isn't in the week's figure
/// until its first whole week). Streaks in weeks are compared with streaks in days by their
/// length in days; the first in the list wins a tie. Archived habits
/// aren't in it.
HabitsSummary habitsSummary(
  List<HabitEntry> entries,
  DateTime today, {
  int weekStart = DateTime.monday,
}) {
  final key = dayKey(today);
  var doneToday = 0;
  var dueToday = 0;
  var weekDone = 0;
  var target = 0;
  var waiting = 0;
  Habit? streakHabit;
  Streak best = (count: 0, inWeeks: false);
  var bestDays = 0;
  for (final e in entries) {
    final h = e.habit;
    if (isArchived(h)) continue;
    final t = weekTarget(h);
    final n = doneThisWeek(h, e.done, today, weekStart: weekStart);
    final week = today.startOfWeek(weekStart);
    final first = habitStart(h);
    if (!first.isAfter(week)) {
      weekDone += n > t ? t : n;
      target += t;
    } else if (h.schedule != HabitSchedule.weekly) {
      // Added this week: of its days since then, and the days before it
      // that were ticked.
      var had = 0;
      for (var d = 0; d < 7; d++) {
        final day = _plus(week, d);
        if (isScheduledOn(h, day) &&
            (!day.isBefore(first) || e.done.contains(dayKey(day)))) {
          had++;
        }
      }
      weekDone += n > had ? had : n;
      target += had;
    } else {
      waiting++;
    }
    final isDone = e.done.contains(key) && isScheduledOn(h, today);
    final due = h.schedule == HabitSchedule.weekly
        ? isDone || n < t
        : isScheduledOn(h, today);
    if (due) dueToday++;
    if (isDone) doneToday++;
    final s = streakOf(h, e.done, today, weekStart: weekStart);
    final days = s.inWeeks ? s.count * 7 : s.count;
    if (days > bestDays) {
      bestDays = days;
      best = s;
      streakHabit = h;
    }
  }
  return (
    doneToday: doneToday,
    dueToday: dueToday,
    weekDone: weekDone,
    weekTarget: target,
    weekWaiting: waiting,
    streakHabit: streakHabit,
    streak: best,
  );
}

/// [done] of [of] as a whole percentage ("86%"), or a dash when there's
/// nothing to be a share of.
String percentLabel(int done, int of) =>
    of <= 0 ? '–' : '${(done * 100 / of).round()}%';

/// One habit, live (null when it doesn't exist; it may be deleted).
final habitProvider = StreamProvider.autoDispose.family<Habit?, String>(
  (ref, id) => ref.watch(habitRepositoryProvider).watchHabit(id),
);

/// One habit's details, live: the habit with the days it was done, once
/// both are in. Null when it no longer exists (or is deleted).
final habitDetailsProvider = Provider.autoDispose
    .family<AsyncValue<HabitEntry?>, String>((ref, id) {
      final done = ref.watch(habitDoneDaysProvider);
      final habit = ref.watch(habitProvider(id));
      if (!done.hasValue) {
        return done.hasError
            ? AsyncError(done.error!, done.stackTrace!)
            : const AsyncLoading();
      }
      return habit.whenData(
        (h) => h == null || h.deletedAt != null
            ? null
            : (habit: h, done: done.value![id] ?? const <String>{}),
      );
    });
