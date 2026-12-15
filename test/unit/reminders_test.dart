import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/reminders/application/reminders.dart';

void main() {
  final now = DateTime(2026, 12, 15, 12);
  Reminder r(
    String id,
    DateTime at, {
    ReminderStatus status = ReminderStatus.active,
    DateTime? snoozed,
    bool repeating = false,
    DateTime? updated,
  }) => Reminder(
    id: id,
    title: id,
    notes: '',
    environment: LifeEnvironment.personal,
    type: ReminderType.custom,
    status: status,
    remindAt: at,
    recurrence: repeating
        ? const RecurrenceRule(frequency: RecurrenceFrequency.daily).encode()
        : null,
    snoozedUntil: snoozed,
    createdAt: at,
    updatedAt: updated ?? at,
  );

  test('which group each reminder is in', () {
    expect(
      groupOf(r('late', DateTime(2026, 12, 15, 9)), now),
      ReminderGroup.attention,
    );
    expect(
      groupOf(r('later', DateTime(2026, 12, 15, 18)), now),
      ReminderGroup.today,
    );
    expect(
      groupOf(r('next', DateTime(2026, 12, 18, 9)), now),
      ReminderGroup.upcoming,
    );
    expect(
      groupOf(
        r('zz', DateTime(2026, 12, 15, 9), snoozed: DateTime(2026, 12, 15, 13)),
        now,
      ),
      ReminderGroup.snoozed,
    );
    // A snooze whose time came is waiting again.
    expect(
      groupOf(
        r(
          'back',
          DateTime(2026, 12, 15, 9),
          snoozed: DateTime(2026, 12, 15, 11),
        ),
        now,
      ),
      ReminderGroup.attention,
    );
    // A repeating one isn't "waiting": it has moved on to its next time.
    expect(
      groupOf(r('daily', DateTime(2026, 12, 16, 9), repeating: true), now),
      ReminderGroup.upcoming,
    );
    expect(
      groupOf(
        r(
          'done',
          DateTime(2026, 12, 1),
          status: ReminderStatus.completed,
          updated: DateTime(2026, 12, 10),
        ),
        now,
      ),
      ReminderGroup.done,
    );
    expect(
      groupOf(
        r(
          'old',
          DateTime(2026, 10, 1),
          status: ReminderStatus.dismissed,
          updated: DateTime(2026, 10, 2),
        ),
        now,
      ),
      isNull,
      reason: 'done over 30 days ago is no longer listed',
    );
  });

  test('a one-off that went off waits a week, is then missed, then goes', () {
    final sixDays = r('recent', DateTime(2026, 12, 9, 13));
    final tenDays = r('old', DateTime(2026, 12, 5, 9));
    final ages = r('ages', DateTime(2026, 11, 1, 9));
    expect(groupOf(sixDays, now), ReminderGroup.attention);
    expect(groupOf(tenDays, now), ReminderGroup.done);
    expect(isMissed(tenDays, now), isTrue);
    expect(isMissed(sixDays, now), isFalse);
    expect(groupOf(ages, now), isNull);
    // Exactly a week ago still waits; exactly 30 days ago is still listed.
    expect(
      groupOf(r('edge', now.subtract(attentionFor)), now),
      ReminderGroup.attention,
    );
    expect(
      groupOf(
        r(
          'edge30',
          DateTime(2026, 11, 1),
          status: ReminderStatus.completed,
          updated: now.subtract(keepDoneFor),
        ),
        now,
      ),
      ReminderGroup.done,
    );
  });

  test('a repeating one whose time passed (never delivered) waits too', () {
    expect(
      groupOf(r('daily', DateTime(2026, 12, 15, 9), repeating: true), now),
      ReminderGroup.attention,
    );
    expect(
      groupOf(r('daily', DateTime(2026, 12, 15, 18), repeating: true), now),
      ReminderGroup.today,
    );
  });

  test('done: latest first, a missed one by when it went off', () {
    final groups = reminderGroupsOf([
      r('missed', DateTime(2026, 12, 4, 9)),
      r(
        'done',
        DateTime(2026, 11, 20),
        status: ReminderStatus.completed,
        updated: DateTime(2026, 12, 10),
      ),
      r(
        'dismissed',
        DateTime(2026, 11, 20),
        status: ReminderStatus.dismissed,
        updated: DateTime(2026, 12, 1),
      ),
    ], now);
    expect(groups.single.group, ReminderGroup.done);
    expect(groups.single.reminders.map((x) => x.id), [
      'done',
      'missed',
      'dismissed',
    ]);
  });

  test('groups in order; soonest first, attention most recent first', () {
    final groups = reminderGroupsOf([
      r('b', DateTime(2026, 12, 20, 9)),
      r('a', DateTime(2026, 12, 17, 9)),
      r('old', DateTime(2026, 12, 14, 9)),
      r('new', DateTime(2026, 12, 15, 10)),
    ], now);
    expect(groups.map((g) => g.group), [
      ReminderGroup.attention,
      ReminderGroup.upcoming,
    ]);
    expect(groups.first.reminders.map((x) => x.id), ['new', 'old']);
    expect(groups.last.reminders.map((x) => x.id), ['a', 'b']);
  });
}
