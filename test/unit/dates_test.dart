import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';

void main() {
  const f = DateFormats();

  test('relative day labels use calendar dates', () {
    final now = DateTime(2026, 12, 10, 23, 30);
    expect(f.relativeDay(DateTime(2026, 12, 10, 1), now: now), 'Today');
    expect(f.relativeDay(DateTime(2026, 12, 11, 0, 5), now: now), 'Tomorrow');
    expect(f.relativeDay(DateTime(2026, 12, 9, 22), now: now), 'Yesterday');
  });

  test('labels stay correct across a 23-hour daylight-saving day', () {
    // Mar 28 2027 is a spring-forward day in the EU/EU zones. On machines
    // in such a zone this crosses a 23-hour day; elsewhere (e.g. UTC in CI)
    // it still checks the plain calendar arithmetic.
    final now = DateTime(2027, 3, 27, 12);
    expect(f.relativeDay(DateTime(2027, 3, 28, 9), now: now), 'Tomorrow');
    expect(f.relativeDay(DateTime(2027, 3, 29, 9), now: now), 'Monday');
  });

  test('startOfWeek honours the configured first day', () {
    final thursday = DateTime(2026, 12, 10);
    expect(thursday.startOfWeek(), DateTime(2026, 12, 7));
    expect(thursday.startOfWeek(DateTime.sunday), DateTime(2026, 12, 6));
    expect(thursday.startOfWeek(DateTime.saturday), DateTime(2026, 12, 5));
  });
}
