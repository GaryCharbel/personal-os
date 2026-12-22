import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';

/// A span of days as yyyy-MM-dd keys: [from] included, [to] not.
typedef DayRange = ({String from, String to});

/// The month [day] is in: its first day up to (not including) the next
/// month's first day. December runs into January. Pure.
DayRange monthRange(DateTime day) => (
  from: dayKey(DateTime(day.year, day.month)),
  to: dayKey(DateTime(day.year, day.month + 1)),
);

/// The first day of the month [n] months from [month]'s. Pure.
DateTime addMonths(DateTime month, int n) =>
    DateTime(month.year, month.month + n);

bool isSameMonth(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month;

/// One day of the list and what happened on it.
typedef DayGroup = ({String day, List<MoneyTransaction> items});

/// [all] by day, the newest day first and, within a day, the latest added
/// first. Ties (added in the same second) keep [all]'s order, which the
/// repository gives by insertion. Pure.
List<DayGroup> groupByDay(List<MoneyTransaction> all) {
  final indexed = [for (var i = 0; i < all.length; i++) (i: i, t: all[i])]
    ..sort((a, b) {
      final c = b.t.day.compareTo(a.t.day);
      if (c != 0) return c;
      final t = b.t.createdAt.compareTo(a.t.createdAt);
      return t != 0 ? t : a.i.compareTo(b.i);
    });
  final groups = <DayGroup>[];
  for (final (i: _, :t) in indexed) {
    if (groups.isEmpty || groups.last.day != t.day) {
      groups.add((day: t.day, items: []));
    }
    groups.last.items.add(t);
  }
  return groups;
}

/// A period's figures in one currency. Nothing here is ever converted.
class CurrencySummary {
  const CurrencySummary({
    required this.currency,
    this.income = 0,
    this.expenses = 0,
  });

  final String currency;
  final int income;
  final int expenses;

  /// Income less expenses (below zero when more went out).
  int get net => income - expenses;
}

/// One summary per currency in [totals], [first] (the default currency)
/// leading and the rest by code. With no totals at all, one empty summary
/// in [first], so the page shows zeros rather than nothing. Pure.
List<CurrencySummary> summarize(
  List<MoneyTotal> totals, {
  required String first,
}) {
  final income = <String, int>{};
  final expenses = <String, int>{};
  for (final t in totals) {
    final into = t.direction == MoneyDirection.income ? income : expenses;
    into[t.currency] = (into[t.currency] ?? 0) + t.totalMinor;
  }
  final codes = {...income.keys, ...expenses.keys}.toList()
    ..sort((a, b) {
      if (a == first) return -1;
      if (b == first) return 1;
      return a.compareTo(b);
    });
  if (codes.isEmpty) return [CurrencySummary(currency: first)];
  return [
    for (final c in codes)
      CurrencySummary(
        currency: c,
        income: income[c] ?? 0,
        expenses: expenses[c] ?? 0,
      ),
  ];
}

/// Categories to offer for what's being typed ([typed]): those already
/// used, spellings that differ only in case merged under the most used
/// one. Those starting with [typed] come first, then those containing it;
/// within each, the most used first. What's typed in full isn't offered
/// again. Matched here, not in SQL (SQLite folds ASCII case only). Pure.
List<String> categorySuggestions(
  List<CategoryUse> used,
  String typed, {
  int limit = 8,
}) {
  final merged = <String, ({String name, int top, int total})>{};
  for (final u in used) {
    final key = u.category.toLowerCase();
    final was = merged[key];
    if (was == null) {
      merged[key] = (name: u.category, top: u.uses, total: u.uses);
    } else {
      final better = u.uses > was.top;
      merged[key] = (
        name: better ? u.category : was.name,
        top: better ? u.uses : was.top,
        total: was.total + u.uses,
      );
    }
  }
  final q = typed.trim().toLowerCase();
  final hits = [
    for (final MapEntry(key: key, value: v) in merged.entries)
      if (key != q && key.contains(q)) (key: key, name: v.name, uses: v.total),
  ];
  hits.sort((a, b) {
    final pa = a.key.startsWith(q), pb = b.key.startsWith(q);
    if (pa != pb) return pa ? -1 : 1;
    final u = b.uses.compareTo(a.uses);
    return u != 0 ? u : a.key.compareTo(b.key);
  });
  return [for (final h in hits.take(limit)) h.name];
}

/// What the transaction editor holds, as typed.
class TransactionDraft {
  const TransactionDraft({
    required this.environment,
    required this.direction,
    required this.amount,
    required this.currency,
    required this.category,
    required this.note,
    required this.day,
  });

  /// A new one: an expense on [today], in [currency], on [environment]'s
  /// side (null when the page shows both: the editor asks).
  factory TransactionDraft.fresh({
    required LifeEnvironment? environment,
    required String currency,
    required DateTime today,
  }) => TransactionDraft(
    environment: environment,
    direction: MoneyDirection.expense,
    amount: '',
    currency: currency,
    category: '',
    note: '',
    day: today.startOfDay,
  );

  /// [t] as it is, to change it.
  factory TransactionDraft.of(MoneyTransaction t) => TransactionDraft(
    environment: t.environment,
    direction: t.direction,
    amount: editableAmount(t.amountMinor, t.currency),
    currency: t.currency,
    category: t.category,
    note: t.description,
    day: parseDayKey(t.day),
  );

  /// Null until Work or Personal is chosen.
  final LifeEnvironment? environment;
  final MoneyDirection direction;
  final String amount;
  final String currency;
  final String category;
  final String note;
  final DateTime day;

  TransactionDraft copyWith({
    LifeEnvironment? environment,
    MoneyDirection? direction,
    String? amount,
    String? currency,
    String? category,
    String? note,
    DateTime? day,
  }) => TransactionDraft(
    environment: environment ?? this.environment,
    direction: direction ?? this.direction,
    amount: amount ?? this.amount,
    currency: currency ?? this.currency,
    category: category ?? this.category,
    note: note ?? this.note,
    day: day ?? this.day,
  );

  /// The currency code as it will be saved, or null when it isn't one.
  String? get currencyCode => normalizeCurrency(currency);

  /// The amount in minor units of the currency, or null when it can't be
  /// read.
  int? get amountMinor {
    final code = currencyCode;
    return code == null ? null : parseAmount(amount, code);
  }

  /// Why it can't be saved yet, said so it can be fixed; null when it can.
  String? get problem {
    if (environment == null) return 'Choose Work or Personal for it.';
    final code = currencyCode;
    if (code == null) {
      return transactionProblem(amountMinor: 1, currency: currency, day: '');
    }
    final text = amount.trim();
    if (text.isEmpty) return 'Type how much, for example 12.50.';
    final minor = amountMinor;
    if (minor == null) {
      final decimals = currencyDecimals(code);
      final fraction = RegExp(r'^[0-9,]*\.([0-9]+)$').firstMatch(text);
      if (fraction != null && fraction.group(1)!.length > decimals) {
        return decimals == 0
            ? '$code is counted in whole amounts: leave out the decimals.'
            : '$code amounts have at most $decimals decimals.';
      }
      return '“$text” isn’t an amount. Type digits, for example 1,234.50.';
    }
    return transactionProblem(
      amountMinor: minor,
      currency: code,
      day: dayKey(day),
      category: category,
    );
  }

  /// Whether anything typed or chosen differs from [other] (spaces at
  /// the ends don't count).
  bool differsFrom(TransactionDraft other) =>
      environment != other.environment ||
      direction != other.direction ||
      amount.trim() != other.amount.trim() ||
      currency.trim().toUpperCase() != other.currency.trim().toUpperCase() ||
      category.trim() != other.category.trim() ||
      note.trim() != other.note.trim() ||
      !day.isSameDay(other.day);
}

// ============================================================= providers

/// The month the Finance page shows (its first day); starts on today's.
class FinanceMonthController extends Notifier<DateTime> {
  @override
  DateTime build() => ref.read(todayProvider).startOfMonth;

  void previous() => state = addMonths(state, -1);
  void next() => state = addMonths(state, 1);
  void thisMonth() => state = ref.read(todayProvider).startOfMonth;
}

final financeMonthProvider =
    NotifierProvider.autoDispose<FinanceMonthController, DateTime>(
      FinanceMonthController.new,
    );

/// The shown month's transactions in the current Work/Personal view.
final financeTransactionsProvider =
    StreamProvider.autoDispose<List<MoneyTransaction>>((ref) {
      final range = monthRange(ref.watch(financeMonthProvider));
      return ref
          .watch(financeRepositoryProvider)
          .watchMonth(
            range.from,
            range.to,
            ref.watch(environmentFilterProvider).environment,
          );
    });

/// The shown month's figures, one summary per currency, the default
/// currency first.
final financeSummaryProvider =
    StreamProvider.autoDispose<List<CurrencySummary>>((ref) {
      final range = monthRange(ref.watch(financeMonthProvider));
      final first = ref.watch(settingsProvider.select((s) => s.currency));
      return ref
          .watch(financeRepositoryProvider)
          .watchTotals(
            range.from,
            range.to,
            ref.watch(environmentFilterProvider).environment,
          )
          .map((totals) => summarize(totals, first: first));
    });

/// The categories used on [env]'s side (both when null), for suggestions.
final financeCategoriesProvider = StreamProvider.autoDispose
    .family<List<CategoryUse>, LifeEnvironment?>(
      (ref, env) => ref.watch(financeRepositoryProvider).watchCategories(env),
    );
