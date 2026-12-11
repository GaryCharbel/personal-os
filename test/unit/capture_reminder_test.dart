import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/parsed_capture.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/capture/application/capture.dart';

void main() {
  final now = DateTime(2026, 12, 11, 15, 0);

  ParsedCapture reminder({DateTime? date, int? minute}) => ParsedCapture(
    raw: 'x',
    title: 'Call',
    kind: CaptureKind.reminder,
    date: date,
    minuteOfDay: minute,
  );

  test('a date and time later on: reminds then', () {
    final r = reminderTimeFor(
      reminder(date: DateTime(2026, 12, 12), minute: 600),
      now,
    );
    expect(r.at, DateTime(2026, 12, 12, 10));
    expect(r.problem, isNull);
  });

  test('a date without a time: 9:00 that day', () {
    final r = reminderTimeFor(reminder(date: DateTime(2026, 12, 18)), now);
    expect(r.at, DateTime(2026, 12, 18, 9));
  });

  test('no time at all: no reminder, and says how to get one', () {
    final r = reminderTimeFor(reminder(), now);
    expect(r.at, isNull);
    expect(r.problem, contains('No time given'));
  });

  test('a time already passed: no reminder, says so', () {
    final r = reminderTimeFor(
      reminder(date: DateTime(2026, 12, 11), minute: 9 * 60),
      now,
    );
    expect(r.at, isNull);
    expect(r.problem, contains('already passed'));
    // Today without a time is 9:00, also passed at 15:00.
    expect(
      reminderTimeFor(reminder(date: DateTime(2026, 12, 11)), now).at,
      isNull,
    );
  });

  test('tasks are not reminders', () {
    final r = reminderTimeFor(
      const ParsedCapture(raw: 'x', title: 'x', kind: CaptureKind.task),
      now,
    );
    expect((r.at, r.problem), (null, null));
  });

  group('review regressions', () {
    test('a date-only reminder is 9:00 on the clock, even on a clock-change '
        'day', () {
      // Last Sunday of March: clocks change in the EU.
      final r = reminderTimeFor(
        reminder(date: DateTime(2027, 3, 28)),
        DateTime(2027, 3, 1),
      );
      expect((r.at!.day, r.at!.hour, r.at!.minute), (28, 9, 0));
    });

    test('a repeating reminder whose first time passed moves to the next', () {
      final r = reminderTimeFor(
        ParsedCapture(
          raw: 'x',
          title: 'Pills',
          kind: CaptureKind.reminder,
          date: DateTime(2026, 12, 11),
          minuteOfDay: 8 * 60,
          recurrence: RecurrenceRule.daily,
        ),
        now,
      );
      expect(r.at, DateTime(2026, 12, 12, 8));
      expect(r.problem, isNull);
    });

    test('on save, a time that passed moments ago still counts', () {
      final c = reminder(date: DateTime(2026, 12, 11), minute: 15 * 60);
      final later = DateTime(2026, 12, 11, 15, 0, 40);
      expect(reminderTimeFor(c, later).at, isNull, reason: 'strict preview');
      expect(
        reminderTimeFor(c, later, grace: const Duration(minutes: 2)).at,
        DateTime(2026, 12, 11, 15),
      );
    });
  });
}
