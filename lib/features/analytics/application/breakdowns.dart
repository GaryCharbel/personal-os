import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../habits/application/habit_stats.dart';
import '../../habits/application/habits.dart';
import '../../projects/application/projects.dart';
import 'analytics.dart';

/// How many habits or projects a card lists before summing up the rest.
const breakdownCap = 6;

/// The full weeks [period] stands for, for a habit done a number of times
/// a week: the last week for 7 days, the last 4 for 30 days (as on the
/// Habits page), and the 11 before this one for 12 weeks (this week isn't
/// over yet).
int fullWeeksIn(AnalyticsPeriod period) => switch (period) {
  AnalyticsPeriod.days7 => 1,
  AnalyticsPeriod.days30 => 4,
  AnalyticsPeriod.weeks12 => 11,
};

/// A run of whole days, [first] to [last], both included.
typedef DayRange = ({DateTime first, DateTime last});

/// The days of the [fullWeeksIn] [period] full weeks before the week of
/// [today] (weeks starting on [weekStart]): what a habit done a number of
/// times a week is measured on. On the last day of a week that week isn't
/// over yet, so in the 7-day view the full week can lie wholly before the
/// 7 days. Stepped by date, so a clock change never shifts a day. Pure.
DayRange fullWeeksSpan(AnalyticsPeriod period, DateTime today, int weekStart) {
  final week = today.startOfDay.startOfWeek(weekStart);
  return (
    first: DateTime(week.year, week.month, week.day - 7 * fullWeeksIn(period)),
    last: DateTime(week.year, week.month, week.day - 1),
  );
}

/// [range] in short, in the order the date settings use: "9–15 Mar" or
/// "Mar 9–15"; across months "16 Feb–15 Mar" or "Feb 16–Mar 15".
String dayRangeLabel(DayRange range, DateFormats formats) {
  final (a, b) = (range.first, range.last);
  if (a.year == b.year && a.month == b.month) {
    return formats.dayFirst
        ? '${a.day}–${formats.shortDate(b)}'
        : '${formats.shortDate(a)}–${b.day}';
  }
  return '${formats.shortDate(a)}–${formats.shortDate(b)}';
}

// =================================================================== habits

/// One habit over the period: [done] of [of], in scheduled days or (a
/// number of times a week) in full weeks that reached its number.
typedef HabitRate = ({Habit habit, int done, int of, bool inWeeks});

extension HabitRateX on HabitRate {
  /// The share done, 0 to 1 ([of] is never 0 for a listed habit).
  double get rate => done / of;
}

/// The Habits card: the habits with something to count, best first, up to
/// the cap ([shown]); how many more there are and their mean rate; the
/// mean rate of all of them ([overall], null when none has anything to
/// count); how many active habits have nothing to count yet ([notYet]);
/// how many archived ones have nothing in the period ([outOfPeriod]); and
/// the full weeks a habit done a number of times a week is measured on
/// ([fullWeeks]).
typedef HabitsCompletion = ({
  List<HabitRate> shown,
  int moreCount,
  double? moreRate,
  double? overall,
  int notYet,
  int outOfPeriod,
  DayRange fullWeeks,
});

