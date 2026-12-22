import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';

CompletedTask _done(
  DateTime at, {
  LifeEnvironment env = LifeEnvironment.work,
}) => (
  completedAt: at,
  environment: env,
  projectId: null,
  estimatedMinutes: null,
  actualMinutes: null,
);

void main() {
  group('periodRange', () {
    final today = DateTime(2026, 3, 18); // a Wednesday

    test('7 days ends tomorrow at midnight and holds seven days', () {
      final r = periodRange(AnalyticsPeriod.days7, today, DateTime.monday);
      expect(r.start, DateTime(2026, 3, 12));
      expect(r.end, DateTime(2026, 3, 19));
    });

    test('30 days', () {
      final r = periodRange(AnalyticsPeriod.days30, today, DateTime.monday);
      expect(r.start, DateTime(2026, 2, 17));
      expect(r.end, DateTime(2026, 3, 19));
    });

    test('12 weeks starts on the week start eleven weeks back', () {
      final monday = periodRange(
        AnalyticsPeriod.weeks12,
        today,
        DateTime.monday,
      );
      expect(monday.start, DateTime(2025, 12, 29));
      expect(monday.start.weekday, DateTime.monday);
      expect(monday.end, DateTime(2026, 3, 19));

      final sunday = periodRange(
        AnalyticsPeriod.weeks12,
        today,
        DateTime.sunday,
      );
      expect(sunday.start, DateTime(2025, 12, 28));
      expect(sunday.start.weekday, DateTime.sunday);
    });

    test('12 weeks on the week start day itself', () {
      final r = periodRange(
        AnalyticsPeriod.weeks12,
        DateTime(2026, 3, 16), // Monday
        DateTime.monday,
      );
      expect(r.start, DateTime(2025, 12, 29));
      expect(r.end, DateTime(2026, 3, 17));
    });

    test('ignores the time of day in today', () {
      final r = periodRange(
        AnalyticsPeriod.days7,
        DateTime(2026, 3, 18, 23, 59),
        DateTime.monday,
      );
      expect(r.start, DateTime(2026, 3, 12));
      expect(r.end, DateTime(2026, 3, 19));
    });
  });

  group('completedPerDay', () {
    test('zero-fills every day of the range', () {
      final days = completedPerDay(
        const [],
        DateTime(2026, 3, 12),
        DateTime(2026, 3, 19),
      );
      expect(days, hasLength(7));
      expect(days.first.day, DateTime(2026, 3, 12));
      expect(days.last.day, DateTime(2026, 3, 18));
      expect(days.every((d) => d.work == 0 && d.personal == 0), isTrue);
    });

    test('buckets by local day and splits work from personal', () {
      final days = completedPerDay(
        [
          _done(DateTime(2026, 3, 12, 0, 1)),
          _done(DateTime(2026, 3, 12, 23, 59)),
          _done(DateTime(2026, 3, 14, 9), env: LifeEnvironment.personal),
          _done(DateTime(2026, 3, 18, 18)),
        ],
        DateTime(2026, 3, 12),
        DateTime(2026, 3, 19),
      );
      expect([for (final d in days) d.work], [2, 0, 0, 0, 0, 0, 1]);
      expect([for (final d in days) d.personal], [0, 0, 1, 0, 0, 0, 0]);
    });

    test('rows outside the range are left out', () {
      final days = completedPerDay(
        [_done(DateTime(2026, 3, 11, 23, 59)), _done(DateTime(2026, 3, 19))],
        DateTime(2026, 3, 12),
        DateTime(2026, 3, 19),
      );
      expect(days.fold<int>(0, (s, d) => s + d.total), 0);
    });

    test('UTC instants count on their local day', () {
      final local = DateTime(2026, 3, 15, 12);
      final days = completedPerDay(
        [_done(local.toUtc())],
        DateTime(2026, 3, 12),
        DateTime(2026, 3, 19),
      );
      expect(days[3].total, 1);
    });

    test('a range across a daylight-saving change has one bucket per day', () {
      // Late March holds a clock change in Europe and the Middle East: there,
      // stepping by 24 hours would skip or repeat a day; stepping by date
      // doesn't. This can only fail on a machine in such a zone: on a UTC
      // machine (CI) there is no clock change and it always passes.
      final days = completedPerDay(
        const [],
        DateTime(2026, 3, 25),
        DateTime(2026, 4, 2),
      );
      // (Where the clock jumps at midnight, that day starts at 01:00: only
      // the date is checked.)
      expect(
        [for (final d in days) d.day.day],
        [25, 26, 27, 28, 29, 30, 31, 1],
      );
    });
  });

  group('completionSummary', () {
    DayCompletions day(int d, int work, [int personal = 0]) =>
        (day: DateTime(2026, 3, d), work: work, personal: personal);

    test('total, average per day and the best day', () {
      final s = completionSummary([
        day(12, 1),
        day(13, 0),
        day(14, 2, 2),
        day(15, 0),
        day(16, 3),
        day(17, 0),
        day(18, 1),
      ]);
      expect(s.total, 9);
      expect(s.average, closeTo(9 / 7, 1e-9));
      expect(s.best!.day, DateTime(2026, 3, 14));
      expect(s.best!.count, 4);
    });

    test('a tie goes to the most recent day', () {
      final s = completionSummary([day(12, 2), day(13, 1), day(14, 2)]);
      expect(s.best!.day, DateTime(2026, 3, 14));
    });

    test('nothing completed: no best day and a zero average', () {
      final s = completionSummary([day(12, 0), day(13, 0)]);
      expect(s.total, 0);
      expect(s.average, 0);
      expect(s.best, isNull);
    });

    test('an empty list', () {
      final s = completionSummary(const []);
      expect(s.total, 0);
      expect(s.average, 0);
      expect(s.best, isNull);
    });
  });

  test('formatAverage keeps one decimal and drops a trailing .0', () {
    expect(formatAverage(0), '0');
    expect(formatAverage(2), '2');
    expect(formatAverage(10 / 7), '1.4');
    expect(formatAverage(2.96), '3');
    expect(formatAverage(0.04), '0');
    expect(formatAverage(0.05), '0.1');
  });

  group('axisLabelEvery', () {
    test('every day for a week, sparser for longer ranges', () {
      expect(axisLabelEvery(7), 1);
      expect(axisLabelEvery(30), 5);
      expect(axisLabelEvery(84), 14);
    });

    test('labelled days are counted back from the last one', () {
      final shown = [
        for (var i = 0; i < 30; i++)
          if (showsAxisLabel(i, 30)) i,
      ];
      expect(shown, [4, 9, 14, 19, 24, 29]);
    });
  });
}
