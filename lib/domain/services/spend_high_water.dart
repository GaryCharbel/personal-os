/// This month's AI spend, kept outside the database as well, so that
/// restoring an older backup, opening another database file or losing
/// usage rows never lowers it, and spend after that still counts in full.
///
/// Per calendar month the file keeps the highest figure the app has
/// counted (`high`) and a carried offset (`carry`): spend counted earlier
/// that the database no longer holds. The figure in force for settled
/// spend is the database's settled sum plus the carry. Whenever the
/// database holds less than that would need to reach `high`, the carry
/// grows to make up the difference, so the figure never goes down within
/// a month, and every dollar settled afterwards raises it by a dollar.
///
/// The file (`ai_spend.json`) holds only a format version, month keys
/// ("2027-01") and whole micro-dollars: no text, no key, nothing personal.
/// These functions read, count and write it; they never throw.
library;

import 'dart:convert';

import '../models/ai_limits.dart';

/// The format of `ai_spend.json` these functions write. Version 1 (one
/// figure per month, no carry) is still read; any other format counts as
/// zero (the database's figure applies) and is rewritten.
const spendFileVersion = 2;

/// The highest high or carry believed. The stop amount is at most
/// [aiStopCapCents] ($50), so a month above twenty times that can only be
/// a damaged file: such a figure is left out (and never stored).
const maxBelievableMonthMicros = aiStopCapCents * 10000 * 20;

/// How many months the file keeps: the newest three by key, plus always
/// the month being counted.
const spendMonthsKept = 3;

/// What the file keeps for one month, in micro-dollars.
class MonthHighWater {
  const MonthHighWater({this.high = 0, this.carry = 0});

  /// The highest figure counted this month.
  final int high;

  /// Spend counted earlier this month that the database no longer holds;
  /// it is added to the database's settled sum.
  final int carry;

  @override
  bool operator ==(Object other) =>
      other is MonthHighWater && other.high == high && other.carry == carry;

  @override
  int get hashCode => Object.hash(high, carry);

  @override
  String toString() => 'MonthHighWater(high: $high, carry: $carry)';
}

/// Remembers a month's spend and gives the figure in force.
abstract interface class SpendHighWater {
  /// Counts [settledMicros] (the database's settled sum) for [month] (a
  /// [spendMonthKey]) with [countKeptMonth] and returns
  /// the figure in force for settled spend: the sum plus the month's
  /// carry. Never throws.
  int raise(String month, int settledMicros);

  /// Records that a restore replaced the database: [figureBefore] was the
  /// figure in force just before it and [settledAfter] is the database's
  /// settled sum after it (see [restoredMonth]). A restore made while the
  /// clock is set back does not correct later months' carries, so it can
  /// count high (allowed). Never throws.
  void restored(
    String month, {
    required int figureBefore,
    required int settledAfter,
  });
}

int _bounded(int micros) => micros.clamp(0, maxBelievableMonthMicros);

/// Counts the database's settled sum [settledMicros] against what was
/// [kept] for the month (nothing yet: null). If the sum plus the carry is
/// below the highest figure, the database lost rows (a restore, another
/// database file, rows deleted while the app was closed) and the carry
/// grows to make up the difference. The figure is the sum plus the carry;
/// the highest figure is raised to it. A negative sum counts as zero.
({MonthHighWater next, int figure}) countMonth(
  MonthHighWater? kept,
  int settledMicros,
) {
  final settled = settledMicros < 0 ? 0 : settledMicros;
  final high = kept?.high ?? 0;
  var carry = kept?.carry ?? 0;
  if (settled + carry < high) carry = high - settled;
  final figure = settled + carry;
  return (
    next: MonthHighWater(
      high: _bounded(figure > high ? figure : high),
      carry: _bounded(carry),
    ),
    figure: figure,
  );
}

/// What counts as kept for [month] (a [spendMonthKey]) when it is counted:
/// the largest high and the SUM of the carries among the kept months from
/// [month] onward, or null when none is kept. The month's rows are every
/// row from its first day on (there is no upper bound), so they include
/// every later month's: its figure can never be below a later month's,
/// and each later month's lost rows (a separate loss) are missing from it
/// too. This matters when the clock is set back a month after a restore.
MonthHighWater? keptForMonth(Map<String, MonthHighWater> months, String month) {
  MonthHighWater? kept;
  for (final MapEntry(:key, :value) in months.entries) {
    if (key.compareTo(month) < 0) continue;
    kept = kept == null
        ? value
        : MonthHighWater(
            high: value.high > kept.high ? value.high : kept.high,
            carry: kept.carry + value.carry,
          );
  }
  return kept;
}

/// The sum of the carries kept for the months after [month].
int laterCarry(Map<String, MonthHighWater> months, String month) => months
    .entries
    .where((e) => e.key.compareTo(month) > 0)
    .fold(0, (sum, e) => sum + e.value.carry);