/// Each habit of [entries] over [period] up to [today]. Pure.
///
/// A habit's figure is [completionOver] the period's days (and, a number
/// of times a week, its [fullWeeksIn] the period), so for 30 days it is
/// the Habits page's "last 30 days" (or "last 4 weeks"): the scheduled
/// days done, of its scheduled days since it was added, today only once
/// it's done; an archived habit up to the day it was archived.
///
/// A habit with nothing to count (added today and not done yet; a number
/// of times a week with no full week yet) is left out of the list: when
/// it's active it is counted in [HabitsCompletion.notYet]; an archived one
/// (put away before the period) in [HabitsCompletion.outOfPeriod].
///
/// Ranked by rate, highest first; on a tie, the one with more days (or
/// weeks) counted, then by name ignoring case. [HabitsCompletion.overall]
/// is the mean of the habits' rates, each habit weighing the same (not
/// the days pooled: a habit done every day would drown one done twice a
/// week).
HabitsCompletion habitsCompletion(
  List<HabitEntry> entries,
  AnalyticsPeriod period,
  DateTime today, {
  int weekStart = DateTime.monday,
  int cap = breakdownCap,
}) {
  final from = periodRange(period, today, weekStart).start;
  final rates = <HabitRate>[];
  var notYet = 0;
  var outOfPeriod = 0;
  for (final e in entries) {
    final c = completionOver(
      e.habit,
      e.done,
      today,
      from: from,
      fullWeeks: fullWeeksIn(period),
      weekStart: weekStart,
    );
    if (c.of == 0) {
      if (isArchived(e.habit)) {
        outOfPeriod++;
      } else {
        notYet++;
      }
      continue;
    }
    rates.add((habit: e.habit, done: c.done, of: c.of, inWeeks: c.inWeeks));
  }
  rates.sort((a, b) {
    // (compared as fractions: no rounding decides a rank)
    final r = (b.done * a.of).compareTo(a.done * b.of);
    if (r != 0) return r;
    final o = b.of.compareTo(a.of);
    if (o != 0) return o;
    final n = a.habit.name.toLowerCase().compareTo(b.habit.name.toLowerCase());
    return n != 0 ? n : a.habit.id.compareTo(b.habit.id);
  });
  double? mean(Iterable<HabitRate> list) => list.isEmpty
      ? null
      : list.fold<double>(0, (s, r) => s + r.rate) / list.length;
  final rest = rates.skip(cap);
  return (
    shown: rates.take(cap).toList(),
    moreCount: rest.length,
    moreRate: mean(rest),
    overall: mean(rates),
    notYet: notYet,
    outOfPeriod: outOfPeriod,
    fullWeeks: fullWeeksSpan(period, today, weekStart),
  );
}

/// A rate as a whole percentage ("67%"), or a dash for none.
String rateLabel(double? rate) =>
    rate == null ? '–' : '${(rate * 100).round()}%';

// ================================================================= projects

/// One active project: its tasks [done] of [total] (live ones, as on the
/// Projects page), and how many of its tasks were finished in the period
/// ([doneInPeriod]; a task archived since still counts there, as in the
/// chart of tasks completed per day: the work was done).
typedef ProjectRow = ({Project project, int done, int total, int doneInPeriod});

extension ProjectRowX on ProjectRow {
  int get open => total - done;
}

/// The Projects card: the active projects up to the cap ([shown]), the
/// rest summed up, and the [period] the "done in" counts are for.
typedef ProjectsProgress = ({
  AnalyticsPeriod period,
  List<ProjectRow> shown,
  int moreCount,
  int moreDone,
  int moreTotal,
  int moreDoneInPeriod,
});

/// The active projects of [projects] with their task numbers. Pure.
///
/// [progress] is the Projects page's count of a project's live tasks (not
/// deleted, not archived): done is those completed, of all of them.
/// [doneInPeriod] is [completedPerProject] for [period] (it counts tasks
/// archived since they were finished; done-of-total doesn't). Only
/// projects whose status is Active are in it (not planning, on hold,
/// completed or archived). Ranked by open tasks (total minus done), most
/// first, then by name ignoring case; a project without tasks comes last,
/// after one with all its tasks done.
ProjectsProgress projectsProgress(
  List<Project> projects,
  Map<String, ProjectProgress> progress,
  Map<String, int> doneInPeriod, {
  AnalyticsPeriod period = AnalyticsPeriod.days7,
  int cap = breakdownCap,
}) {
  final rows = <ProjectRow>[
    for (final p in projects)
      if (p.status == ProjectStatus.active && p.deletedAt == null)
        (
          project: p,
          done: progress[p.id]?.completed ?? 0,
          total: progress[p.id]?.total ?? 0,
          doneInPeriod: doneInPeriod[p.id] ?? 0,
        ),
  ];
  rows.sort((a, b) {
    // (no tasks at all: last)
    final e = (a.total == 0 ? 1 : 0).compareTo(b.total == 0 ? 1 : 0);
    if (e != 0) return e;
    final o = b.open.compareTo(a.open);
    if (o != 0) return o;
    final n = a.project.name.toLowerCase().compareTo(
      b.project.name.toLowerCase(),
    );
    return n != 0 ? n : a.project.id.compareTo(b.project.id);
  });
  final rest = rows.skip(cap);
  return (
    period: period,
    shown: rows.take(cap).toList(),
    moreCount: rest.length,
    moreDone: rest.fold(0, (s, r) => s + r.done),
    moreTotal: rest.fold(0, (s, r) => s + r.total),
    moreDoneInPeriod: rest.fold(0, (s, r) => s + r.doneInPeriod),
  );
}

