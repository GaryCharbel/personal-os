import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/backup/backup_service.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/services/budget_guard.dart';
import 'package:personal_os/services/ai/spend_ledger.dart';

import '../helpers/test_db.dart';

/// A restored backup, another database or deleted rows never lower the
/// month's spend: the higher of the database and `ai_spend.json` counts.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late SpendLedger ledger;
  late AiUsageRepository usage;
  late BackupService backup;
  final now = DateTime(2027, 1, 20, 10);
  final (from, _) = spendMonth(now);
  final limits = AiLimits.of(warnAtCents: 4000, stopAtCents: 5000);

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_spend_restore_test');
    ledger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
    usage = AiUsageRepository(db, highWater: ledger);
    backup = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
      beforeReplace: () => usage.noteMonthSpend(now),
    );
  });
  tearDown(() async {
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
    await spend(db, DateTime(2027, 1, 5), 30000000);
    await spend(db, DateTime(2027, 1, 18), 15000000);
    // Nothing read the month before the restore: the restore notes it.
    await backup.importFromFile(older.path);
    expect(await db.select(db.aiUsage).get(), isEmpty);

    final after = await usage.monthSpend(from);
    expect(after.settledMicros, 45000000);
    expect(after.carriedMicros, 45000000);
    expect(after.totalMicros, 45000000);
    final check = guard(after, 6000000);
    expect(check.allowed, isFalse);
    expect(check.refusal, BudgetRefusal.wouldExceed);
    expect(guard(after, 5000000).allowed, isTrue);
  });

  test('the figure survives to the next session and another database (a '
      'swapped data folder)', () async {
    await spend(db, DateTime(2027, 1, 5), 48000000);
    expect((await usage.monthSpend(from)).totalMicros, 48000000);
    await ledger.flush();

    final other = newTestDatabase();
    addTearDown(other.close);
    await spend(other, DateTime(2027, 1, 3), 1000000);
    final nextSession = AiUsageRepository(
      other,
      highWater: await SpendLedger.load(SpendFileOnDisk.inFolder(tmp)),
    );
    final s = await nextSession.monthSpend(from);
    expect(s.settledMicros, 48000000);
    expect(s.carriedMicros, 47000000);
    expect(guard(s, 3000000).refusal, BudgetRefusal.wouldExceed);
  });

  test('requests still running count from the database on top', () async {
    await spend(db, DateTime(2027, 1, 5), 40000000);
    await usage.monthSpend(from);
    await db.delete(db.aiUsage).go();
    await spend(db, DateTime(2027, 1, 20), 2000000);
    await spend(
      db,
      DateTime(2027, 1, 20),
      9000000,
      status: AiUsageStatus.pending,
    );
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 40000000);
    expect(s.carriedMicros, 38000000);
    expect(s.pendingMicros, 9000000);
    expect(s.totalMicros, 49000000);
  });

  test('never goes down within a month, and starts again on the 1st by the '
      'app clock', () async {
    final seen = <int>[];
    final sub = usage.watchMonthSpend(from).listen((s) {
      seen.add(s.totalMicros);
    });
    addTearDown(sub.cancel);
    Future<void> settle() => pumpEventQueue();

    await settle();
    await spend(db, DateTime(2027, 1, 2), 10000000);
    await settle();
    await spend(db, DateTime(2027, 1, 9), 5000000);
    await settle();
    await db.delete(db.aiUsage).go();
    await settle();
    expect(seen, [0, 10000000, 15000000, 15000000]);
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }

    final (february, _) = spendMonth(DateTime(2027, 2, 1, 0, 0, 1));
    final feb = await usage.monthSpend(february);
    expect(feb.totalMicros, 0);
    expect(feb.carriedMicros, 0);
    // January's figure is kept as the month before.
    expect((await usage.monthSpend(from)).totalMicros, 15000000);
  });

  test('without a ledger (older callers) it is the database alone', () async {
    final plain = AiUsageRepository(db);
    await spend(db, DateTime(2027, 1, 5), 7);
    expect((await plain.monthSpend(from)).carriedMicros, 0);
    expect((await plain.monthSpend(from)).settledMicros, 7);
  });
}
