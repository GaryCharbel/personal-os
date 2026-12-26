/// A fake local time zone, in UTC values, whose clocks go forward an hour at
/// midnight on Sunday 29 Mar 2026 (as some zones' do): 00:00–00:59 that day
/// doesn't exist and lands an hour later, as `DateTime(...)` does in such a
/// zone. Lets daylight-saving rules be tested on any machine, CI included.
DateTime gapAtMidnight(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int second = 0,
]) {
  final wall = DateTime.utc(year, month, day, hour, minute, second);
  final inGap =
      !wall.isBefore(DateTime.utc(2026, 3, 29)) &&
      wall.isBefore(DateTime.utc(2026, 3, 29, 1));
  return inGap ? wall.add(const Duration(hours: 1)) : wall;
}

/// The first local day in 2026–2028 whose midnight doesn't exist on this
/// machine (the clocks go forward at 00:00), or null in a zone without one.
DateTime? hostMidnightGap() {
  for (var d = DateTime.utc(2026); d.year < 2029; d = d.add(_day)) {
    final local = DateTime(d.year, d.month, d.day);
    if (local.hour != 0) return local;
  }
  return null;
}

const _day = Duration(days: 1);

/// A fake local time zone, in UTC values, whose clocks go forward an hour at
/// [hour]:00 on [year]-[month]-[day]: that hour doesn't exist and lands an
/// hour later. [gapAtMidnight] is `clocksForwardAt(2026, 3, 29, 0)`.
DateTime Function(int year, int month, int day, [int hour, int minute, int s])
clocksForwardAt(int year, int month, int day, int hour) {
  final from = DateTime.utc(year, month, day, hour);
  final to = from.add(const Duration(hours: 1));
  return (int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) {
    final wall = DateTime.utc(y, mo, d, h, mi, s);
    final inGap = !wall.isBefore(from) && wall.isBefore(to);
    return inGap ? wall.add(const Duration(hours: 1)) : wall;
  };
}