/// projectId → how many of [rows] were finished in [start]..[end) (start
/// included, end not), whatever their Work/Personal side: a project's
/// tasks all count for it. Rows without a project are left out. Pure.
Map<String, int> completedPerProject(
  List<CompletedTask> rows,
  DateTime start,
  DateTime end,
) {
  final counts = <String, int>{};
  for (final r in rows) {
    final id = r.projectId;
    if (id == null) continue;
    if (r.completedAt.isBefore(start) || !r.completedAt.isBefore(end)) {
      continue;
    }
    counts[id] = (counts[id] ?? 0) + 1;
  }
  return counts;
}

// ================================================================ providers

/// The Habits card over the chosen period, in the current Work/Personal
/// view, once both the habits and what was done are in.
final analyticsHabitsProvider =
    Provider.autoDispose<AsyncValue<HabitsCompletion>>((ref) {
      final done = ref.watch(habitDoneDaysProvider);
      final list = ref.watch(habitsListProvider);
      final period = ref.watch(analyticsPeriodProvider);
      final today = ref.watch(todayProvider);
      final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
      if (!done.hasValue) {
        return done.hasError
            ? AsyncError(done.error!, done.stackTrace!)
            : const AsyncLoading();
      }
      return list.whenData(
        (list) => habitsCompletion(
          [
            for (final h in list)
              (habit: h, done: done.value![h.id] ?? const <String>{}),
          ],
          period,
          today,
          weekStart: weekStart,
        ),
      );
    });

/// projectId → tasks finished in the period (either side of life, archived
/// since or not), with the period they're for: while a new period's counts
/// load, the old ones keep their own period's name.
final projectDoneInPeriodProvider =
    StreamProvider.autoDispose<
      ({AnalyticsPeriod period, Map<String, int> counts})
    >((ref) {
      final period = ref.watch(analyticsPeriodProvider);
      final range = ref.watch(analyticsRangeProvider);
      return ref
          .watch(taskRepositoryProvider)
          .watchCompletedBetween(range.start, range.end)
          .map(
            (rows) => (
              period: period,
              counts: completedPerProject(rows, range.start, range.end),
            ),
          );
    });

/// The Projects card, in the current Work/Personal view, once the projects,
/// their task numbers and the period's finished tasks are all in.
final analyticsProjectsProvider =
    Provider.autoDispose<AsyncValue<ProjectsProgress>>((ref) {
      final progress = ref.watch(projectProgressProvider);
      final inPeriod = ref.watch(projectDoneInPeriodProvider);
      final list = ref.watch(projectsListProvider);
      for (final a in [progress, inPeriod]) {
        if (!a.hasValue) {
          return a.hasError
              ? AsyncError(a.error!, a.stackTrace!)
              : const AsyncLoading();
        }
      }
      return list.whenData(
        (list) => projectsProgress(
          list,
          progress.value!,
          inPeriod.value!.counts,
          period: inPeriod.value!.period,
        ),
      );
    });

extension ProjectsProgressX on ProjectsProgress {
  /// How many active projects there are, listed or not.
  int get count => shown.length + moreCount;

  /// Tasks done across all the active projects.
  int get done => shown.fold(moreDone, (s, r) => s + r.done);

  /// Tasks across all the active projects.
  int get total => shown.fold(moreTotal, (s, r) => s + r.total);
}
