/// The figures behind a Finance summary: income, expenses and net month by
/// month, and where the money went by category. Everything here is pure
/// and works on the totals SQLite added up ([MonthTotal], [CategoryTotal]).
///
/// Money rules: amounts stay whole minor units of their own currency (an
/// `int`, never a `double`); figures are per currency and per side, so
/// currencies are never added together or converted and Work is never
/// added to Personal, also when both sides are shown. A figure must stay
/// below 2^63 minor units (the limit of an `int` and of SQLite's sums);
/// shares are worked out with [BigInt] so they never overflow.
library;

import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import 'finance.dart';

/// [month]'s yyyy-MM key, as [MonthTotal.month] has it. Pure.
String monthKey(DateTime month) => dayKey(month).substring(0, 7);

/// The days of [months] calendar months starting with [fromMonth]'s: its
/// first day up to (not including) the first day of the month after the
/// last. Runs across year ends. Pure.
DayRange monthsRange(DateTime fromMonth, int months) => (
  from: dayKey(fromMonth.startOfMonth),
  to: dayKey(addMonths(fromMonth, months)),
);

/// The first month of the [months] months that end with [today]'s month.
/// Pure.
DateTime lastMonths(DateTime today, int months) =>
    addMonths(today.startOfMonth, 1 - months);

/// One month of a trend: what came in, what went out, and income less
/// expenses (below zero when more went out). [month] is its first day.
typedef MonthFigures = ({DateTime month, int income, int expenses, int net});

/// One currency's months on one side, in calendar order.
typedef CurrencyTrend = ({
  LifeEnvironment environment,
  String currency,
  List<MonthFigures> months,
});

/// Income, expenses and net for each of [months] calendar months from
/// [fromMonth]'s, one trend per side and currency in [totals]. Every month
/// is there: a month with no entries shows zeros; totals for months
/// outside the range are left out. Sides follow [sides] (Work before
/// Personal); within a side [first] (the default currency) leads and the
/// rest follow by code. A side with nothing in the range gets one trend
/// of zeros in [first], as [summarize] gives it. Pure.
List<CurrencyTrend> monthlyTrend(
  List<MonthTotal> totals, {
  required DateTime fromMonth,
  required int months,
  required String first,
  required List<LifeEnvironment> sides,
}) {
  final keys = [for (var i = 0; i < months; i++) addMonths(fromMonth, i)];
  final inRange = {for (final k in keys) monthKey(k)};
  final result = <CurrencyTrend>[];
  for (final side in sides) {
    // currency -> month -> (income, expenses)
    final byCurrency = <String, Map<String, (int, int)>>{};
    for (final t in totals) {
      if (t.environment != side || !inRange.contains(t.month)) continue;
      final perMonth = byCurrency.putIfAbsent(t.currency, () => {});
      final (inc, exp) = perMonth[t.month] ?? (0, 0);
      perMonth[t.month] = t.direction == MoneyDirection.income
          ? (inc + t.totalMinor, exp)
          : (inc, exp + t.totalMinor);
    }
    final codes = byCurrency.keys.toList()..sort(_firstThenCode(first));
    if (codes.isEmpty) codes.add(first);
    for (final code in codes) {
      final perMonth = byCurrency[code] ?? const {};
      result.add((
        environment: side,
        currency: code,
        months: List.unmodifiable([
          for (final k in keys)
            if (perMonth[monthKey(k)] case final f?)
              (month: k, income: f.$1, expenses: f.$2, net: f.$1 - f.$2)
            else
              (month: k, income: 0, expenses: 0, net: 0),
        ]),
      ));
    }
  }
  return result;
}

/// What a row of [topCategories] stands for.
enum CategoryKind {
  /// One category, as written.
  named,

  /// Entries with no category.
  uncategorised,

  /// The categories past the limit, folded together.
  other,
}

/// One row of a breakdown: [category] (null unless [kind] is
/// [CategoryKind.named]), its total, and its share of the breakdown's
/// total in basis points (10000 is 100%). [folded] is how many categories
/// an [CategoryKind.other] row holds (0 for the others).
typedef CategoryShare = ({
  CategoryKind kind,
  String? category,
  int totalMinor,
  int basisPoints,
  int folded,
});

/// Where one currency's expenses on one side went: [totalMinor] is what
/// the [items] add up to, and their shares add up to exactly 10000.
typedef CategoryBreakdown = ({
  LifeEnvironment environment,
  String currency,
  int totalMinor,
  List<CategoryShare> items,
});

