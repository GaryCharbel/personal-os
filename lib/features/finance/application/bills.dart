import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/recurring_repository.dart';
import '../../../domain/models/recurrence_rule.dart';

/// How many days ahead the Bills view looks for what is due.
const billWindowDays = 30;

/// Calendar days from [from] to [to] (below zero when [to] is earlier),
/// counted on the dates alone: local midnights can be 23 or 25 hours apart
/// across a daylight-saving change. Pure.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// When [due] is, from [today], in words: "overdue by 3 days", "due
/// today", "due tomorrow", "in 5 days". Said in words, never by colour
/// alone. Pure.
String dueWords(DateTime due, DateTime today) {
  final n = daysBetween(today, due);
  if (n == 0) return 'due today';
  if (n == 1) return 'due tomorrow';
  if (n == -1) return 'overdue by 1 day';
  if (n < 0) return 'overdue by ${-n} days';
  return 'in $n days';
}

/// One bill as the Bills view lists it: when it is next due, how far that
/// is from today ([daysAway], below zero when overdue), how many payments
/// are already missed ([missed]: due before today, the next due one
/// included) and how many fall due from its next date to the window's
/// last day ([inWindow], missed ones included) with what they come to
/// ([windowMinor]).
typedef DueBill = ({
  RecurringItem bill,
  DateTime due,
  int daysAway,
  int missed,
  int inWindow,
  int windowMinor,
});

/// What is due in the window on one side, in one currency, one way (bills
/// paid and income expected are never added together), and how many
/// payments that is.
typedef BillTotal = ({
  LifeEnvironment environment,
  String currency,
  MoneyDirection direction,
  int totalMinor,
  int payments,
});

/// The Bills view's list and figures (see [upcomingBills]).
typedef BillsOverview = ({
  List<DueBill> overdue,
  List<DueBill> dueToday,
  List<DueBill> upcoming,
  List<DueBill> later,
  List<RecurringItem> paused,
  List<BillTotal> totals,
});

/// [items] sorted for the Bills view, as of [today]: overdue bills first
/// (the longest overdue first), then those due today, then those due in
/// the next [days] days (today + [days] included), then later ones by
/// date, and paused ones last by name. Bills due on the same day go by
/// name.
///
/// The totals are what is due from today to the window's last day,
/// overdue payments included and every payment counted (a weekly bill
/// four times in 30 days, a bill three months behind three times), one
/// line per side, currency and direction: never added across currencies,
/// across Work and Personal (also when both are shown) or income with
/// bills. Work comes first, then Personal; within a side [first] (the
/// default currency) leads, then the others by code, expenses before
/// income. Paused bills count for nothing. Pure.
BillsOverview upcomingBills(
  List<RecurringItem> items,
  DateTime today, {
  int days = billWindowDays,
  String first = '',
}) {
  final day = today.startOfDay;
  final windowEnd = day.addDays(days + 1); // (not included)
  final overdue = <DueBill>[];
  final dueToday = <DueBill>[];
  final upcoming = <DueBill>[];
  final later = <DueBill>[];
  final paused = <RecurringItem>[];
  final sums = <(LifeEnvironment, String, MoneyDirection), (int, int)>{};
  for (final b in items) {
    if (b.deletedAt != null) continue;
    if (!b.active) {
      paused.add(b);
      continue;
    }
    final due = b.nextDue.startOfDay;
    final away = daysBetween(day, due);
    final rule = RecurrenceRule.decode(b.recurrence);
    // Every payment from the next due one to the window's end. A bill
    // whose rule can't be read counts its next payment alone.
    final dates = rule == null
        ? [if (due.isBefore(windowEnd)) due]
        : [
            for (final d in rule.between(b.seriesStart, due, windowEnd))
              if (!d.startOfDay.isBefore(due)) d,
          ];
    final missed = dates.where((d) => d.startOfDay.isBefore(day)).length;
    final entry = (
      bill: b,
      due: due,
      daysAway: away,
      missed: missed,
      inWindow: dates.length,
      windowMinor: dates.length * b.amountMinor,
    );
    if (away < 0) {
      overdue.add(entry);
    } else if (away == 0) {
      dueToday.add(entry);
    } else if (away <= days) {
      upcoming.add(entry);
    } else {
      later.add(entry);
    }
    if (dates.isNotEmpty) {
      final key = (b.environment, b.currency, b.direction);
      final (total, payments) = sums[key] ?? (0, 0);
      sums[key] = (total + entry.windowMinor, payments + dates.length);
    }
  }
  int byDate(DueBill a, DueBill b) {
    final c = a.due.compareTo(b.due);
    return c != 0 ? c : _byName(a.bill, b.bill);
  }

  int bySide(LifeEnvironment a, LifeEnvironment b) =>
      LifeEnvironment.values.indexOf(a) - LifeEnvironment.values.indexOf(b);
  int byCode(String a, String b) {
    if (a == b) return 0;
    if (a == first) return -1;
    if (b == first) return 1;
    return a.compareTo(b);
  }

  final totals =
      [
        for (final MapEntry(key: (env, code, dir), value: (total, n))
            in sums.entries)
          (
            environment: env,
            currency: code,
            direction: dir,
            totalMinor: total,
            payments: n,
          ),
      ]..sort((a, b) {
        final s = bySide(a.environment, b.environment);
        if (s != 0) return s;
        final c = byCode(a.currency, b.currency);
        if (c != 0) return c;
        // Expenses (bills) before income.
        return b.direction.index - a.direction.index;
      });
  return (
    overdue: overdue..sort(byDate),
    dueToday: dueToday..sort(byDate),
    upcoming: upcoming..sort(byDate),
    later: later..sort(byDate),
    paused: paused..sort(_byName),
    totals: totals,
  );
}

