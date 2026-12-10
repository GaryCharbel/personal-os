import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'recurrence_rule.freezed.dart';
part 'recurrence_rule.g.dart';

enum RecurrenceFrequency { daily, weekly, monthly, yearly }

const _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// A small, RRULE-like recurrence description.
///
/// All calculations happen in *local wall-clock time*: an occurrence keeps the
/// anchor's hour and minute even across daylight-saving changes. Monthly rules
/// on days that don't exist in a month (e.g. the 31st) fall on the last day of
/// that month instead of skipping it.
@freezed
abstract class RecurrenceRule with _$RecurrenceRule {
  const RecurrenceRule._();

  const factory RecurrenceRule({
    required RecurrenceFrequency frequency,
    @Default(1) int interval,

    /// ISO weekdays (DateTime.monday = 1 ... DateTime.sunday = 7).
    /// Only used for [RecurrenceFrequency.weekly]; empty = anchor's weekday.
    @Default(<int>[]) List<int> weekdays,

    /// Last allowed occurrence (inclusive), local time.
    DateTime? until,

    /// Maximum number of occurrences including the first.
    int? count,
  }) = _RecurrenceRule;

  factory RecurrenceRule.fromJson(Map<String, dynamic> json) =>
      _$RecurrenceRuleFromJson(json);

  static RecurrenceRule? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return RecurrenceRule.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());

  static const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
  static const weekdaysOnly = RecurrenceRule(
    frequency: RecurrenceFrequency.weekly,
    weekdays: [1, 2, 3, 4, 5],
  );

  List<int> _effectiveWeekdays(DateTime anchor) {
    final days = weekdays.where((d) => d >= 1 && d <= 7).toSet().toList()
      ..sort();
    return days.isEmpty ? [anchor.weekday] : days;
  }

  /// Lazily yields every occurrence of the series starting at [anchor]
  /// (respecting [until] and [count]), in chronological order.
  Iterable<DateTime> occurrences(DateTime anchor) sync* {
    final step = interval < 1 ? 1 : interval;
    var emitted = 0;
    bool allowed(DateTime d) =>
        (until == null || !d.isAfter(until!)) &&
        (count == null || emitted < count!);

    switch (frequency) {
      case RecurrenceFrequency.daily:
        for (var i = 0; ; i++) {
          final d = _addDays(anchor, i * step);
          if (!allowed(d)) return;
          emitted++;
          yield d;
        }
      case RecurrenceFrequency.weekly:
        final days = _effectiveWeekdays(anchor);
        // Monday of the anchor's week.
        final weekStart = _addDays(anchor, -(anchor.weekday - 1));
        for (var w = 0; ; w += step) {
          for (final wd in days) {
            final d = _addDays(weekStart, w * 7 + (wd - 1));
            if (d.isBefore(anchor)) continue;
            if (!allowed(d)) return;
            emitted++;
            yield d;
          }
        }
      case RecurrenceFrequency.monthly:
        for (var i = 0; ; i++) {
          final d = _addMonths(anchor, i * step);
          if (!allowed(d)) return;
          emitted++;
          yield d;
        }
      case RecurrenceFrequency.yearly:
        for (var i = 0; ; i++) {
          final d = _addMonths(anchor, i * step * 12);
          if (!allowed(d)) return;
          emitted++;
          yield d;
        }
    }
  }

  /// First occurrence strictly after [after], or null when the series ended.
  DateTime? nextAfter(DateTime anchor, DateTime after) {
    for (final d in occurrences(_fastForward(anchor, after))) {
      if (d.isAfter(after)) return d;
    }
    return null;
  }

  /// Occurrences with `from <= d < to`. [limit] guards runaway expansion.
  List<DateTime> between(
    DateTime anchor,
    DateTime from,
    DateTime to, {
    int limit = 500,
  }) {
    final result = <DateTime>[];
    final start = _fastForward(anchor, from.subtract(const Duration(days: 1)));
    for (final d in occurrences(start)) {
      if (!d.isBefore(to)) break;
      if (!d.isBefore(from)) result.add(d);
      if (result.length >= limit) break;
    }
    return result;
  }

  /// Jumps the anchor forward close to [target] without changing the series,
  /// so long-running series don't iterate from the beginning. Disabled when a
  /// [count] limit applies because the occurrence index then matters.
  DateTime _fastForward(DateTime anchor, DateTime target) {
    if (count != null || !target.isAfter(anchor)) return anchor;
    final step = interval < 1 ? 1 : interval;
    switch (frequency) {
      case RecurrenceFrequency.daily:
        final days = _dayDiff(anchor, target);
        final periods = days ~/ step - 1;
        return periods > 0 ? _addDays(anchor, periods * step) : anchor;
      case RecurrenceFrequency.weekly:
        // Jump whole multiples of the interval, keeping the anchor's weekday
        // (it's the implied weekday when [weekdays] is empty). Occurrences
        // earlier in the landing week are before `target` by construction.
        final weeks = _dayDiff(anchor, target) ~/ 7;
        final periods = weeks ~/ step - 1;
        if (periods <= 0) return anchor;
        return _addDays(anchor, periods * step * 7);
      case RecurrenceFrequency.monthly:
      case RecurrenceFrequency.yearly:
        // Month arithmetic clamps days, so re-anchoring would drift the
        // day-of-month. Iteration is cheap enough (<= 12/yr).
        return anchor;
    }
  }

  String describe() {
    final n = interval < 1 ? 1 : interval;
    final base = switch (frequency) {
      RecurrenceFrequency.daily => n == 1 ? 'Every day' : 'Every $n days',
      RecurrenceFrequency.weekly => _describeWeekly(n),
      RecurrenceFrequency.monthly => n == 1 ? 'Every month' : 'Every $n months',
      RecurrenceFrequency.yearly => n == 1 ? 'Every year' : 'Every $n years',
    };
    final limits = [
      if (count != null) '$count times',
      if (until != null)
        'until ${until!.year}-${_two(until!.month)}-${_two(until!.day)}',
    ];
    return limits.isEmpty ? base : '$base, ${limits.join(', ')}';
  }

  String _describeWeekly(int n) {
    final days = weekdays.where((d) => d >= 1 && d <= 7).toSet().toList()
      ..sort();
    final prefix = n == 1 ? 'Every week' : 'Every $n weeks';
    if (days.isEmpty) return prefix;
    if (n == 1 && days.length == 5 && days.last == 5) return 'Every weekday';
    if (n == 1 && days.length == 7) return 'Every day';
    return '$prefix on ${days.map((d) => _weekdayShort[d - 1]).join(', ')}';
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

/// Adds calendar days in local wall-clock time (DST safe).
DateTime _addDays(DateTime d, int days) =>
    DateTime(d.year, d.month, d.day + days, d.hour, d.minute, d.second);

/// Adds months, clamping the day to the target month's last day.
DateTime _addMonths(DateTime d, int months) {
  final totalMonths = d.year * 12 + (d.month - 1) + months;
  final year = totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  final day = d.day > lastDay ? lastDay : d.day;
  return DateTime(year, month, day, d.hour, d.minute, d.second);
}

int _dayDiff(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