/// Counts [month] at the database's settled sum [settledMicros] against
/// [keptForMonth], and gives the figure in force and what to store for
/// [month]: its own part only, the carry less the later months' carries
/// (never below 0), so a later month's carry is never stored twice after
/// the clock goes forward and back. Within a month the figure never goes
/// down.
({MonthHighWater own, int figure}) countKeptMonth(
  Map<String, MonthHighWater> months,
  String month,
  int settledMicros,
) {
  final counted = countMonth(keptForMonth(months, month), settledMicros);
  return (
    own: MonthHighWater(
      high: counted.next.high,
      carry: _bounded(counted.next.carry - laterCarry(months, month)),
    ),
    figure: counted.figure,
  );
}

/// What to store for [month] right after a restore (see [afterRestore]):
/// its own part of the carry, less the later months' carries (never below
/// 0). A restore made while the clock is set back to an earlier month does
/// not correct the later months' carries, so it can count high (allowed:
/// never low).
MonthHighWater restoredMonth(
  Map<String, MonthHighWater> months,
  String month, {
  required int figureBefore,
  required int settledAfter,
}) {
  final whole = afterRestore(
    figureBefore: figureBefore,
    settledAfter: settledAfter,
  );
  return MonthHighWater(
    high: whole.high,
    carry: _bounded(whole.carry - laterCarry(months, month)),
  );
}

/// The month right after a restore: the figure stays what it was just
/// before it ([figureBefore]), whatever the restored rows add up to
/// ([settledAfter]): the carry makes up what they lack, and is zero when
/// they hold as much or more, so rows a restore brings back are not
/// counted twice. A backup holding more than [figureBefore] counts all of
/// it.
MonthHighWater afterRestore({
  required int figureBefore,
  required int settledAfter,
}) {
  final before = figureBefore < 0 ? 0 : figureBefore;
  final settled = settledAfter < 0 ? 0 : settledAfter;
  final carry = before > settled ? before - settled : 0;
  return MonthHighWater(
    high: _bounded(settled + carry),
    carry: _bounded(carry),
  );
}

/// The key of the month [day] falls in: "2027-01".
String spendMonthKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}';

final _monthKey = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

bool _believable(Object? value) =>
    value is int && value >= 0 && value <= maxBelievableMonthMicros;

/// The months [text] holds, and whether the file is in an older format
/// (version 1: one figure per month, read as the highest with no carry)
/// and should be written again. A missing, empty or damaged file, another
/// format version, or no months gives none. A key that isn't a month is
/// left out; a high or carry that isn't a whole number from 0 to
/// [maxBelievableMonthMicros] is left out for that field (it counts as
/// 0), and a month with neither is left out.
({Map<String, MonthHighWater> months, bool outdated}) readSpendFile(
  String? text,
) {
  const none = (months: <String, MonthHighWater>{}, outdated: false);
  if (text == null || text.trim().isEmpty) return none;
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return none;
  }
  if (decoded is! Map) return none;
  final version = decoded['version'];
  if (version != 1 && version != spendFileVersion) return none;
  final months = decoded['months'];
  if (months is! Map) return none;
  final read = <String, MonthHighWater>{};
  for (final MapEntry(:key, :value) in months.entries) {
    if (key is! String || !_monthKey.hasMatch(key)) continue;
    if (version == 1) {
      if (_believable(value)) read[key] = MonthHighWater(high: value as int);
      continue;
    }
    if (value is! Map) continue;
    final high = value['high'];
    final carry = value['carry'];
    if (!_believable(high) && !_believable(carry)) continue;
    read[key] = MonthHighWater(
      high: _believable(high) ? high as int : 0,
      carry: _believable(carry) ? carry as int : 0,
    );
  }
  return (months: read, outdated: version != spendFileVersion);
}

/// [months] with [month] set to [entry], keeping the [spendMonthsKept]
/// newest months by key and always [month] itself. The newest month in
/// the file, not [month], decides what goes, so a clock that jumped ahead
/// and back never loses the month it shows. [months] itself is left as it
/// was.
Map<String, MonthHighWater> keepMonth(
  Map<String, MonthHighWater> months,
  String month,
  MonthHighWater entry,
) {
  final next = {...months, month: entry};
  final keys = next.keys.toList()..sort();
  final dropped = keys.length > spendMonthsKept
      ? keys.length - spendMonthsKept
      : 0;
  final newest = keys.skip(dropped).toSet();
  return {
    for (final key in keys)
      if (newest.contains(key) || key == month) key: next[key]!,
  };
}

/// The file's text for [months]: the format version and the months in
/// order, each with its high and carry.
String writeSpendFile(Map<String, MonthHighWater> months) => jsonEncode({
  'version': spendFileVersion,
  'months': {
    for (final key in months.keys.toList()..sort())
      key: {'high': months[key]!.high, 'carry': months[key]!.carry},
  },
});
