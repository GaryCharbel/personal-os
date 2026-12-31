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

import 'package:intl/intl.dart';

import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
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

// ============================================================ the summary

/// How far back a Finance summary looks: the last 3, 6 or 12 calendar
/// months, ending with this month.
enum SummaryPeriod {
  three(3),
  six(6),
  twelve(12);

  const SummaryPeriod(this.months);

  /// How many calendar months, this one included.
  final int months;

  /// As the period switch shows it ("6 months").
  String get label => '$months months';
}

/// The months a summary covers: [months] calendar months from [fromMonth]
/// (its first day), and their days as keys ([range]).
typedef SummaryWindow = ({DateTime fromMonth, int months, DayRange range});

/// The [period]'s months ending with [today]'s month (today being the
/// app's day, never the clock read here). Runs across year ends. Pure.
SummaryWindow summaryWindow(DateTime today, SummaryPeriod period) {
  final from = lastMonths(today, period.months);
  return (
    fromMonth: from,
    months: period.months,
    range: monthsRange(from, period.months),
  );
}

/// A total too large to keep: two figures added up past what an `int`
/// holds (2^63 minor units). Said so it can be acted on.
class TotalTooLarge implements Exception {
  const TotalTooLarge();

  @override
  String toString() =>
      'A total is too large to add up (integer overflow): it passes the '
      'largest figure a total can hold.';
}

/// [totals] with spellings of a category that differ only in capitals
/// ("Food", "food") made one row on each side, in each currency and
/// direction: their totals and entry counts added up. The row is named
/// after the spelling with the most entries; on a tie, the spelling that
/// sorts first by character code (so capitals before small letters:
/// "Food" before "food"), whatever order [totals] come in. "No category"
/// (null) stays its own row. Rows keep the order of each group's first
/// spelling. Matched here, not in SQL, because SQLite folds only ASCII
/// capitals ("É" and "é" are merged here too). Throws [TotalTooLarge] when
/// spellings add up past the largest `int`. Pure.
List<CategoryTotal> mergeCategorySpellings(List<CategoryTotal> totals) {
  final groups =
      <
        (LifeEnvironment, MoneyDirection, String, String?),
        ({String? name, int nameCount, int total, int count})
      >{};
  for (final t in totals) {
    final key = (
      t.environment,
      t.direction,
      t.currency,
      t.category?.toLowerCase(),
    );
    final was = groups[key];
    if (was == null) {
      groups[key] = (
        name: t.category,
        nameCount: t.count,
        total: t.totalMinor,
        count: t.count,
      );
      continue;
    }
    final better =
        t.count > was.nameCount ||
        (t.count == was.nameCount &&
            t.category != null &&
            t.category!.compareTo(was.name!) < 0);
    groups[key] = (
      name: better ? t.category : was.name,
      nameCount: better ? t.count : was.nameCount,
      total: _add(was.total, t.totalMinor),
      count: was.count + t.count,
    );
  }
  return [
    for (final MapEntry(key: k, value: v) in groups.entries)
      (
        environment: k.$1,
        direction: k.$2,
        currency: k.$3,
        category: v.name,
        totalMinor: v.total,
        count: v.count,
      ),
  ];
}

/// [a] + [b], or [TotalTooLarge] when the sum doesn't fit in an `int`.
int _add(int a, int b) {
  final sum = a + b;
  if ((a > 0 && b > 0 && sum < 0) || (a < 0 && b < 0 && sum >= 0)) {
    throw const TotalTooLarge();
  }
  return sum;
}

/// One currency on one side over the period: its [figures] (income,
/// expenses, net), every month of the period ([months], empty ones as
/// zeros), and where the money went ([categories]; null when nothing was
/// spent).
typedef CurrencyBlock = ({
  CurrencySummary figures,
  List<MonthFigures> months,
  CategoryBreakdown? categories,
});

/// One side's part of a summary: a block per currency it has, default
/// currency first. [hasEntries] is false when the side has nothing in the
/// period; it then has one block of zeros in the default currency.
typedef SideBlock = ({
  LifeEnvironment environment,
  bool hasEntries,
  List<CurrencyBlock> currencies,
});

