import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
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

/// The summary as the page shows it: one block per side viewed (Work
/// first; both sides in the All view, never added together), within it
/// one per currency, the default currency first. Put together from the
/// period's totals, the same per month and per category, all three added
/// up by SQLite and watched as one stream: nothing until all three are
/// in, then again whenever one changes. An error in any of them (a sum
/// too large for SQLite, say) or in merging the categories is the
/// summary's error. Not retried by itself: an overflow won't go away on
/// its own, and the view offers "Try again".
final financePeriodSummaryProvider =
    StreamProvider.autoDispose<List<SideBlock>>((ref) {
      final window = ref.watch(financeSummaryWindowProvider);
      final env = ref.watch(environmentFilterProvider).environment;
      final first = ref.watch(settingsProvider.select((s) => s.currency));
      final repo = ref.watch(financeRepositoryProvider);
      final range = window.range;
      return _latest3(
        repo.watchTotals(range.from, range.to, env),
        repo.watchMonthlyTotals(range.from, range.to, env),
        repo.watchCategoryTotals(range.from, range.to, env),
      ).map(
        (all) => periodSummary(
          totals: all.$1,
          monthTotals: all.$2,
          categoryTotals: all.$3,
          window: window,
          first: first,
          sides: env == null ? LifeEnvironment.values : [env],
        ),
      );
    }, retry: (_, _) => null);

/// The latest of [a], [b] and [c] together, once each has given one, and
/// again on every change; their errors are passed on. Listens to all
/// three while listened to, and stops when it isn't.
Stream<(A, B, C)> _latest3<A, B, C>(Stream<A> a, Stream<B> b, Stream<C> c) {
  late final StreamController<(A, B, C)> out;
  final subs = <StreamSubscription<Object?>>[];
  A? va;
  B? vb;
  C? vc;
  var got = 0;
  void emit() {
    if (got == 7) out.add((va as A, vb as B, vc as C));
  }

  out = StreamController<(A, B, C)>(
    onListen: () {
      subs
        ..add(
          a.listen((v) {
            va = v;
            got |= 1;
            emit();
          }, onError: out.addError),
        )
        ..add(
          b.listen((v) {
            vb = v;
            got |= 2;
            emit();
          }, onError: out.addError),
        )
        ..add(
          c.listen((v) {
            vc = v;
            got |= 4;
            emit();
          }, onError: out.addError),
        );
    },
    onCancel: () async {
      await Future.wait([for (final s in subs) s.cancel()]);
      await out.close();
    },
  );
  return out.stream;
}
