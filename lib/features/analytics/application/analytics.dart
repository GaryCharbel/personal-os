import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/services/focus_totals.dart';

/// The stretch of time the Analytics page looks at, always ending today.
enum AnalyticsPeriod {
  days7('7 days', 'the last 7 days'),
  days30('30 days', 'the last 30 days'),
  weeks12('12 weeks', 'the last 12 weeks');

  const AnalyticsPeriod(this.label, this.phrase);

  /// Short name for the switch ("7 days").
  final String label;

  /// For sentences ("Nothing completed in the last 7 days").
  final String phrase;
}

/// A span of local time: [start] inclusive, [end] exclusive.
typedef DateSpan = ({DateTime start, DateTime end});

/// The days [period] covers, up to and including [today]: 7 or 30 days, or
/// 12 weeks that start on [weekStart] (this week, so far, and the 11
/// before it). Days are stepped by calendar date, so a daylight-saving
/// change never shifts a bound off midnight.
DateSpan periodRange(AnalyticsPeriod period, DateTime today, int weekStart) {
  final day = today.startOfDay;
  final end = DateTime(day.year, day.month, day.day + 1);
  final start = switch (period) {
    AnalyticsPeriod.days7 => DateTime(day.year, day.month, day.day - 6),
    AnalyticsPeriod.days30 => DateTime(day.year, day.month, day.day - 29),
    AnalyticsPeriod.weeks12 => () {
      final week = day.startOfWeek(weekStart);
      return DateTime(week.year, week.month, week.day - 7 * 11);
    }(),
  };
  return (start: start, end: end);
}

/// What was finished on one local day, per side of life.
typedef DayCompletions = ({DateTime day, int work, int personal});

extension DayCompletionsX on DayCompletions {
  int get total => work + personal;
}

/// One entry per local day in [start]..[end), oldest first, with days on
/// which nothing was finished at zero. [rows] are bucketed by the local day
/// of their completion; rows outside the range are left out.
List<DayCompletions> completedPerDay(
  List<CompletedTask> rows,
  DateTime start,
  DateTime end,
) {
  final work = <String, int>{};
  final personal = <String, int>{};
  for (final r in rows) {
    final key = dayKey(r.completedAt.toLocal());
    final into = r.environment == LifeEnvironment.work ? work : personal;
    into[key] = (into[key] ?? 0) + 1;
  }
  return [
    for (
      var d = start.startOfDay;
      d.isBefore(end);
      d = DateTime(d.year, d.month, d.day + 1)
    )
      (day: d, work: work[dayKey(d)] ?? 0, personal: personal[dayKey(d)] ?? 0),
  ];
}

/// The figures above the chart: how many were finished, the average per
/// day of the period, and the day with the most (the latest one on a tie;
/// null when nothing was finished).
typedef CompletionSummary = ({
  int total,
  double average,
  ({DateTime day, int count})? best,
});

CompletionSummary completionSummary(List<DayCompletions> days) {
  var total = 0;
  ({DateTime day, int count})? best;
  for (final d in days) {
    total += d.total;
    if (d.total > 0 && (best == null || d.total >= best.count)) {
      best = (day: d.day, count: d.total);
    }
  }
  return (
    total: total,
    average: days.isEmpty ? 0 : total / days.length,
    best: best,
  );
}

/// An average with one decimal, without a trailing ".0" ("1.4", "3", "0").
String formatAverage(double value) {
  final s = value.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// How many bars apart the chart's date labels are, so they never crowd:
/// every day for a week, every fifth day for a month, every other week
/// beyond.
int axisLabelEvery(int bars) => switch (bars) {
  <= 7 => 1,
  <= 31 => 5,
  _ => 14,
};

/// Whether bar [index] of [bars] gets a date label. Counted back from the
/// last bar, so today is always labelled.
bool showsAxisLabel(int index, int bars) =>
    (bars - 1 - index) % axisLabelEvery(bars) == 0;

// ================================================================ providers

/// The period the Analytics page shows. Kept while the app runs.
class AnalyticsPeriodController extends Notifier<AnalyticsPeriod> {
  @override
  AnalyticsPeriod build() => AnalyticsPeriod.days7;

  void set(AnalyticsPeriod value) => state = value;
}

final analyticsPeriodProvider =
    NotifierProvider<AnalyticsPeriodController, AnalyticsPeriod>(
      AnalyticsPeriodController.new,
    );

/// The days the chosen period covers, up to today.
final analyticsRangeProvider = Provider<DateSpan>(
  (ref) => periodRange(
    ref.watch(analyticsPeriodProvider),
    ref.watch(todayProvider),
    ref.watch(settingsProvider.select((s) => s.weekStart)),
  ),
);

/// Tasks finished in the period, in the current Work/Personal view.
final completedInPeriodProvider =
    StreamProvider.autoDispose<List<CompletedTask>>((ref) {
      final range = ref.watch(analyticsRangeProvider);
      final env = ref.watch(environmentFilterProvider).environment;
      return ref
          .watch(taskRepositoryProvider)
          .watchCompletedBetween(range.start, range.end)
          .map(
            (rows) => env == null
                ? rows
                : rows.where((r) => r.environment == env).toList(),
          );
    });

/// The period's days with what was finished on each.
final completedPerDayProvider =
    Provider.autoDispose<AsyncValue<List<DayCompletions>>>((ref) {
      final range = ref.watch(analyticsRangeProvider);
      return ref
          .watch(completedInPeriodProvider)
          .whenData((rows) => completedPerDay(rows, range.start, range.end));
    });

/// Focus time in the period, in the current Work/Personal view: the
/// finished sessions that started in it, added up as the Focus history
/// does (a session crossing midnight, or the period's start, counts whole
/// for the day it started).
final focusInPeriodProvider = StreamProvider.autoDispose<FocusTotals>((ref) {
  final range = ref.watch(analyticsRangeProvider);
  return ref
      .watch(focusRepositoryProvider)
      .watchBetween(
        range.start,
        range.end,
        environment: ref.watch(environmentFilterProvider).environment,
      )
      .map(focusTotals);
});
