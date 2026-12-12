import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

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
}
