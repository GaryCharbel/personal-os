import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late HabitRepository habits;

  setUp(() {
    db = newTestDatabase();
    habits = HabitRepository(db);
  });
  tearDown(() => db.close());

  final today = DateTime(2026, 3, 11);

  Future<String> add(
    String name, {
    LifeEnvironment env = LifeEnvironment.personal,
  }) => habits.create(name: name, environment: env);

  Future<List<String>> doneDays(String id) async => [
    for (final l in await habits.watchHabitLogs(id).first) l.day,
  ];

  test('new habits go last; the list follows the side', () async {
    await add('Gym');
    await add('Standup', env: LifeEnvironment.work);
    await add('Reading');
    expect((await habits.watchAll().first).map((h) => h.name), [
      'Gym',
      'Standup',
      'Reading',
    ]);
    expect(
      (await habits.watchAll(environment: LifeEnvironment.personal).first).map(
        (h) => h.name,
      ),
      ['Gym', 'Reading'],
    );
  });

  test('a habit is saved trimmed, with its schedule kept in range', () async {
    final id = await habits.create(
      name: '  Gym ',
      environment: LifeEnvironment.personal,
      schedule: HabitSchedule.weekly,
      timesPerWeek: 12,
      weekdayMask: 0,
    );
    final h = (await habits.getHabit(id))!;
    expect(h.name, 'Gym');
    expect(h.timesPerWeek, 7);
    expect(h.weekdayMask, 127);
  });

  test(
    'editing changes its name, colour and schedule, not its days done',
    () async {
      final id = await add('Gym');
      await habits.setDone(id, today, true, today: today);
      expect(
        await habits.edit(
          id,
          name: ' Boxing ',
          color: 0xFFF43F5E,
          schedule: HabitSchedule.custom,
          timesPerWeek: 3,
          weekdayMask: 0x15,
        ),
        isTrue,
      );
      final h = (await habits.getHabit(id))!;
      expect(h.name, 'Boxing');
      expect(h.color, 0xFFF43F5E);
      expect(h.schedule, HabitSchedule.custom);
      expect(h.weekdayMask, 0x15);
      expect(await doneDays(id), ['2026-03-11']);
    },
  );

  test('a day is ticked once, and unticked', () async {
    final id = await add('Gym');
    expect(await habits.setDone(id, today, true, today: today), isTrue);
    expect(await habits.setDone(id, today, true, today: today), isTrue);
    expect(
      await habits.setDone(id, DateTime(2026, 3, 9, 18), true, today: today),
      isTrue,
    );
    expect(await doneDays(id), ['2026-03-09', '2026-03-11']);
    expect(await habits.setDone(id, today, false, today: today), isTrue);
    expect(await doneDays(id), ['2026-03-09']);
  });

  test('a day that hasn’t come can’t be ticked', () async {
    final id = await add('Gym');
    expect(
      await habits.setDone(id, DateTime(2026, 3, 12), true, today: today),
      isFalse,
    );
    expect(await doneDays(id), isEmpty);
  });

  test('deleting hides it; restoring brings it back with its days', () async {
    final id = await add('Gym');
    await habits.setDone(id, today, true, today: today);
    expect(await habits.softDelete(id), isTrue);
    expect(await habits.watchAll().first, isEmpty);
    expect(await habits.restore(id), isTrue);
    expect((await habits.watchAll().first).single.name, 'Gym');
    expect(await doneDays(id), ['2026-03-11']);
  });

  test('a deleted or missing habit is not changed, and says so', () async {
    final id = await add('Gym');
    await habits.softDelete(id);
    expect(await habits.setDone(id, today, true, today: today), isFalse);
    expect(await habits.softDelete(id), isFalse);
    expect(
      await habits.edit(
        id,
        name: 'Other',
        color: 0xFF000000,
        schedule: HabitSchedule.daily,
        timesPerWeek: 3,
        weekdayMask: 127,
      ),
      isFalse,
    );
    expect((await habits.getHabit(id))!.name, 'Gym');
    expect(await doneDays(id), isEmpty);
    expect(await habits.restore('nope'), isFalse);
    expect(await habits.setDone('nope', today, true, today: today), isFalse);
  });

  test('archiving takes it off the list and keeps its days; unarchiving '
      'brings it back', () async {
    final id = await add('Gym');
    await add('Reading');
    await habits.setDone(id, today, true, today: today);
    expect(await habits.setArchived(id, archived: true), isTrue);
    final archived = (await habits.getHabit(id))!;
    expect(archived.archivedAt, isNotNull);
    expect((await habits.watchAll().first).map((h) => h.name), ['Reading']);
    expect(
      (await habits.watchAll(includeArchived: true).first).map((h) => h.name),
      ['Gym', 'Reading'],
    );
    expect(await doneDays(id), ['2026-03-11']);
    // Archiving it again keeps the day it was archived (nothing changed).
    expect(await habits.setArchived(id, archived: true), isFalse);
    expect((await habits.getHabit(id))!.archivedAt, archived.archivedAt);
    expect(await habits.setArchived(id, archived: false), isTrue);
    expect((await habits.getHabit(id))!.archivedAt, isNull);
    expect((await habits.watchAll().first).map((h) => h.name), [
      'Gym',
      'Reading',
    ]);
    expect(await doneDays(id), ['2026-03-11']);
  });

  test('an archived habit’s days can’t be ticked or unticked', () async {
    final id = await add('Gym');
    await habits.setDone(id, DateTime(2026, 3, 9), true, today: today);
    await habits.setArchived(id, archived: true);
    expect(await habits.setDone(id, today, true, today: today), isFalse);
    expect(
      await habits.setDone(id, DateTime(2026, 3, 9), false, today: today),
      isFalse,
    );
    expect(await doneDays(id), ['2026-03-09']);
    await habits.setArchived(id, archived: false);
    expect(await habits.setDone(id, today, true, today: today), isTrue);
  });

  test('archiving twice, or unarchiving one that isn’t, changes nothing and '
      'says so', () async {
    final id = await add('Gym');
    expect(await habits.setArchived(id, archived: false), isFalse);
    expect(await habits.setArchived(id, archived: true), isTrue);
    final at = (await habits.getHabit(id))!.archivedAt;
    expect(await habits.setArchived(id, archived: true), isFalse);
    expect((await habits.getHabit(id))!.archivedAt, at);
  });

  test('restoring a deleted habit marks it changed', () async {
    final id = await add('Gym');
    await habits.softDelete(id);
    // (as if it was deleted long ago)
    await (db.update(db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(updatedAt: Value(DateTime(2026, 1, 1))),
    );
    await habits.restore(id);
    expect(
      (await habits.getHabit(id))!.updatedAt.isAfter(DateTime(2026, 1, 2)),
      isTrue,
    );
  });

  test('a deleted or missing habit is not archived, and says so', () async {
    final id = await add('Gym');
    await habits.softDelete(id);
    expect(await habits.setArchived(id, archived: true), isFalse);
    expect((await habits.getHabit(id))!.archivedAt, isNull);
    expect(await habits.setArchived('nope', archived: true), isFalse);
    expect(await habits.setArchived('nope', archived: false), isFalse);
  });

  test(
    'one habit, live: changed, deleted (still there), or never there',
    () async {
      final id = await add('Gym');
      final seen = <String?>[];
      final sub = habits
          .watchHabit(id)
          .listen(
            (h) => seen.add(
              h == null
                  ? null
                  : '${h.name}${h.deletedAt == null ? '' : ' (deleted)'}',
            ),
          );
      await pumpEventQueue();
      await habits.edit(
        id,
        name: 'Boxing',
        color: 0xFFF43F5E,
        schedule: HabitSchedule.daily,
        timesPerWeek: 3,
        weekdayMask: 127,
      );
      await pumpEventQueue();
      await habits.softDelete(id);
      await pumpEventQueue();
      await sub.cancel();
      expect(seen, ['Gym', 'Boxing', 'Boxing (deleted)']);
      expect(await habits.watchHabit('nope').first, isNull);
    },
  );
}
