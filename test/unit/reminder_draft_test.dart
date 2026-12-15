import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/reminders/application/reminder_draft.dart';

void main() {
  final now = DateTime(2026, 12, 15, 12, 20);
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);

  ReminderDraft draft({
    String title = 'Call Sam',
    DateTime? at,
    RecurrenceRule? repeat,
  }) {
    final t = at ?? DateTime(2026, 12, 16, 10);
    return ReminderDraft(
      title: title,
      environment: LifeEnvironment.personal,
      day: DateTime(t.year, t.month, t.day),
      hour: t.hour,
      minute: t.minute,
      recurrence: repeat,
    );
  }

  Reminder saved(DateTime at, {RecurrenceRule? repeat}) => Reminder(
    id: 'r',
    title: 'Call Sam',
    notes: '',
    environment: LifeEnvironment.personal,
    type: ReminderType.oneTime,
    status: ReminderStatus.active,
    remindAt: at,
    recurrence: repeat?.encode(),
    createdAt: at,
    updatedAt: at,
  );

  test('a new one starts at the next full hour', () {
    final d = ReminderDraft.fresh(LifeEnvironment.work, now);
    expect(d.at, DateTime(2026, 12, 15, 13));
    expect(d.environment, LifeEnvironment.work);
    // Late evening: the next hour is tomorrow.
    expect(
      ReminderDraft.fresh(
        LifeEnvironment.work,
        DateTime(2026, 12, 15, 23, 40),
      ).at,
      DateTime(2026, 12, 16),
    );
  });

  test('a time ahead is fine; it needs a name', () {
    expect(draft().resolve(now), (
      at: DateTime(2026, 12, 16, 10),
      problem: null,
    ));
    final unnamed = draft(title: '  ').resolve(now);
    expect(unnamed.at, isNull);
    expect(unnamed.problem, contains('name'));
  });

  test("a one-off in the past can't be saved", () {
    final r = draft(at: DateTime(2026, 12, 15, 9)).resolve(now);
    expect(r.at, isNull);
    expect(r.problem, contains('already passed'));
    // Right now counts as passed too.
    expect(draft(at: now).resolve(now).at, isNull);
  });

  test('a repeating one whose first time passed starts at its next', () {
    final r = draft(at: DateTime(2026, 12, 10, 9), repeat: daily).resolve(now);
    expect(r, (at: DateTime(2026, 12, 16, 9), problem: null));
  });

  test("a day its repeat doesn't include moves on to the first it does", () {
    // 15 Dec 2026 is a Tuesday; the repeat is Mondays and Wednesdays.
    const monWed = RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: [1, 3],
    );
    // Picked: Tuesday the 22nd. First allowed: Wednesday the 23rd.
    expect(draft(at: DateTime(2026, 12, 22, 9), repeat: monWed).resolve(now), (
      at: DateTime(2026, 12, 23, 9),
      problem: null,
    ));
    // A day it includes stays as picked.
    expect(draft(at: DateTime(2026, 12, 21, 9), repeat: monWed).resolve(now), (
      at: DateTime(2026, 12, 21, 9),
      problem: null,
    ));
    // In the past and off-rule: the next allowed day after now.
    expect(draft(at: DateTime(2026, 12, 8, 9), repeat: monWed).resolve(now), (
      at: DateTime(2026, 12, 16, 9),
      problem: null,
    ));
  });

  test('a stored time with seconds, or a rule stored differently, is not a '
      'change', () {
    final withSeconds = saved(DateTime(2026, 12, 15, 9, 0, 42));
    final d = ReminderDraft.of(withSeconds).copyWith(title: 'Renamed');
    expect(d.whenDiffersFrom(withSeconds), isFalse);
    expect(d.resolve(now, original: withSeconds).problem, isNull);
    // The same rule, written with its keys in another order.
    final stored = saved(
      DateTime(2026, 12, 16, 10),
      repeat: daily,
    ).copyWith(recurrence: const Value('{"interval":1,"frequency":"daily"}'));
    expect(RecurrenceRule.decode(stored.recurrence), daily);
    expect(ReminderDraft.of(stored).whenDiffersFrom(stored), isFalse);
  });

  test('a repeat that ended before now would never go off', () {
    final r = draft(
      at: DateTime(2026, 12, 1, 9),
      repeat: RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        until: DateTime(2026, 12, 5),
      ),
    ).resolve(now);
    expect(r.at, isNull);
    expect(r.problem, contains('never go off'));
  });

  test('editing only what it says keeps a time that has passed', () {
    final past = DateTime(2026, 12, 15, 9);
    final original = saved(past);
    final d = ReminderDraft.of(original).copyWith(title: 'Call Sam back');
    expect(d.whenDiffersFrom(original), isFalse);
    expect(d.resolve(now, original: original), (at: past, problem: null));
    // Moving it to another past time is still refused.
    final moved = d.copyWith(hour: 8);
    expect(moved.whenDiffersFrom(original), isTrue);
    expect(moved.resolve(now, original: original).at, isNull);
  });

  test('a change of repeat counts as a change of when', () {
    final original = saved(DateTime(2026, 12, 16, 10));
    final d = ReminderDraft.of(original);
    expect(d.whenDiffersFrom(original), isFalse);
    expect(
      d.copyWith(recurrence: () => daily).whenDiffersFrom(original),
      isTrue,
    );
    final repeating = saved(DateTime(2026, 12, 16, 10), repeat: daily);
    expect(ReminderDraft.of(repeating).whenDiffersFrom(repeating), isFalse);
    expect(
      ReminderDraft.of(
        repeating,
      ).copyWith(recurrence: () => null).whenDiffersFrom(repeating),
      isTrue,
    );
  });
}
