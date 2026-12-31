import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/backup/backup_service.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/services/budget_guard.dart';
import 'package:personal_os/services/ai/spend_ledger.dart';

import '../helpers/test_db.dart';

/// A restored backup, another database or deleted rows never lower the
/// month's spend, and spend after them still counts: the database's
/// settled sum plus a carried offset kept in `ai_spend.json`. The backup
/// service and repository are the app's own, from its providers.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late SpendLedger ledger;
  late ProviderContainer container;
  late AiUsageRepository usage;
  late BackupService backup;
  final now = DateTime(2027, 1, 20, 10);
  final (from, _) = spendMonth(now);
  final limits = AiLimits.of(warnAtCents: 4000, stopAtCents: 5000);
  const usd = 1000000;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_spend_restore_test');
    ledger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        appDataDirProvider.overrideWithValue(() async => tmp),
        nowProvider.overrideWithValue(now),
        spendLedgerProvider.overrideWithValue(ledger),
      ],
    );
    usage = container.read(aiUsageRepositoryProvider);
    backup = container.read(backupServiceProvider);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await ledger.flush();
    await tmp.delete(recursive: true);
  });

  Future<void> spend(
    AppDatabase into,
    DateTime at,
    int costMicros, {
    String status = AiUsageStatus.ok,
  }) => into
      .into(into.aiUsage)
      .insert(
        AiUsageCompanion.insert(
          model: 'sample-model',
          feature: 'chat',
          costMicros: Value(costMicros),
          status: Value(status),
          createdAt: Value(at),
        ),
      );

  BudgetCheck guard(MonthSpend s, int nextMicros) => checkBudget(
    spentMicros: s.settledMicros,
    pendingMicros: s.pendingMicros,
    nextCostMicros: nextMicros,
    limits: limits,
    now: now,
  );

  test('restoring an older backup keeps the spend, and a request past the '
      'stop is still refused', () async {
    final older = await backup.exportToFile(p.join(tmp.path, 'older.json'));
    await spend(db, DateTime(2027, 1, 5), 30 * usd);
    await spend(db, DateTime(2027, 1, 18), 15 * usd);
    // Nothing read the month before the restore: the restore notes it.
    await backup.importFromFile(older.path);
    expect(await db.select(db.aiUsage).get(), isEmpty);

    final after = await usage.monthSpend(from);
    expect(after.settledMicros, 45 * usd);
    expect(after.carriedMicros, 45 * usd);
    expect(after.totalMicros, 45 * usd);
    final check = guard(after, 6 * usd);
    expect(check.allowed, isFalse);
    expect(check.refusal, BudgetRefusal.wouldExceed);
    expect(guard(after, 5 * usd).allowed, isTrue);
  });

  test(
    'spend after a restore counts on top: \$45 spent, a \$10 backup '
    'restored, \$3 more is \$48 and a request past \$50 is refused',
    () async {
      await spend(db, DateTime(2027, 1, 3), 10 * usd);
      final older = await backup.exportToFile(p.join(tmp.path, 'older.json'));
      await spend(db, DateTime(2027, 1, 12), 35 * usd);
      expect((await usage.monthSpend(from)).settledMicros, 45 * usd);

      await backup.importFromFile(older.path);
      final restored = await usage.monthSpend(from);
      expect(restored.settledMicros, 45 * usd);
      expect(restored.carriedMicros, 35 * usd);

      await spend(db, DateTime(2027, 1, 20), 3 * usd);
      final s = await usage.monthSpend(from);
      expect(s.settledMicros, 48 * usd);
      expect(s.carriedMicros, 35 * usd);
      expect(guard(s, 2 * usd).allowed, isTrue);
      expect(guard(s, 2 * usd + 10000).refusal, BudgetRefusal.wouldExceed);
    },
  );

  test('restoring an older backup and then the newer one again gives the '
      'figure from before, not the newer rows counted twice', () async {
    final seen = <int>[];
    final sub = usage.watchMonthSpend(from).listen((s) {
      seen.add(s.totalMicros);
    });
    addTearDown(sub.cancel);

    await spend(db, DateTime(2027, 1, 3), 10 * usd);
    final older = await backup.exportToFile(p.join(tmp.path, 'older.json'));
    await spend(db, DateTime(2027, 1, 12), 35 * usd);
    final newer = await backup.exportToFile(p.join(tmp.path, 'newer.json'));
    await pumpEventQueue();

    await backup.importFromFile(older.path);
    await pumpEventQueue();
    expect((await usage.monthSpend(from)).settledMicros, 45 * usd);

    await backup.importFromFile(newer.path);
    await pumpEventQueue();
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 45 * usd);
    expect(s.carriedMicros, 0);
    expect(seen.last, 45 * usd);
    // And it never showed more than was spent along the way.
    expect(seen.every((m) => m <= 45 * usd), isTrue, reason: '$seen');

    await spend(db, DateTime(2027, 1, 20), 1 * usd);
    expect((await usage.monthSpend(from)).settledMicros, 46 * usd);
  });

  // A request running while a backup is restored: it may finish before,
  // during or after the restore. Each case lets the restore run a different
  // number of turns before the request finishes. Its cost is counted every
  // time, whether its row was settled before the restore took it (the
  // earliest timing) or recorded again after it (the latest).
  const timings = [0, 1, 2, 3, 4, 6, 8, 12, 20, 40];
  for (final turns in timings) {
    test('a request finishing during or just after a restore is counted '
        '(after $turns turns)', () async {
      await spend(db, DateTime(2027, 1, 3), 10 * usd);
      final older = await backup.exportData();
      await spend(db, DateTime(2027, 1, 12), 35 * usd);
      final id = await usage.recordPending(
        model: 'sample-model',
        feature: 'chat',
        reservedMicros: 5 * usd,
        at: now,
      );
      expect((await usage.noteMonthSpend(now)).totalMicros, 50 * usd);

      final restoring = backup.importData(older);
      for (var i = 0; i < turns; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await usage.finish(
        id,
        status: AiUsageStatus.ok,
        costMicros: 3 * usd,
        latencyMs: 900,
      );
      // As the chat does after settling.
      await usage.noteMonthSpend(now);
      await restoring;

      final s = await usage.monthSpend(from);
      expect(s.settledMicros, 48 * usd);
      expect(s.pendingMicros, 0);
      // Which path ran: a row with the request's id after the restore can
      // only be the one finish recorded again once the restore took it.
      final recordedAgain = await (db.select(
        db.aiUsage,
      )..where((u) => u.id.equals(id))).getSingleOrNull();
      if (turns == timings.first) {
        expect(recordedAgain, isNull, reason: 'settled before the restore');
      }
      if (turns == timings.last) {
        expect(recordedAgain?.costMicros, 3 * usd, reason: 'recorded after');
      }
    });
  }

  test('a request left pending by a crash, then a restore within minutes: '
      'its worst case still counts and a request past the stop is '
      'refused', () async {
    await spend(db, DateTime(2027, 1, 3), 10 * usd);
    final older = await backup.exportData();
    await spend(db, DateTime(2027, 1, 12), 35 * usd);
    // The last session crashed five minutes ago with $5 reserved.
    await spend(
      db,
      now.subtract(const Duration(minutes: 5)),
      5 * usd,
      status: AiUsageStatus.pending,
    );
    expect((await usage.monthSpend(from)).totalMicros, 50 * usd);

    await backup.importData(older);
    final s = await usage.monthSpend(from);
    expect(s.totalMicros, 50 * usd);
    expect(s.settledMicros, 50 * usd);
    // The stop is reached: even a cent more is refused, and so is $5.
    expect(guard(s, 10000).allowed, isFalse);
    expect(guard(s, 5 * usd).allowed, isFalse);
  });

  test('a failed restore after a crash leaves the month as it was, never '
      'counting the crashed request twice', () async {
    final activity = ActivityRepository(db);
    final project = await ProjectRepository(
      db,
      activity,
    ).create(name: 'Website relaunch', environment: LifeEnvironment.work);
    await TaskRepository(db, activity).create(
      title: 'Sample task',
      environment: LifeEnvironment.work,
      projectId: project,
    );
    final data = await backup.exportData();
    final broken = Map<String, Object?>.from(data['tables']! as Map)
      ..['projects'] = <Object?>[];
    await spend(db, DateTime(2027, 1, 12), 45 * usd);
    await spend(
      db,
      now.subtract(const Duration(minutes: 5)),
      5 * usd,
      status: AiUsageStatus.pending,
    );
    await expectLater(
      backup.importData({...data, 'tables': broken}),
      throwsA(isA<BackupException>()),
    );
    final s = await usage.monthSpend(from);
    expect(s.totalMicros, 50 * usd);
  });

  test('the clock moved back a month after a restore still counts the later '
      'month\'s spend', () async {
    final (december, _) = spendMonth(DateTime(2026, 12, 15, 12));
    await spend(db, DateTime(2026, 12, 10), 20 * usd);
    expect((await usage.monthSpend(december)).settledMicros, 20 * usd);
    final lastOfDecember = await backup.exportData();
    await spend(db, DateTime(2027, 1, 12), 45 * usd);
    expect((await usage.monthSpend(from)).settledMicros, 45 * usd);

    await backup.importData(lastOfDecember);
    expect((await usage.monthSpend(from)).settledMicros, 45 * usd);
    // The clock is set to 15 December: everything since 1 December counts,
    // as it did while January's rows were in the database.
    final s = await usage.monthSpend(december);
    expect(s.settledMicros, 65 * usd);
    expect(
      checkBudget(
        spentMicros: s.settledMicros,
        pendingMicros: s.pendingMicros,
        nextCostMicros: 10000,
        limits: limits,
        now: DateTime(2026, 12, 15, 12),
      ).allowed,
      isFalse,
    );
  });

  test('two restores in different months, then the clock set back to the '
      'first: both losses count', () async {
    final decemberNow = DateTime(2026, 12, 20, 10);
    final (december, _) = spendMonth(decemberNow);
    final inDecember = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        appDataDirProvider.overrideWithValue(() async => tmp),
        nowProvider.overrideWithValue(decemberNow),
        spendLedgerProvider.overrideWithValue(ledger),
      ],
    );
    addTearDown(inDecember.dispose);
    final decemberUsage = inDecember.read(aiUsageRepositoryProvider);
    final decemberBackup = inDecember.read(backupServiceProvider);

    // December: $20 spent, then a backup holding $8 of it restored.
    await spend(db, DateTime(2026, 12, 3), 8 * usd);
    final early = await decemberBackup.exportData();
    await spend(db, DateTime(2026, 12, 10), 12 * usd);
    expect((await decemberUsage.monthSpend(december)).settledMicros, 20 * usd);
    await decemberBackup.importData(early);
    expect((await decemberUsage.monthSpend(december)).settledMicros, 20 * usd);

    // January: $25 spent, then a backup holding $5 of it restored.
    await spend(db, DateTime(2027, 1, 5), 5 * usd);
    final janEarly = await backup.exportData();
    await spend(db, DateTime(2027, 1, 12), 20 * usd);
    expect((await usage.monthSpend(from)).settledMicros, 25 * usd);
    await backup.importData(janEarly);
    expect((await usage.monthSpend(from)).settledMicros, 25 * usd);

    // The clock set back to December: $13 in the database from December
    // on, $32 lost in the two restores.
    final s = await decemberUsage.monthSpend(december);
    expect(s.settledMicros, 45 * usd);
    expect(s.carriedMicros, 32 * usd);
  });

  test('a restore whose after-hook fails still restores, and the figure is '
      'at least what it was before', () async {
    await spend(db, DateTime(2027, 1, 3), 10 * usd);
    final older = await backup.exportToFile(p.join(tmp.path, 'older.json'));
    await spend(db, DateTime(2027, 1, 12), 35 * usd);
    final failing = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
      beforeReplace: () => usage.noteMonthSpend(now),
      afterReplace: () async => throw StateError('made up'),
    );
    await failing.importFromFile(older.path);
    expect(await db.select(db.aiUsage).get(), hasLength(1));
    expect(
      (await usage.monthSpend(from)).settledMicros,
      greaterThanOrEqualTo(45 * usd),
    );
  });

  test('the figure survives to the next session and another database (a '
      'swapped data folder)', () async {
    await spend(db, DateTime(2027, 1, 5), 48 * usd);
    expect((await usage.monthSpend(from)).totalMicros, 48 * usd);
    await ledger.flush();

    final other = newTestDatabase();
    addTearDown(other.close);
    await spend(other, DateTime(2027, 1, 3), 1 * usd);
    final nextLedger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
    final nextSession = AiUsageRepository(other, highWater: nextLedger);
    final s = await nextSession.monthSpend(from);
    await nextLedger.flush();
    expect(s.settledMicros, 48 * usd);
    expect(s.carriedMicros, 47 * usd);
    expect(guard(s, 3 * usd).refusal, BudgetRefusal.wouldExceed);
  });

  test('rows deleted while the app was closed: the next session keeps the '
      'figure and new spend adds to it', () async {
    await spend(db, DateTime(2027, 1, 4), 20 * usd);
    await spend(db, DateTime(2027, 1, 6), 10 * usd);
    expect((await usage.monthSpend(from)).settledMicros, 30 * usd);
    await ledger.flush();
    // "Closed": the \$20 row goes, then a new session opens.
    await (db.delete(
      db.aiUsage,
    )..where((u) => u.costMicros.equals(20 * usd))).go();
    final nextLedger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
    final nextSession = AiUsageRepository(db, highWater: nextLedger);
    expect((await nextSession.monthSpend(from)).settledMicros, 30 * usd);

    await spend(db, DateTime(2027, 1, 20), 4 * usd);
    final s = await nextSession.monthSpend(from);
    expect(s.settledMicros, 34 * usd);
    expect(s.carriedMicros, 20 * usd);
    await nextLedger.flush();
  });

  test('requests still running count from the database on top', () async {
    await spend(db, DateTime(2027, 1, 5), 40 * usd);
    await usage.monthSpend(from);
    await db.delete(db.aiUsage).go();
    // The month is counted when the table changes (as the watchers do).
    await usage.monthSpend(from);
    await spend(db, DateTime(2027, 1, 20), 2 * usd);
    await spend(
      db,
      DateTime(2027, 1, 20),
      9 * usd,
      status: AiUsageStatus.pending,
    );
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 42 * usd);
    expect(s.carriedMicros, 40 * usd);
    expect(s.pendingMicros, 9 * usd);
    expect(s.totalMicros, 51 * usd);
  });

  test('never goes down within a month, and starts again on the 1st by the '
      'app clock with no carry', () async {
    final seen = <int>[];
    final sub = usage.watchMonthSpend(from).listen((s) {
      seen.add(s.totalMicros);
    });
    addTearDown(sub.cancel);
    Future<void> settle() => pumpEventQueue();

    await settle();
    await spend(db, DateTime(2027, 1, 2), 10 * usd);
    await settle();
    await spend(db, DateTime(2027, 1, 9), 5 * usd);
    await settle();
    await db.delete(db.aiUsage).go();
    await settle();
    expect(seen, [0, 10 * usd, 15 * usd, 15 * usd]);
    expect((await usage.monthSpend(from)).carriedMicros, 15 * usd);

    final (february, _) = spendMonth(DateTime(2027, 2, 1, 0, 0, 1));
    await spend(db, DateTime(2027, 2, 1, 9), 2 * usd);
    final feb = await usage.monthSpend(february);
    expect(feb.totalMicros, 2 * usd);
    expect(feb.carriedMicros, 0);
    // January's figure is kept as the month before.
    expect((await usage.monthSpend(from)).settledMicros, 17 * usd);
  });

  test('without a ledger (older callers) it is the database alone', () async {
    final plain = AiUsageRepository(db);
    await spend(db, DateTime(2027, 1, 5), 7);
    expect((await plain.monthSpend(from)).carriedMicros, 0);
    expect((await plain.monthSpend(from)).settledMicros, 7);
  });
}
