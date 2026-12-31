/// This month's AI spend, kept outside the database as well, so that
/// restoring an older backup, opening another database file or losing
/// usage rows never lowers it: per calendar month, the highest settled
/// spend the app has ever counted. The spend guard uses the higher of this
/// figure and the database's.
///
/// The file (`ai_spend.json`) holds only a format version, month keys
/// ("2027-01") and whole micro-dollars: no text, no key, nothing personal.
/// These functions read, raise and write it; they never throw.
library;

import 'dart:convert';

import '../models/ai_limits.dart';

/// The format of `ai_spend.json` these functions read and write. A file
/// in any other format counts as zero (the database's figure applies) and
/// is rewritten.
const spendFileVersion = 1;

/// The highest month figure believed. The stop amount is at most
/// [aiStopCapCents] ($50), so a month above twenty times that can only be
/// a damaged file: such a figure is left out (and never stored).
const maxBelievableMonthMicros = aiStopCapCents * 10000 * 20;

/// Remembers a month's highest settled spend and gives the figure in force.
abstract interface class SpendHighWater {
  /// Records that [settledMicros] is settled in [month] (a [spendMonthKey])
  /// and returns the month's figure in force: the higher of it and the
  /// highest recorded for that month before. Never throws.
  int raise(String month, int settledMicros);
}

/// The key of the month [day] falls in: "2027-01".
String spendMonthKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}';

/// The key of the month before [key].
String previousMonthKey(String key) {
  final year = int.parse(key.substring(0, 4));
  final month = int.parse(key.substring(5));
  return month == 1
      ? spendMonthKey(DateTime(year - 1, 12))
      : spendMonthKey(DateTime(year, month - 1));
}

final _monthKey = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

/// The months [text] holds, each with its figure. A missing, empty or
/// damaged file, another format version, or no months gives none; a key
/// that isn't a month and a figure that isn't a whole number from 0 to
/// [maxBelievableMonthMicros] are left out, the rest kept.
Map<String, int> readSpendFile(String? text) {
  if (text == null || text.trim().isEmpty) return {};
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return {};
  }
  if (decoded is! Map || decoded['version'] != spendFileVersion) return {};
  final months = decoded['months'];
  if (months is! Map) return {};
  return {
    for (final MapEntry(:key, :value) in months.entries)
      if (key is String &&
          _monthKey.hasMatch(key) &&
          value is int &&
          value >= 0 &&
          value <= maxBelievableMonthMicros)
        key: value,
  };
}

/// [months] with [month] raised to [micros] if that is higher (never
/// lowered), stored from 0 to [maxBelievableMonthMicros]. Months before
/// the one ahead of [month] are dropped; a later month (written while the
/// clock was ahead, or the clock is now behind) is kept but not used for
/// [month]. [months] itself is left as it was.
Map<String, int> raiseSpend(Map<String, int> months, String month, int micros) {
  final stored = micros.clamp(0, maxBelievableMonthMicros);
  final previous = previousMonthKey(month);
  return {
    for (final MapEntry(:key, :value) in months.entries)
      if (key.compareTo(previous) >= 0) key: value,
    month: stored > highWaterFor(months, month)
        ? stored
        : highWaterFor(months, month),
  };
}

/// The figure kept for [month] (the month the clock shows), or 0.
int highWaterFor(Map<String, int> months, String month) => months[month] ?? 0;

/// The file's text for [months]: the format version and the months in
/// order.
String writeSpendFile(Map<String, int> months) => jsonEncode({
  'version': spendFileVersion,
  'months': {for (final key in months.keys.toList()..sort()) key: months[key]},
});