/// The summary of [window] put together from what SQLite added up: the
/// period's [totals], the same per month ([monthTotals]) and per category
/// ([categoryTotals], spellings merged ignoring capitals before the
/// largest are picked). One [SideBlock] per side in [sides] (Work before
/// Personal), never Work and Personal added together; within a side one
/// block per currency, [first] leading, never converted. At most [limit]
/// category rows per block. Pure.
List<SideBlock> periodSummary({
  required List<MoneyTotal> totals,
  required List<MonthTotal> monthTotals,
  required List<CategoryTotal> categoryTotals,
  required SummaryWindow window,
  required String first,
  required List<LifeEnvironment> sides,
  int limit = 5,
}) {
  final figures = summarize(totals, first: first, sides: sides);
  final trends = monthlyTrend(
    monthTotals,
    fromMonth: window.fromMonth,
    months: window.months,
    first: first,
    sides: sides,
  );
  final breakdowns = topCategories(
    mergeCategorySpellings(categoryTotals),
    first: first,
    sides: sides,
    limit: limit,
  );
  final zeros = List<MonthFigures>.unmodifiable([
    for (var i = 0; i < window.months; i++)
      (month: addMonths(window.fromMonth, i), income: 0, expenses: 0, net: 0),
  ]);
  return [
    for (final side in sides)
      (
        environment: side,
        hasEntries: totals.any((t) => t.environment == side),
        currencies: List.unmodifiable([
          for (final f in figures)
            if (f.environment == side)
              (
                figures: f,
                months:
                    trends
                        .where((t) => t.environment == side)
                        .where((t) => t.currency == f.currency)
                        .map((t) => t.months)
                        .firstOrNull ??
                    zeros,
                categories: breakdowns
                    .where((b) => b.environment == side)
                    .where((b) => b.currency == f.currency)
                    .firstOrNull,
              ),
        ]),
      ),
  ];
}

/// A share in basis points as an exact percentage: 4250 is "42.5%", 3333
/// is "33.33%", 10000 is "100%". Exact, so a breakdown's shares still add
/// up to 100% as shown. Pure.
String shareText(int basisPoints) {
  final whole = basisPoints ~/ 100;
  final hundredths = basisPoints % 100;
  if (hundredths == 0) return '$whole%';
  if (hundredths % 10 == 0) return '$whole.${hundredths ~/ 10}%';
  return '$whole.${hundredths.toString().padLeft(2, '0')}%';
}

/// [minor] of [currency] as a short figure for a chart's scale, without
/// the code. Below 1,000 units it is exact: whole units when the figure is
/// whole ("950"), otherwise with the currency's own decimals ("1.50",
/// "1.500" in dinars, "0.50"). From 1,000 units it is short: "1.5k",
/// "20k", "1.2M", "15B", cut (never rounded up) to one decimal, so a
/// figure with more digits than that reads a little low ("1.9k" for
/// 1,999). The tops [niceAxisMax] picks have at most two significant
/// digits, so every scale label is exact in any currency; the exact
/// monthly figures are written out under the chart. Integer arithmetic
/// only. Pure.
String compactAmount(int minor, String currency) {
  if (minor < 0) return '-${compactAmount(-minor, currency)}';
  final decimals = currencyDecimals(currency);
  var unit = 1;
  for (var i = 0; i < decimals; i++) {
    unit *= 10;
  }
  final whole = minor ~/ unit;
  if (whole < 1000 && minor % unit != 0) {
    return formatFigure(minor, decimals: decimals);
  }
  for (final (size, suffix) in const [
    (1000000000000, 'T'),
    (1000000000, 'B'),
    (1000000, 'M'),
    (1000, 'k'),
  ]) {
    if (whole < size) continue;
    final tenths = whole * 10 ~/ size;
    final rest = tenths % 10;
    return rest == 0
        ? '${tenths ~/ 10}$suffix'
        : '${tenths ~/ 10}.$rest$suffix';
  }
  return '$whole';
}

/// A currency's months as a screen reader says them, every month and
/// figure written out: "Personal, USD, month by month: December 2026:
/// income 1,500.00 USD, expenses 200.00 USD, net 1,300.00 USD. ...". The
/// chart's text alternative. Pure.
String trendDescription(
  LifeEnvironment environment,
  String currency,
  List<MonthFigures> months,
) {
  final parts = [
    for (final f in months)
      '${DateFormat('MMMM yyyy').format(f.month)}: '
          'income ${formatAmount(f.income, currency)}, '
          'expenses ${formatAmount(f.expenses, currency)}, '
          'net ${formatAmount(f.net, currency)}.',
  ];
  return '${environment.label}, $currency, month by month: '
      '${parts.join(' ')}';
}

/// Whether [error] is a sum too large to add up: [TotalTooLarge], or
/// SQLite's integer overflow. Pure.
bool isTotalTooLarge(Object error) =>
    error is TotalTooLarge || '$error'.toLowerCase().contains('overflow');

/// What went wrong loading a summary of [period], said so it can be acted
/// on. A sum too large to add up ([isTotalTooLarge]) says so, offers the
/// shorter periods there are (none on 3 months) and says to look in the
/// Month view for an entry typed with far too many digits; anything else
/// is passed on as it is. Pure.
String summaryErrorText(Object error, {required SummaryPeriod period}) {
  if (!isTotalTooLarge(error)) return '$error';
  final shorter = switch (period) {
    SummaryPeriod.three => '',
    SummaryPeriod.six => 'Pick 3 months (1), or look',
    SummaryPeriod.twelve => 'Pick a shorter period (1 or 2), or look',
  };
  final look = shorter.isEmpty ? 'Look' : shorter;
  return 'The totals for this period are too large to add up. $look in '
      'the Month view for an entry typed with far too many digits and '
      'change it.';
}
