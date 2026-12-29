import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../domain/services/focus_totals.dart';

/// How much of the past the Focus history adds up at a time.
enum FocusHistorySpan {
  day('Day', 'D'),
  week('Week', 'W');

  const FocusHistorySpan(this.label, this.key);
  final String label;

  /// Its keyboard shortcut.
  final String key;
}

/// A stretch of local days: [from] inclusive, [to] exclusive, both the
/// start of a day.
typedef FocusHistoryRange = ({DateTime from, DateTime to});

/// The day [anchor] falls on, or its week from [weekStart]. Counted in
/// calendar days, so a week with a clock change still has all seven. Pure.
FocusHistoryRange historyRange(
  FocusHistorySpan span,
  DateTime anchor,
  int weekStart,
) {
  final from = switch (span) {
    FocusHistorySpan.day => anchor.startOfDay,
    FocusHistorySpan.week => anchor.startOfWeek(weekStart),
  };
  final days = span == FocusHistorySpan.day ? 1 : 7;
  return (from: from, to: DateTime(from.year, from.month, from.day + days));
}

/// The period in words: "Mon 4 May 2026", "4 – 10 May 2026", or across a
/// month or year end "28 Dec – 3 Jan 2027". [dayFirst] off gives "Mon, May
/// 4, 2026" and "May 4 – May 10, 2026". Pure.
String historyLabel(
  FocusHistorySpan span,
  FocusHistoryRange range, {
  required bool dayFirst,
}) {
  final a = range.from;
  if (span == FocusHistorySpan.day) {
    return DateFormat(
      dayFirst ? 'EEE d MMM yyyy' : 'EEE, MMM d, yyyy',
    ).format(a);
  }
  final b = DateTime(range.to.year, range.to.month, range.to.day - 1);
  if (!dayFirst) {
    return '${DateFormat('MMM d').format(a)} – '
        '${DateFormat('MMM d, yyyy').format(b)}';
  }
  final start = a.month == b.month ? 'd' : 'd MMM';
  return '${DateFormat(start).format(a)} – '
      '${DateFormat('d MMM yyyy').format(b)}';
}

// ================================================================ providers

/// Day or Week. Kept while the app runs.
class FocusHistorySpanController extends Notifier<FocusHistorySpan> {
  @override
  FocusHistorySpan build() => FocusHistorySpan.week;

  void set(FocusHistorySpan value) => state = value;
}

final focusHistorySpanProvider =
    NotifierProvider<FocusHistorySpanController, FocusHistorySpan>(
      FocusHistorySpanController.new,
    );

/// The day the history is looking at (or whose week it is), or null for
/// today: then it moves on by itself at midnight, while a past day or week
/// stays put.
class FocusHistoryAnchorController extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    // Day on a past day, then Week: that week may be this one, and then
    // it is "This week", which moves on, not a past week that stays.
    ref.listen(focusHistorySpanProvider, (_, _) => _followNow());
    ref.listen(
      settingsProvider.select((s) => s.weekStart),
      (_, _) => _followNow(),
    );
    return null;
  }

  /// Lets go of the chosen day when the period shown is the one today is in.
  void _followNow() {
    final day = state;
    if (day != null) _show(day);
  }

  void _show(DateTime day) {
    final range = historyRange(
      ref.read(focusHistorySpanProvider),
      day,
      ref.read(settingsProvider).weekStart,
    );
    state = range.to.isAfter(ref.read(todayProvider)) ? null : day;
  }

  void previous() => _step(-1);

  /// Forward, up to the period today is in (nothing is ahead of it).
  void next() => _step(1);

  /// Back to today or this week.
  void now() => state = null;

  void _step(int n) {
    final span = ref.read(focusHistorySpanProvider);
    final days = span == FocusHistorySpan.day ? n : 7 * n;
    final today = ref.read(todayProvider);
    _show((state ?? today).addDays(days));
  }
}

/// Back to now whenever the Focus page is opened again.
final focusHistoryAnchorProvider =
    NotifierProvider.autoDispose<FocusHistoryAnchorController, DateTime?>(
      FocusHistoryAnchorController.new,
    );

/// The days shown now.
final focusHistoryRangeProvider = Provider.autoDispose<FocusHistoryRange>(
  (ref) => historyRange(
    ref.watch(focusHistorySpanProvider),
    ref.watch(focusHistoryAnchorProvider) ?? ref.watch(todayProvider),
    ref.watch(settingsProvider.select((s) => s.weekStart)),
  ),
);

/// What the shown days add up to, in the current Work/Personal view.
final focusHistoryProvider = StreamProvider.autoDispose<FocusTotals>((ref) {
  final range = ref.watch(focusHistoryRangeProvider);
  return ref
      .watch(focusRepositoryProvider)
      .watchBetween(
        range.from,
        range.to,
        environment: ref.watch(environmentFilterProvider).environment,
      )
      .map(focusTotals);
});
