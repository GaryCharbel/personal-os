import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/gap_zone.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late EventRepository events;
  late ReminderRepository reminders;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
  });
  tearDown(() => db.close());

  final soon = DateTime.now().add(const Duration(days: 2));
  final start = DateTime(soon.year, soon.month, soon.day, 15);

  Future<List<Reminder>> live(String eventId) => (db.select(
    db.reminders,
  )..where((r) => r.eventId.equals(eventId) & r.deletedAt.isNull())).get();

  Future<List<QueuedNotification>> pending(String reminderId) =>
      (db.select(db.notificationQueue)..where(
            (q) =>
                q.reminderId.equals(reminderId) &
                q.status.equalsValue(QueueStatus.pending),
          ))
          .get();

  Future<String> event({
    DateTime? at,
    int? remind = 15,
    RecurrenceRule? repeat,
  }) {
    final s = at ?? start;
    return events.create(
      title: 'Design review',
      environment: LifeEnvironment.work,
      startAt: s,
      endAt: s.add(const Duration(hours: 1)),
      reminderMinutesBefore: remind,
      recurrence: repeat,
    );
  }

  test('an event with a reminder gets one, armed before it starts', () async {
    final id = await event();
    final r = (await live(id)).single;
    expect(r.type, ReminderType.event);
    expect(r.title, 'Design review');
    expect(r.remindAt.toLocal(), start.subtract(const Duration(minutes: 15)));
    expect(await pending(r.id), hasLength(1));
  });

  test('editing moves the reminder; no reminder removes it', () async {
    final id = await event();
    final later = start.add(const Duration(hours: 2));
    await events.update(
      id,
      EventsCompanion(
        title: const Value('Design review v2'),
        startAt: Value(later),
        endAt: Value(later.add(const Duration(hours: 1))),
        reminderMinutesBefore: const Value(30),
      ),
    );
    final r = (await live(id)).single;
    expect(r.title, 'Design review v2');
    expect(r.remindAt.toLocal(), later.subtract(const Duration(minutes: 30)));
    expect((await pending(r.id)).single.fireAt, r.remindAt);

    await events.update(
      id,
      const EventsCompanion(reminderMinutesBefore: Value(null)),
    );
    expect(await live(id), isEmpty);
    expect(await pending(r.id), isEmpty);
  });

  test('a past one-off event never fires a "missed" reminder', () async {
    final past = DateTime.now().subtract(const Duration(days: 3));
    final id = await event(at: past);
    expect(await live(id), isEmpty);
  });

  test('an old repeating event arms its next occurrence, counted from its '
      'first', () async {
    final first = DateTime.now().subtract(const Duration(days: 21));
    final at = DateTime(first.year, first.month, first.day, 9);
    final id = await event(
      at: at,
      remind: 10,
      repeat: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    final r = (await live(id)).single;
    final fires = r.remindAt.toLocal();
    expect(fires.isAfter(DateTime.now()), isTrue, reason: 'never in the past');
    expect((fires.hour, fires.minute), (8, 50));
    expect(r.seriesStart!.toLocal(), at.subtract(const Duration(minutes: 10)));
  });

  test('deleting cancels the reminder; restoring brings it back', () async {
    final id = await event();
    final r = (await live(id)).single;
    await events.softDelete(id);
    expect(await live(id), isEmpty);
    expect(await pending(r.id), isEmpty);

    await events.restore(id);
    final back = (await live(id)).single;
    expect(await pending(back.id), hasLength(1));
  });

  test('moving (drag) keeps the reminder with the event', () async {
    final id = await event();
    final moved = start.add(const Duration(days: 1));
    await events.reschedule(id, moved);
    expect(
      (await live(id)).single.remindAt.toLocal(),
      moved.subtract(const Duration(minutes: 15)),
    );
  });

  test('an edit that would end before it starts is refused', () async {
    final id = await event();
    await expectLater(
      events.update(id, EventsCompanion(endAt: Value(start))),
      throwsArgumentError,
    );
    expect((await events.getEvent(id))!.endAt, isNot(start));
  });

  group('nextEventReminderAt', () {
    Event e(DateTime s, int? m, {RecurrenceRule? rule}) => Event(
      id: 'e',
      title: 't',
      description: '',
      environment: LifeEnvironment.work,
      location: '',
      startAt: s,
      endAt: s.add(const Duration(hours: 1)),
      allDay: false,
      recurrence: rule?.encode(),
      reminderMinutesBefore: m,
      createdAt: s,
      updatedAt: s,
    );
    final now = DateTime(2026, 12, 12, 10);

    test('one-off: before the start, or nothing once that has passed', () {
      expect(
        ReminderRepository.nextEventReminderAt(
          e(DateTime(2026, 12, 12, 11), 15),
          now,
        ),
        DateTime(2026, 12, 12, 10, 45),
      );
      // Reminder time passed (start still ahead): too late to remind.
      expect(
        ReminderRepository.nextEventReminderAt(
          e(DateTime(2026, 12, 12, 10, 5), 15),
          now,
        ),
        isNull,
      );
      expect(
        ReminderRepository.nextEventReminderAt(
          e(DateTime(2026, 12, 13), null),
          now,
        ),
        isNull,
      );
    });

    test("repeating: today's if still ahead, else the next one", () {
      const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
      expect(
        ReminderRepository.nextEventReminderAt(
          e(DateTime(2026, 12, 1, 11), 15, rule: daily),
          now,
        ),
        DateTime(2026, 12, 12, 10, 45),
      );
      expect(
        ReminderRepository.nextEventReminderAt(
          e(DateTime(2026, 12, 1, 10, 5), 15, rule: daily),
          now,
        ),
        DateTime(2026, 12, 13, 9, 50),
      );
    });
  });

  group('review regressions', () {
    test('a weekday event\'s "1 day before" follows the event, not its own '
        'time', () async {
      // Mon 7 Jan 2030, 9:00, every weekday; reminders a day before.
      final id = await event(
        at: DateTime(2030, 1, 7, 9),
        remind: 1440,
        repeat: const RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          weekdays: [1, 2, 3, 4, 5],
        ),
      );
      final fired = <DateTime>[];
      var r = (await live(id)).single;
      for (var i = 0; i < 6; i++) {
        final at = r.remindAt.toLocal();
        fired.add(at);
        final due = (await reminders.dueAt(at)).single;
        await reminders.markDelivered(due, at);
        r = (await live(id)).single;
      }
      expect(fired.map((d) => (d.day, d.hour)), [
        (6, 9), // Sun, for Mon
        (7, 9), // Mon, for Tue
        (8, 9),
        (9, 9),
        (10, 9), // Thu, for Fri
        (13, 9), // Sun again, for Mon (not Fri 11 for a Saturday)
      ]);
    });

    test('editing an event keeps a dismissed reminder dismissed', () async {
      final id = await event(at: DateTime(2030, 1, 7, 9));
      final r = (await live(id)).single;
      await reminders.update(
        r.id,
        const RemindersCompanion(status: Value(ReminderStatus.dismissed)),
      );
      await events.update(id, const EventsCompanion(title: Value('Renamed')));
      final after = (await live(id)).single;
      expect(after.title, 'Renamed');
      expect(after.status, ReminderStatus.dismissed);
      expect(await pending(r.id), isEmpty, reason: "doesn't come back");
    });

    test('editing keeps a reminder that went off or is snoozed', () async {
      final id = await event(at: DateTime(2030, 1, 7, 9));
      final r = (await live(id)).single;
      final snooze = DateTime(2030, 1, 7, 8, 55);
      await (db.update(db.reminders)..where((x) => x.id.equals(r.id))).write(
        RemindersCompanion(
          lastFiredAt: Value(r.remindAt),
          snoozedUntil: Value(snooze),
        ),
      );
      await events.update(id, const EventsCompanion(description: Value('x')));
      final after = (await live(id)).single;
      expect(after.snoozedUntil, snooze);
      expect(after.lastFiredAt, r.remindAt);
      // Changing the time does re-arm it.
      await events.update(
        id,
        EventsCompanion(
          startAt: Value(DateTime(2030, 1, 8, 9)),
          endAt: Value(DateTime(2030, 1, 8, 10)),
        ),
      );
      final moved = (await live(id)).single;
      expect(moved.snoozedUntil, isNull);
      expect(moved.remindAt.toLocal(), DateTime(2030, 1, 8, 8, 45));
    });

    test('delete and Undo, twice: one reminder, no leftovers', () async {
      final id = await event(at: DateTime(2030, 1, 7, 9));
      for (var i = 0; i < 2; i++) {
        await events.softDelete(id);
        await events.restore(id);
      }
      final all = await (db.select(
        db.reminders,
      )..where((r) => r.eventId.equals(id))).get();
      expect(all, hasLength(1));
      expect(all.single.deletedAt, isNull);
      expect(await pending(all.single.id), hasLength(1));
    });

    test(
      'events saved before reminders were armed get them at startup',
      () async {
        final unsynced = EventRepository(db, ActivityRepository(db));
        final id = await unsynced.create(
          title: 'Old event',
          environment: LifeEnvironment.work,
          startAt: DateTime(2030, 1, 7, 9),
          endAt: DateTime(2030, 1, 7, 10),
          reminderMinutesBefore: 10,
        );
        expect(await live(id), isEmpty);
        await reminders.resyncAll();
        expect(
          (await live(id)).single.remindAt.toLocal(),
          DateTime(2030, 1, 7, 8, 50),
        );
        // Running it again changes nothing.
        await reminders.resyncAll();
        expect(await live(id), hasLength(1));
      },
    );

    test('day leads count calendar days', () {
      expect(
        ReminderRepository.reminderBefore(DateTime(2030, 3, 31, 9), 1440),
        DateTime(2030, 3, 30, 9),
      );
      expect(
        ReminderRepository.reminderBefore(DateTime(2030, 3, 31, 9), 30),
        DateTime(2030, 3, 31, 8, 30),
      );
    });
  });

  test("a task's events: linked, not deleted, soonest first", () async {
    final later = await event(at: DateTime(2030, 1, 9, 9), remind: null);
    final sooner = await event(at: DateTime(2030, 1, 8, 9), remind: null);
    final gone = await event(at: DateTime(2030, 1, 7, 9), remind: null);
    final task = await TaskRepository(
      db,
      ActivityRepository(db),
    ).create(title: 'Slides', environment: LifeEnvironment.work);
    for (final id in [later, sooner, gone]) {
      await events.update(id, EventsCompanion(taskId: Value(task)));
    }
    await events.softDelete(gone);
    final list = await events.watchForTask(task).first;
    expect(list.map((e) => e.id), [sooner, later]);
  });

  group('only this one', () {
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    final first = DateTime(2030, 1, 7, 9); // a Monday

    Future<List<DateTime>> starts(String id) async {
      final e = (await events.getEvent(id))!;
      return EventRepository.expand(
        [e],
        DateTime(2030, 1, 1),
        DateTime(2030, 2, 1),
      ).map((o) => o.start).toList();
    }

    test('a skipped occurrence leaves the series; putting it back restores '
        'it', () async {
      final id = await event(at: first, remind: null, repeat: weekly);
      await events.skipOccurrence(id, DateTime(2030, 1, 14, 9));
      expect((await starts(id)).map((d) => d.day), [7, 21, 28]);
      await events.unskipOccurrence(id, DateTime(2030, 1, 14, 9));
      expect((await starts(id)).map((d) => d.day), [7, 14, 21, 28]);
    });

    test(
      'detach: one occurrence becomes its own event; reattach undoes it',
      () async {
        final id = await event(at: first, remind: null, repeat: weekly);
        final copy = await events.detachOccurrence(
          id,
          DateTime(2030, 1, 14, 9),
          EventsCompanion(
            title: const Value('Moved review'),
            environment: const Value(LifeEnvironment.work),
            startAt: Value(DateTime(2030, 1, 15, 14)),
            endAt: Value(DateTime(2030, 1, 15, 15)),
          ),
        );
        expect((await starts(id)).map((d) => d.day), [7, 21, 28]);
        final c = (await events.getEvent(copy))!;
        expect(
          (c.title, c.recurrence, c.startAt.toLocal()),
          ('Moved review', null, DateTime(2030, 1, 15, 14)),
        );
        await events.reattachOccurrence(id, DateTime(2030, 1, 14, 9), copy);
        expect(await events.getEvent(copy), isNull);
        expect((await starts(id)).map((d) => d.day), [7, 14, 21, 28]);
      },
    );

    test('moving the series moves what it skipped (no duplicates)', () async {
      final id = await event(at: first, remind: null, repeat: weekly);
      await events.skipOccurrence(id, DateTime(2030, 1, 14, 9));
      // The whole series a day later and an hour later.
      await events.reschedule(id, DateTime(2030, 1, 8, 10));
      final days = (await starts(id)).map((d) => (d.day, d.hour)).toList();
      expect(days, [(8, 10), (22, 10), (29, 10)], reason: 'the 15th stays out');
    });

    // Only bites in a zone whose clocks go forward at midnight; skipped
    // elsewhere, CI (UTC) included. The pure rule is checked everywhere in
    // test/unit/shift_across_gap_test.dart.
    final gap = hostMidnightGap();
    test(
      'an all-day series moved across, onto or off a day with no midnight '
      'keeps what it skipped out',
      () async {
        DateTime day(int offset) =>
            DateTime(gap!.year, gap.month, gap.day + offset);
        final id = await events.create(
          title: 'Website relaunch',
          environment: LifeEnvironment.work,
          startAt: day(-1),
          endAt: day(0),
          allDay: true,
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
          ),
        );
        // The days shown, as day(n) offsets.
        Future<List<int>> shown() async => [
          for (final o in EventRepository.expand(
            [(await events.getEvent(id))!],
            day(-3),
            day(8),
          ))
            DateTime.utc(
              o.start.year,
              o.start.month,
              o.start.day,
            ).difference(DateTime.utc(gap!.year, gap.month, gap.day)).inDays,
        ];
        Future<void> skip(int offset) async {
          final e = (await events.getEvent(id))!;
          final o = EventRepository.expand([e], day(offset), day(offset + 1));
          await events.skipOccurrence(id, o.single.start);
        }

        // "Only this one" deleted: the day with no midnight, and day 2.
        await skip(0);
        await skip(2);
        expect(await shown(), [-1, 1, 3, 4, 5, 6, 7]);
        // Two days later, across that day.
        await events.reschedule(id, day(1), newEnd: day(2));
        expect(await shown(), [1, 3, 5, 6, 7]);
        // Onto it (its occurrences now all fall at 01:00).
        await events.reschedule(id, day(0), newEnd: day(1));
        expect(await shown(), [0, 2, 4, 5, 6, 7]);
        // And off it again.
        await events.reschedule(id, day(1), newEnd: day(2));
        expect(await shown(), [1, 3, 5, 6, 7]);
      },
      skip: gap == null
          ? 'this time zone has no day without a midnight'
          : false,
    );

    test(
      'an all-day series made timed keeps a skipped day with no midnight out',
      () async {
        DateTime day(int offset, [int hour = 0]) =>
            DateTime(gap!.year, gap.month, gap.day + offset, hour);
        final id = await events.create(
          title: 'Website relaunch',
          environment: LifeEnvironment.work,
          startAt: day(-1),
          endAt: day(0),
          allDay: true,
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
          ),
        );
        final e = (await events.getEvent(id))!;
        await events.skipOccurrence(
          id,
          EventRepository.expand([e], day(0), day(1)).single.start,
        );
        await events.update(
          id,
          EventsCompanion(
            allDay: const Value(false),
            startAt: Value(day(-1, 9)),
            endAt: Value(day(-1, 10)),
          ),
        );
        final shown = EventRepository.expand(
          [(await events.getEvent(id))!],
          day(-1),
          day(3),
        ).map((o) => o.start);
        expect(shown, [day(-1, 9), day(1, 9), day(2, 9)]);
      },
      skip: gap == null
          ? 'this time zone has no day without a midnight'
          : false,
    );

    test('no longer repeating: nothing skipped is kept', () async {
      final id = await event(at: first, remind: null, repeat: weekly);
      await events.skipOccurrence(id, DateTime(2030, 1, 14, 9));
      await events.update(id, const EventsCompanion(recurrence: Value(null)));
      expect((await events.getEvent(id))!.skipped, isNull);
    });

    test("the series' reminder skips a skipped occurrence", () async {
      final id = await event(at: first, remind: 10, repeat: weekly);
      expect(
        (await live(id)).single.remindAt.toLocal(),
        DateTime(2030, 1, 7, 8, 50),
      );
      // Skip the very occurrence it's armed for: it moves to the next.
      await events.skipOccurrence(id, first);
      expect(
        (await live(id)).single.remindAt.toLocal(),
        DateTime(2030, 1, 14, 8, 50),
      );
      await events.unskipOccurrence(id, first);
      expect(
        (await live(id)).single.remindAt.toLocal(),
        DateTime(2030, 1, 7, 8, 50),
      );
    });
  });
}
