import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';

import '../helpers/test_db.dart';

/// Deleted Finance entries in the Archive: restored onto their month,
/// deleted forever alone, emptied by side. A live entry is never touched.
void main() {
  late AppDatabase db;
  late FinanceRepository finance;
  late ArchivePurgeRepository purge;

  setUp(() {
    db = newTestDatabase();
    finance = FinanceRepository(db);
    purge = ArchivePurgeRepository(
      db,
      AttachmentRepository(db, () async => Directory.systemTemp),
    );
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const home = LifeEnvironment.personal;

  /// An expense of [minor] cents on [env]'s side, on 10 March 2030.
  Future<String> entry(
    int minor, {
    LifeEnvironment env = home,
    String category = 'Groceries',
  }) => finance.create(
    environment: env,
    direction: MoneyDirection.expense,
    amountMinor: minor,
    currency: 'USD',
    day: '2030-03-10',
    category: category,
  );

  Future<String> deleted(int minor, {LifeEnvironment env = home}) async {
    final id = await entry(minor, env: env);
    await finance.softDelete(id);
    return id;
  }

  Future<List<MoneyTransaction>> march() =>
      finance.watchMonth('2030-03-01', '2030-04-01', null).first;

  group('restore', () {
    test('back on its month; says whether it came back', () async {
      final id = await entry(1250);
      expect(await finance.restore(id), isFalse, reason: 'never deleted');
      await finance.softDelete(id);
      expect(await march(), isEmpty);
      expect(await finance.restore(id), isTrue);
      expect((await march()).single.id, id);
      expect(await finance.restore(id), isFalse, reason: 'already back');
      await finance.softDelete(id);
      await purge.purge(EntityType.finance, id);
      expect(await finance.restore(id), isFalse, reason: 'deleted for good');
    });

    test('a second restore writes nothing', () async {
      final id = await deleted(1250);
      expect(await finance.restore(id), isTrue);
      // Any write now fails: the second restore must not try one.
      await db.customStatement(
        'CREATE TRIGGER no_write BEFORE UPDATE ON money_transactions '
        "BEGIN SELECT RAISE(ABORT, 'written again'); END",
      );
      expect(await finance.restore(id), isFalse);
    });
  });

  group('delete forever', () {
    test('a live entry: nothing to delete forever', () async {
      final id = await entry(1250);
      expect(await purge.impactOf(EntityType.finance, id), isNull);
      expect(await purge.purge(EntityType.finance, id), isNull);
      expect(await finance.getTransaction(id), isNotNull);
    });

    test('nothing goes with it, and only it goes', () async {
      final id = await deleted(1250);
      final other = await deleted(900, env: work);
      final live = await entry(300);
      final impact = await purge.impactOf(EntityType.finance, id);
      expect(impact, const PurgeImpact());
      final out = await purge.purge(EntityType.finance, id, shown: impact);
      expect(out, isNotNull);
      expect(out!.changed, isFalse);
      expect(await finance.getTransaction(id), isNull);
      expect((await finance.getTransaction(other))!.deletedAt, isNotNull);
      expect((await finance.getTransaction(live))!.deletedAt, isNull);
    });

    test('restored meanwhile: not in the Archive, nothing deleted', () async {
      final id = await deleted(1250);
      final shown = await purge.impactOf(EntityType.finance, id);
      await finance.restore(id);
      expect(await purge.purge(EntityType.finance, id, shown: shown), isNull);
      expect((await finance.getTransaction(id))!.deletedAt, isNull);
    });

    test('a failure part-way changes nothing', () async {
      final id = await deleted(1250);
      await db.customStatement(
        'CREATE TRIGGER no_delete BEFORE DELETE ON money_transactions '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(purge.purge(EntityType.finance, id), throwsA(anything));
      expect(await finance.getTransaction(id), isNotNull);
    });
  });

  group('empty', () {
    test(
      'counts and takes them, with the other kinds; live ones stay',
      () async {
        final a = await deleted(1250, env: work);
        final b = await deleted(900);
        final live = await entry(300);
        final habits = HabitRepository(db);
        final habit = await habits.create(name: 'Stretch', environment: home);
        await habits.softDelete(habit);

        final impact = await purge.emptyImpactOf();
        expect(impact.items, {EntityType.finance: 2, EntityType.habit: 1});
        expect(impact.keys, {'finance:$a', 'finance:$b', 'habit:$habit'});
        expect((await purge.empty(shown: impact)).changed, isFalse);
        expect(await finance.getTransaction(a), isNull);
        expect(await finance.getTransaction(b), isNull);
        expect(await finance.getTransaction(live), isNotNull);
      },
    );

    test('in one view, the other side’s entries stay', () async {
      final mine = await deleted(1250, env: work);
      final theirs = await deleted(900);

      final impact = await purge.emptyImpactOf(env: work);
      expect(impact.items, {EntityType.finance: 1});
      expect(impact.noSide, 0, reason: 'every entry has a side');
      await purge.empty(env: work, shown: impact);
      expect(await finance.getTransaction(mine), isNull);
      expect((await finance.getTransaction(theirs))!.deletedAt, isNotNull);

      final personal = await purge.emptyImpactOf(env: home);
      expect(personal.items, {EntityType.finance: 1});
      await purge.empty(env: home, shown: personal);
      expect(await finance.getTransaction(theirs), isNull);
    });

    test('one restored meanwhile: changed, nothing deleted', () async {
      final id = await deleted(1250);
      final other = await deleted(900);
      final shown = await purge.emptyImpactOf();
      await finance.restore(id);
      expect((await purge.empty(shown: shown)).changed, isTrue);
      expect(await finance.getTransaction(id), isNotNull);
      expect(await finance.getTransaction(other), isNotNull);
    });
  });
}
