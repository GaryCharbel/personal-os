import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/reminders/application/reminders.dart';

import '../helpers/test_db.dart';

/// What the Reminders page relies on in the repository, against the real
/// state changes (not hand-built rows).
void main() {
  late AppDatabase db;
  late EventRepository events;
  late ReminderRepository reminders;
  late TaskRepository tasks;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
    tasks = TaskRepository(db, activity);
  });
  tearDown(() => db.close());

  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int d, int h) => today.add(Duration(days: d, hours: h));

  Future<Reminder> get(String id) async => (await reminders.getReminder(id))!;
  Future<int> pendingCount(String id) async =>
      (await (db.select(db.notificationQueue)..where(
                (q) =>
                    q.reminderId.equals(id) &
                    q.status.equalsValue(QueueStatus.pending),
              ))
              .get())
          .length;

  group('skipping one time of a repeating reminder', () {
    test('a coming time is skipped: it moves to the one after', () async {
      final id = await reminders.create(
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
        recurrence: daily,
      );
      final next = await reminders.skipOccurrence(id);
      expect(next, day(2, 8));
      final r = await get(id);
      expect(r.remindAt.toLocal(), day(2, 8));
      expect(r.status, ReminderStatus.active);
      expect(await pendingCount(id), 1);
      // The repeat is still anchored where it was.
      expect(
        daily.nextAfter((r.seriesStart ?? r.remindAt).toLocal(), day(2, 8)),
        day(3, 8),
      );
    });

    test('a missed time (still waiting) moves to the next one', () async {
      final id = await reminders.create(
        title: 'Stretch',
        environment: LifeEnvironment.personal,
        remindAt: now.subtract(const Duration(hours: 2)),
        recurrence: daily,
      );
      final at = (await get(id)).remindAt.toLocal();
      expect(groupOf(await get(id), now), ReminderGroup.attention);
      final next = await reminders.skipOccurrence(id);
      expect(next, at.add(const Duration(days: 1)));
      expect(groupOf(await get(id), now), isNot(ReminderGroup.attention));
    });

    test('snoozed after it went off: only the snooze goes', () async {
      final id = await reminders.create(
        title: 'Vitamins',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
        recurrence: daily,
      );
      await reminders.snooze(id, SnoozeOption.min15);
      final next = await reminders.skipOccurrence(id);
      expect(next, day(1, 8), reason: 'the coming time is untouched');
      final r = await get(id);
      expect(r.snoozedUntil, isNull);
      expect(r.remindAt.toLocal(), day(1, 8));
    });

    test("the last time: it's completed", () async {
      final id = await reminders.create(
        title: 'Course',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: day(1, 23),
        ),
      );
      expect(await reminders.skipOccurrence(id), isNull);
      expect((await get(id)).status, ReminderStatus.completed);
      expect(await pendingCount(id), 0);
    });

    test("a repeating event's reminder follows the event's repeat", () async {
      final eventId = await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: day(1, 9),
        endAt: day(1, 10),
        reminderMinutesBefore: 60,
        recurrence: daily,
      );
      final r = (await (db.select(
        db.reminders,
      )..where((x) => x.eventId.equals(eventId))).get()).single;
      expect(r.remindAt.toLocal(), day(1, 8));
      expect(await reminders.skipOccurrence(r.id), day(2, 8));
      // Saving the event again (same setup) keeps the skip.
      await events.update(
        eventId,
        const EventsCompanion(title: Value('Daily standup')),
      );
      expect((await get(r.id)).remindAt.toLocal(), day(2, 8));
    });

    test('a one-off (or a done one) is left alone', () async {
      final id = await reminders.create(
        title: 'Once',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
      );
      expect(await reminders.skipOccurrence(id), isNull);
      expect((await get(id)).remindAt.toLocal(), day(1, 8));
      expect((await get(id)).status, ReminderStatus.active);
    });
  });

  group('editing a reminder', () {
    test(
      'only what it says: its state stays (snoozed, already gone off)',
      () async {
        final id = await reminders.create(
          title: 'Call the bank',
          environment: LifeEnvironment.personal,
          remindAt: now.subtract(const Duration(hours: 1)),
        );
        await reminders.snooze(id, SnoozeOption.hour1);
        final before = await get(id);
        await reminders.edit(
          id,
          title: ' Call the bank about the card ',
          environment: LifeEnvironment.work,
          remindAt: before.remindAt,
          recurrence: null,
          notes: 'Card ending 1234',
        );
        final r = await get(id);
        expect(r.title, 'Call the bank about the card');
        expect(r.environment, LifeEnvironment.work);
        expect(r.notes, 'Card ending 1234');
        expect(r.snoozedUntil, before.snoozedUntil);
        expect(r.remindAt, before.remindAt);
        expect(r.type, ReminderType.oneTime);
      },
    );

    test('a new time starts it afresh: armed, not snoozed, active', () async {
      final id = await reminders.create(
        title: 'Call the bank',
        environment: LifeEnvironment.personal,
        remindAt: now.subtract(const Duration(hours: 1)),
      );
      await reminders.snooze(id, SnoozeOption.hour1);
      await reminders.complete(id);
      expect(await pendingCount(id), 0);
      await reminders.edit(
        id,
        title: 'Call the bank',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 10),
        recurrence: null,
        notes: '',
      );
      final r = await get(id);
      expect(r.status, ReminderStatus.active);
      expect(r.snoozedUntil, isNull);
      expect(r.lastFiredAt, isNull);
      expect(r.remindAt.toLocal(), day(1, 10));
      expect(await pendingCount(id), 1);
    });

    test('made to repeat, and back: its kind and its repeat follow', () async {
      final id = await reminders.create(
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
      );
      await reminders.edit(
        id,
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 8),
        recurrence: daily,
        notes: '',
      );
      var r = await get(id);
      expect(r.type, ReminderType.recurring);
      expect(r.recurrence, daily.encode());
      expect(r.seriesStart?.toLocal(), day(1, 8));
      expect(await reminders.skipOccurrence(id), day(2, 8));
      await reminders.edit(
        id,
        title: 'Water plants',
        environment: LifeEnvironment.personal,
        remindAt: day(3, 8),
        recurrence: null,
        notes: '',
      );
      r = await get(id);
      expect(r.type, ReminderType.oneTime);
      expect(r.recurrence, isNull);
      expect(r.seriesStart, isNull);
      expect(await pendingCount(id), 1);
    });

    test('only the time of day changed: the series keeps its own start '
        'day', () async {
      // Monthly on the 31st, a year ahead so nothing is in the past.
      final y = now.year + 1;
      const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
      final id = await reminders.create(
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        remindAt: DateTime(y, 1, 31, 9),
        recurrence: monthly,
      );
      // It moves on to February, a short month.
      final feb = await reminders.skipOccurrence(id);
      expect(feb!.month, 2);
      expect(feb.day, lessThan(31));
      // An hour later, same day, same repeat.
      expect(
        await reminders.edit(
          id,
          title: 'Pay rent',
          environment: LifeEnvironment.personal,
          remindAt: DateTime(y, 2, feb.day, 10),
          recurrence: monthly,
          notes: '',
        ),
        isTrue,
      );
      final r = await get(id);
      expect(r.seriesStart?.toLocal(), DateTime(y, 1, 31, 10));
      expect(r.remindAt.toLocal(), DateTime(y, 2, feb.day, 10));
      // March is back on the 31st, at the new time.
      expect(await reminders.skipOccurrence(id), DateTime(y, 3, 31, 10));
      // Another day: the repeat counts from there.
      await reminders.edit(
        id,
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        remindAt: DateTime(y, 4, 5, 10),
        recurrence: monthly,
        notes: '',
      );
      expect((await get(id)).seriesStart?.toLocal(), DateTime(y, 4, 5, 10));
    });

    test('a done one: what it says can change and it stays done', () async {
      final id = await reminders.create(
        title: 'Book flights',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 9),
      );
      await reminders.complete(id);
      final before = await get(id);
      await reminders.edit(
        id,
        title: 'Book the flights',
        environment: LifeEnvironment.personal,
        remindAt: before.remindAt,
        recurrence: null,
        notes: '',
      );
      expect((await get(id)).status, ReminderStatus.completed);
      expect((await get(id)).title, 'Book the flights');
      expect(await pendingCount(id), 0);
    });

    test("one that's gone isn't saved to", () async {
      final id = await reminders.create(
        title: 'Gone',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 9),
      );
      await reminders.softDelete(id);
      expect(
        await reminders.edit(
          id,
          title: 'Back?',
          environment: LifeEnvironment.personal,
          remindAt: day(2, 9),
          recurrence: null,
          notes: '',
        ),
        isFalse,
      );
      expect((await get(id)).title, 'Gone');
    });

    test("a task's reminder never repeats", () async {
      final taskId = await tasks.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
      );
      final id = await reminders.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: day(2, 9),
        taskId: taskId,
      );
      await reminders.edit(
        id,
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: day(2, 9),
        recurrence: daily,
        notes: '',
      );
      final r = await get(id);
      expect(r.recurrence, isNull);
      expect(r.seriesStart, isNull);
      expect(r.type, ReminderType.task);
    });

    test("a task's reminder stays a task reminder; an event's is left "
        'alone', () async {
      final taskId = await tasks.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
      );
      final ofTask = await reminders.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: day(2, 9),
        taskId: taskId,
      );
      await reminders.edit(
        ofTask,
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: day(3, 9),
        recurrence: null,
        notes: '',
      );
      expect((await get(ofTask)).type, ReminderType.task);
      expect((await get(ofTask)).remindAt.toLocal(), day(3, 9));

      final eventId = await events.create(
        title: 'Dentist',
        environment: LifeEnvironment.personal,
        startAt: day(2, 16),
        endAt: day(2, 17),
        reminderMinutesBefore: 60,
      );
      final ofEvent = (await (db.select(
        db.reminders,
      )..where((x) => x.eventId.equals(eventId))).get()).single;
      await reminders.edit(
        ofEvent.id,
        title: 'Changed',
        environment: LifeEnvironment.work,
        remindAt: day(5, 9),
        recurrence: null,
        notes: '',
      );
      expect((await get(ofEvent.id)).title, 'Dentist');
      expect((await get(ofEvent.id)).remindAt, ofEvent.remindAt);
    });
  });

  group('the list to manage', () {
    test("leaves out a finished task's live reminder; back when the task "
        'reopens; done ones stay', () async {
      final taskId = await tasks.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
      );
      final r = await reminders.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: day(2, 9),
        taskId: taskId,
      );
      final plain = await reminders.create(
        title: 'Call mum',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 19),
      );
      Future<List<String>> ids() async =>
          (await reminders.watchManageable().first).map((x) => x.id).toList();

      expect(await ids(), [plain, r]);
      await tasks.setStatus(taskId, TaskStatus.completed);
      expect(await ids(), [plain]);
      expect((await get(r)).status, ReminderStatus.active, reason: 'kept');
      await tasks.setStatus(taskId, TaskStatus.todo);
      expect(await ids(), [plain, r]);
      // One the user finished stays listed (as Done) whatever its task does.
      await reminders.complete(r);
      await tasks.setStatus(taskId, TaskStatus.completed);
      expect(await ids(), [plain, r]);
    });

    test('follows Work/Personal; not the deleted ones', () async {
      final work = await reminders.create(
        title: 'Weekly update',
        environment: LifeEnvironment.work,
        remindAt: day(1, 9),
      );
      final gone = await reminders.create(
        title: 'Gone',
        environment: LifeEnvironment.work,
        remindAt: day(1, 10),
      );
      await reminders.softDelete(gone);
      await reminders.create(
        title: 'Call mum',
        environment: LifeEnvironment.personal,
        remindAt: day(1, 19),
      );
      final list = await reminders
          .watchManageable(environment: LifeEnvironment.work)
          .first;
      expect(list.map((x) => x.id), [work]);
    });
  });

  group("an event's reminder", () {
    Future<Reminder> ofEvent(String eventId) async => (await (db.select(
      db.reminders,
    )..where((x) => x.eventId.equals(eventId))).get()).single;

    test("when it was done isn't re-stamped by the launch re-sync, so it "
        'leaves the Done list in time', () async {
      final eventId = await events.create(
        title: 'Dentist',
        environment: LifeEnvironment.personal,
        startAt: day(2, 16),
        endAt: day(2, 17),
        reminderMinutesBefore: 60,
      );
      final r = await ofEvent(eventId);
      await reminders.complete(r.id);
      final doneAt = (await get(r.id)).updatedAt;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await reminders.resyncAll();
      final after = await get(r.id);
      expect(after.status, ReminderStatus.completed);
      expect(after.updatedAt, doneAt);
      // A real change (the title) still goes through.
      await events.update(eventId, const EventsCompanion(title: Value('GP')));
      expect((await get(r.id)).title, 'GP');
    });

    test('deleted directly, the event puts it back: why the page offers no '
        'Delete for it', () async {
      final eventId = await events.create(
        title: 'Dentist',
        environment: LifeEnvironment.personal,
        startAt: day(2, 16),
        endAt: day(2, 17),
        reminderMinutesBefore: 60,
      );
      final r = await ofEvent(eventId);
      await reminders.softDelete(r.id);
      await reminders.resyncAll();
      expect((await get(r.id)).deletedAt, isNull);
    });
  });
}
