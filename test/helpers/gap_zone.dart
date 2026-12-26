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