/// The largest expense categories in [totals], one breakdown per side and
/// currency (sides in [sides] order; within a side [first] leads, the rest
/// by code). Income is left out, and so is a category whose total is zero
/// or below (only old imported rows can make one): it has no share of
/// what was spent. A side or currency with nothing spent has no
/// breakdown.
///
/// Rows run largest first; on a tie a named category before "no
/// category", then by name ignoring capitals, then as written, so the
/// order never depends on the order [totals] come in. With more than
/// [limit] categories, the first `limit - 1` are kept and the rest become
/// one [CategoryKind.other] row, shown last: never more than [limit] rows.
///
/// Shares are in basis points, rounded by largest remainder: each row
/// gets its share rounded down, then the points still missing from 10000
/// go one each to the rows with the largest remainders (on a tie, the
/// row shown first). They add up to exactly 100% and none is a point or
/// more from exact. Pure.
List<CategoryBreakdown> topCategories(
  List<CategoryTotal> totals, {
  required String first,
  required List<LifeEnvironment> sides,
  int limit = 5,
}) {
  assert(limit >= 2, 'Keep room for one category and Other.');
  final result = <CategoryBreakdown>[];
  for (final side in sides) {
    // currency -> category (null for none) -> total
    final byCurrency = <String, Map<String?, int>>{};
    for (final t in totals) {
      if (t.environment != side || t.direction != MoneyDirection.expense) {
        continue;
      }
      final perCategory = byCurrency.putIfAbsent(t.currency, () => {});
      perCategory[t.category] = (perCategory[t.category] ?? 0) + t.totalMinor;
    }
    final codes = byCurrency.keys.toList()..sort(_firstThenCode(first));
    for (final code in codes) {
      final rows = [
        for (final MapEntry(key: category, value: total)
            in byCurrency[code]!.entries)
          if (total > 0) (category: category, total: total),
      ]..sort(_largestFirst);
      if (rows.isEmpty) continue;
      result.add(_breakdown(side, code, rows, limit));
    }
  }
  return result;
}

int _largestFirst(
  ({String? category, int total}) a,
  ({String? category, int total}) b,
) {
  final byTotal = b.total.compareTo(a.total);
  if (byTotal != 0) return byTotal;
  final ca = a.category, cb = b.category;
  if (ca == null || cb == null) {
    return ca == cb ? 0 : (ca == null ? 1 : -1);
  }
  final byName = ca.toLowerCase().compareTo(cb.toLowerCase());
  return byName != 0 ? byName : ca.compareTo(cb);
}

CategoryBreakdown _breakdown(
  LifeEnvironment side,
  String currency,
  List<({String? category, int total})> rows,
  int limit,
) {
  final fold = rows.length > limit;
  final kept = fold ? rows.take(limit - 1).toList() : rows;
  final rest = fold ? rows.skip(limit - 1).toList() : rows.take(0).toList();
  final parts = <(CategoryKind, String?, int, int)>[
    for (final r in kept)
      (
        r.category == null ? CategoryKind.uncategorised : CategoryKind.named,
        r.category,
        r.total,
        0,
      ),
    if (fold)
      (
        CategoryKind.other,
        null,
        rest.fold<int>(0, (s, r) => s + r.total),
        rest.length,
      ),
  ];
  final total = parts.fold<int>(0, (s, p) => s + p.$3);
  final points = _basisPoints([for (final p in parts) p.$3], total);
  return (
    environment: side,
    currency: currency,
    totalMinor: total,
    items: List.unmodifiable([
      for (var i = 0; i < parts.length; i++)
        (
          kind: parts[i].$1,
          category: parts[i].$2,
          totalMinor: parts[i].$3,
          basisPoints: points[i],
          folded: parts[i].$4,
        ),
    ]),
  );
}

/// Each of [amounts] (all above zero, adding up to [total]) as basis
/// points of [total], by largest remainder so they add up to 10000.
List<int> _basisPoints(List<int> amounts, int total) {
  final whole = BigInt.from(total);
  final scaled = [for (final a in amounts) BigInt.from(a) * BigInt.from(10000)];
  final points = [for (final s in scaled) (s ~/ whole).toInt()];
  final remainders = [for (final s in scaled) s.remainder(whole)];
  var missing = 10000 - points.fold<int>(0, (s, p) => s + p);
  final order = [for (var i = 0; i < amounts.length; i++) i]
    ..sort((a, b) {
      final byRemainder = remainders[b].compareTo(remainders[a]);
      return byRemainder != 0 ? byRemainder : a.compareTo(b);
    });
  for (final i in order) {
    if (missing == 0) break;
    points[i]++;
    missing--;
  }
  return points;
}

/// Orders currency codes with [first] leading and the rest by code.
int Function(String, String) _firstThenCode(String first) => (a, b) {
  if (a == b) return 0;
  if (a == first) return -1;
  if (b == first) return 1;
  return a.compareTo(b);
};
