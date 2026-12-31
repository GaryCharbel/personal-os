import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import 'finance_summary.dart';

/// The period the Finance summary shows: 6 months until another is
/// picked, then that one for the rest of the session.
class SummaryPeriodController extends Notifier<SummaryPeriod> {
  @override
  SummaryPeriod build() => SummaryPeriod.six;

  void set(SummaryPeriod period) => state = period;
}

final financeSummaryPeriodProvider =
    NotifierProvider<SummaryPeriodController, SummaryPeriod>(
      SummaryPeriodController.new,
    );

/// The months the summary covers: the chosen period ending with the app's
/// today (moves on at midnight on a month's first day).
final financeSummaryWindowProvider = Provider.autoDispose<SummaryWindow>(
  (ref) => summaryWindow(
    ref.watch(todayProvider),
    ref.watch(financeSummaryPeriodProvider),
  ),
);

/// The period's totals per side, direction and currency, in the current
/// Work/Personal view.
final financePeriodTotalsProvider =
    StreamProvider.autoDispose<List<MoneyTotal>>((ref) {
      final range = ref.watch(financeSummaryWindowProvider).range;
      return ref
          .watch(financeRepositoryProvider)
          .watchTotals(
            range.from,
            range.to,
            ref.watch(environmentFilterProvider).environment,
          );
    });

/// The same, month by month.
final financeMonthTotalsProvider = StreamProvider.autoDispose<List<MonthTotal>>(
  (ref) {
    final range = ref.watch(financeSummaryWindowProvider).range;
    return ref
        .watch(financeRepositoryProvider)
        .watchMonthlyTotals(
          range.from,
          range.to,
          ref.watch(environmentFilterProvider).environment,
        );
  },
);

/// The same, category by category (spellings not merged yet).
final financeCategoryTotalsProvider =
    StreamProvider.autoDispose<List<CategoryTotal>>((ref) {
      final range = ref.watch(financeSummaryWindowProvider).range;
      return ref
          .watch(financeRepositoryProvider)
          .watchCategoryTotals(
            range.from,
            range.to,
            ref.watch(environmentFilterProvider).environment,
          );
    });

/// The summary as the page shows it: one block per side viewed (Work
/// first; both sides in the All view, never added together), within it
/// one per currency, the default currency first. Loading until all three
/// totals have come in; an error when any of them failed (a sum too large
/// for SQLite, say) or the categories can't be merged.
final financePeriodSummaryProvider =
    Provider.autoDispose<AsyncValue<List<SideBlock>>>((ref) {
      final totals = ref.watch(financePeriodTotalsProvider);
      final months = ref.watch(financeMonthTotalsProvider);
      final categories = ref.watch(financeCategoryTotalsProvider);
      for (final part in [totals, months, categories]) {
        if (part.hasError) return AsyncError(part.error!, part.stackTrace!);
      }
      final t = totals.value, m = months.value, c = categories.value;
      if (t == null || m == null || c == null) return const AsyncLoading();
      final env = ref.watch(environmentFilterProvider).environment;
      try {
        return AsyncData(
          periodSummary(
            totals: t,
            monthTotals: m,
            categoryTotals: c,
            window: ref.watch(financeSummaryWindowProvider),
            first: ref.watch(settingsProvider.select((s) => s.currency)),
            sides: env == null ? LifeEnvironment.values : [env],
          ),
        );
      } on TotalTooLarge catch (e, st) {
        return AsyncError(e, st);
      }
    });

/// What to load again after an error ("Try again"): each with
/// `ref.invalidate`.
final List<ProviderOrFamily> financeSummarySources = [
  financePeriodTotalsProvider,
  financeMonthTotalsProvider,
  financeCategoryTotalsProvider,
];