int _byName(RecurringItem a, RecurringItem b) {
  final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// The units a bill can repeat in, as the editor offers them.
enum BillRepeat {
  weekly(RecurrenceFrequency.weekly, 'week', 'Weekly'),
  monthly(RecurrenceFrequency.monthly, 'month', 'Monthly'),
  yearly(RecurrenceFrequency.yearly, 'year', 'Yearly');

  const BillRepeat(this.frequency, this.unit, this.label);
  final RecurrenceFrequency frequency;

  /// One of it, in a sentence ("every 3 months").
  final String unit;

  /// As the editor's choice shows it.
  final String label;

  /// The choice for [f]; monthly for one the editor doesn't offer.
  static BillRepeat of(RecurrenceFrequency f) =>
      values.firstWhere((r) => r.frequency == f, orElse: () => monthly);
}

/// How often a bill repeats, in words: "Every month", "Every 3 months",
/// "Every 2 weeks". "Repeats: not readable" when its rule can't be read.
/// Pure.
String billRepeatWords(String recurrence) {
  final rule = RecurrenceRule.decode(recurrence);
  return rule == null ? 'Repeats: not readable' : rule.describe();
}

/// What the bill editor holds, as typed.
class BillDraft {
  const BillDraft({
    required this.environment,
    required this.direction,
    required this.name,
    required this.amount,
    required this.currency,
    required this.category,
    required this.due,
    required this.repeat,
    required this.every,
    required this.isSubscription,
  });

  /// A new one: a monthly expense first due on [today], in [currency], on
  /// [environment]'s side (null when the page shows both: the editor
  /// asks).
  factory BillDraft.fresh({
    required LifeEnvironment? environment,
    required String currency,
    required DateTime today,
  }) => BillDraft(
    environment: environment,
    direction: MoneyDirection.expense,
    name: '',
    amount: '',
    currency: currency,
    category: '',
    due: today.startOfDay,
    repeat: BillRepeat.monthly,
    every: '1',
    isSubscription: false,
  );

  /// [b] as it is, to change it: its next due date, not its first.
  factory BillDraft.of(RecurringItem b) {
    final rule = RecurrenceRule.decode(b.recurrence);
    return BillDraft(
      environment: b.environment,
      direction: b.direction,
      name: b.name,
      amount: editableAmount(b.amountMinor, b.currency),
      currency: b.currency,
      category: b.category,
      due: b.nextDue.startOfDay,
      repeat: BillRepeat.of(rule?.frequency ?? RecurrenceFrequency.monthly),
      every: '${rule?.interval ?? 1}',
      isSubscription: b.isSubscription,
    );
  }

  /// Null until Work or Personal is chosen.
  final LifeEnvironment? environment;
  final MoneyDirection direction;
  final String name;
  final String amount;
  final String currency;
  final String category;

  /// The first due date of a new bill; the next one of a bill changed.
  final DateTime due;
  final BillRepeat repeat;

  /// How many [repeat] units between payments, as typed ("1" to "99").
  final String every;
  final bool isSubscription;

  BillDraft copyWith({
    LifeEnvironment? environment,
    MoneyDirection? direction,
    String? name,
    String? amount,
    String? currency,
    String? category,
    DateTime? due,
    BillRepeat? repeat,
    String? every,
    bool? isSubscription,
  }) => BillDraft(
    environment: environment ?? this.environment,
    direction: direction ?? this.direction,
    name: name ?? this.name,
    amount: amount ?? this.amount,
    currency: currency ?? this.currency,
    category: category ?? this.category,
    due: due ?? this.due,
    repeat: repeat ?? this.repeat,
    every: every ?? this.every,
    isSubscription: isSubscription ?? this.isSubscription,
  );

  /// The currency code as it will be saved, or null when it isn't one.
  String? get currencyCode => normalizeCurrency(currency);

  /// The amount in minor units of the currency, or null when it can't be
  /// read.
  int? get amountMinor {
    final code = currencyCode;
    return code == null ? null : parseAmount(amount, code);
  }

  /// The number of units between payments, or null when it isn't 1 to 99.
  int? get interval {
    final n = int.tryParse(every.trim());
    return n != null && n >= 1 && n <= maxBillInterval ? n : null;
  }

  /// The rule it will be saved with (every 1 unit while [every] can't be
  /// read; [problem] says so first).
  RecurrenceRule get rule =>
      RecurrenceRule(frequency: repeat.frequency, interval: interval ?? 1);

  /// Why it can't be saved yet, said so it can be fixed; null when it can.
  /// What was typed is explained, never cleaned up.
  String? get problem {
    if (name.trim().isEmpty) return billProblem(name: name);
    if (environment == null) return 'Choose Work or Personal for it.';
    final code = currencyCode;
    if (code == null) return billProblem(name: name, currency: currency);
    final text = amount.trim();
    if (text.isEmpty) return 'Type how much, for example 12.50.';
    final minor = amountMinor;
    if (minor == null) {
      return '“$text” isn’t an amount of $code. Type digits without a '
          'sign, for example 1,234.50.';
    }
    if (interval == null) {
      return 'Type how often in whole numbers: every 1 to $maxBillInterval '
          '${repeat.unit}s.';
    }
    return billProblem(
      name: name,
      amountMinor: minor,
      currency: code,
      category: category,
      rule: rule,
    );
  }

  /// What will be saved, as the page will show it ("Saves as 1,500.00
  /// USD, every month"), so a misread is seen before saving; null while
  /// there's no amount to save.
  String? get preview {
    final code = currencyCode;
    final minor = amountMinor;
    if (code == null || minor == null || minor <= 0 || minor > maxMinor) {
      return null;
    }
    final how = interval == null ? '' : ', ${rule.describe().toLowerCase()}';
    return 'Saves as ${formatAmount(minor, code)}$how';
  }

  /// Whether anything typed or chosen differs from [other] (spaces at
  /// the ends don't count).
  bool differsFrom(BillDraft other) =>
      environment != other.environment ||
      direction != other.direction ||
      name.trim() != other.name.trim() ||
      amount.trim() != other.amount.trim() ||
      currency.trim().toUpperCase() != other.currency.trim().toUpperCase() ||
      category.trim() != other.category.trim() ||
      !due.isSameDay(other.due) ||
      repeat != other.repeat ||
      every.trim() != other.every.trim() ||
      isSubscription != other.isSubscription;
}

// ============================================================= providers

/// The Bills view's list and figures as of the app's today, in the current
/// Work/Personal view; the default currency leads the totals.
final billsOverviewProvider = StreamProvider.autoDispose<BillsOverview>((ref) {
  final today = ref.watch(todayProvider);
  final first = ref.watch(settingsProvider.select((s) => s.currency));
  final env = ref.watch(environmentFilterProvider).environment;
  return ref
      .watch(recurringRepositoryProvider)
      .watchActive(env)
      .map((items) => upcomingBills(items, today, first: first));
});
