/// Builds a local date-time from wall-clock fields, normalising overflow the
/// way `DateTime(...)` does. [DateTime.new] in the app; tests pass a fake
/// time zone so the rules can be checked on any machine.
typedef WallClock =
    DateTime Function(
      int year,
      int month,
      int day, [
      int hour,
      int minute,
      int second,
    ]);

/// [d] moved by [days] calendar days, keeping its time of day (an event at
/// 15:00 stays at 15:00 across a daylight-saving change).
///
/// A start of day stays a start of day. Where the clocks go forward at
/// midnight, that day starts at 01:00; keeping the hour would carry 01:00
/// into every following day of a loop, an hour off from the days' starts.
/// On such a day a value at 01:00 *is* the day's first instant, so it's
/// treated as the day's start.
DateTime addCalendarDays(
  DateTime d,
  int days, {
  WallClock local = DateTime.new,
}) {
  if (d == local(d.year, d.month, d.day)) {
    return local(d.year, d.month, d.day + days);
  }
  return local(d.year, d.month, d.day + days, d.hour, d.minute, d.second);
}
