import 'package:intl/intl.dart';

/// Local-time date helpers. All "day" logic uses the device's local timezone.
extension DateX on DateTime {
  DateTime get startOfDay => DateTime(year, month, day);
  DateTime get endOfDay => DateTime(year, month, day + 1);
  DateTime addDays(int n) =>
      DateTime(year, month, day + n, hour, minute, second);

  /// Monday (or [weekStart]) of this date's week, at midnight.
  DateTime startOfWeek([int weekStart = DateTime.monday]) {
    final diff = (weekday - weekStart + 7) % 7;
    return DateTime(year, month, day - diff);
  }

  DateTime get startOfMonth => DateTime(year, month);
  bool isSameDay(DateTime other) =>
      year == other.year && month == other.month && day == other.day;
  int get minuteOfDay => hour * 60 + minute;
}

/// yyyy-MM-dd key for a local calendar day.
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

DateTime parseDayKey(String key) {
  final p = key.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

/// User-configurable date/time formatting (Settings → Date & time).
class DateFormats {
  const DateFormats({this.use24h = false, this.dayFirst = true});

  final bool use24h;
  final bool dayFirst;

  String time(DateTime d) =>
      DateFormat(use24h ? 'HH:mm' : 'h:mm a').format(d.toLocal());

  /// A short time for tight spaces: "9am", "9:30pm" (or "9:00", "21:30").
  String compactTime(DateTime d) {
    final l = d.toLocal();
    if (use24h) return DateFormat('H:mm').format(l);
    return DateFormat(l.minute == 0 ? 'ha' : 'h:mma').format(l).toLowerCase();
  }

  String shortDate(DateTime d) =>
      DateFormat(dayFirst ? 'd MMM' : 'MMM d').format(d.toLocal());

  String longDate(DateTime d) => DateFormat(
    dayFirst ? 'EEEE, d MMMM' : 'EEEE, MMMM d',
  ).format(d.toLocal());

  String numericDate(DateTime d) =>
      DateFormat(dayFirst ? 'dd/MM/yyyy' : 'MM/dd/yyyy').format(d.toLocal());

  /// "Today", "Tomorrow", "Yesterday", weekday within a week, else date.
  String relativeDay(DateTime d, {DateTime? now}) {
    final today = (now ?? DateTime.now()).startOfDay;
    final day = d.toLocal().startOfDay;
    // Compare calendar dates in UTC: local midnights can be 23 or 25 hours
    // apart across a daylight-saving change.
    final diff = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff == -1) return 'Yesterday';
    if (diff > 1 && diff < 7) return DateFormat('EEEE').format(day);
    final sameYear = day.year == today.year;
    return DateFormat(
      dayFirst
          ? (sameYear ? 'd MMM' : 'd MMM yyyy')
          : (sameYear ? 'MMM d' : 'MMM d, yyyy'),
    ).format(day);
  }

  /// Due label for a task: "Today 3:00 PM", "Tomorrow", "12 Dec".
  String due(DateTime dueAt, {required bool hasTime, DateTime? now}) {
    final day = relativeDay(dueAt, now: now);
    return hasTime ? '$day ${time(dueAt)}' : day;
  }
}

/// How long before [now] [then] was, in words: "just now", "5 minutes ago",
/// "2 hours ago", "yesterday", "3 days ago", "2 weeks ago", "4 months ago",
/// "1 year ago". Within today it counts by the clock, before that by
/// calendar days (so 23:50 yesterday is "yesterday" at 00:10). A time
/// after [now] is "just now".
String relativeAgo(DateTime then, DateTime now) {
  final a = then.toLocal(), b = now.toLocal();
  String plural(int n, String unit) => '$n $unit${n == 1 ? '' : 's'} ago';
  if (!a.isBefore(b)) return 'just now';
  if (a.isSameDay(b)) {
    final minutes = b.difference(a).inMinutes;
    if (minutes < 1) return 'just now';
    if (minutes < 60) return plural(minutes, 'minute');
    return plural(minutes ~/ 60, 'hour');
  }
  // Calendar days compared in UTC: local midnights can be 23 or 25 hours
  // apart across a daylight-saving change.
  final days = DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  if (days == 1) return 'yesterday';
  if (days < 14) return plural(days, 'day');
  if (days < 60) return plural(days ~/ 7, 'week');
  if (days < 365) return plural(days ~/ 30, 'month');
  return plural(days ~/ 365, 'year');
}

String formatMinutes(int minutes) {
  if (minutes < 60) return '${minutes}m';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}
