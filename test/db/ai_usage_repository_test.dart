import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late AiUsageRepository usage;
  final from = DateTime(2027, 1);

  setUp(() {
    db = newTestDatabase();
    usage = AiUsageRepository(db);
  });
  tearDown(() => db.close());

  Future<void> row(
    DateTime at,
    int costMicros, {
    String status = AiUsageStatus.ok,
  }) => db
      .into(db.aiUsage)
      .insert(
        AiUsageCompanion.insert(
          model: 'sample-model',
          feature: 'chat',
          costMicros: Value(costMicros),
          status: Value(status),
          createdAt: Value(at),
        ),
      );

  test('an empty month has spent nothing', () async {
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 0);
    expect(s.pendingMicros, 0);
    expect(await usage.monthSpendMicros(from), 0);
  });

  test('sums the month, failed requests included', () async {
    await row(DateTime(2027, 1, 3, 10), 1200000);
    await row(DateTime(2027, 1, 20, 22), 300000, status: AiUsageStatus.error);
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 1500000);
    expect(s.pendingMicros, 0);
    expect(s.totalMicros, 1500000);
  });

  test('a pending request counts at its reserved worst case', () async {
    await row(DateTime(2027, 1, 3), 1000000);
    // Reserved before sending; the app stopped before it finished.
    await row(DateTime(2027, 1, 4), 250000, status: AiUsageStatus.pending);
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 1000000);
    expect(s.pendingMicros, 250000);
    expect(await usage.monthSpendMicros(from), 1250000);
  });

  test(
    'rows before the month are left out; the first instant counts',
    () async {
      await row(DateTime(2026, 12, 31, 23, 59, 59), 1);
      await row(from, 10);
      await row(DateTime(2027, 1, 31, 23, 59, 59), 100);
      expect(await usage.monthSpendMicros(from), 110);
    },
  );

  test('a row stamped after the month (the clock moved back) still counts, '
      'so turning the clock back never hides spend', () async {
    await row(DateTime(2027, 1, 3), 100);
    // Written while the clock said March; it now says January.
    await row(DateTime(2027, 3, 9, 12), 4000000);
    await row(DateTime(2030, 1, 1), 5, status: AiUsageStatus.pending);
    final s = await usage.monthSpend(from);
    expect(s.settledMicros, 4000100);
    expect(s.pendingMicros, 5);
  });

  test('a negative cost (a bad row) never lowers the total', () async {
    await row(DateTime(2027, 1, 5), 500);
    await row(DateTime(2027, 1, 6), -400);
    expect(await usage.monthSpendMicros(from), 500);
  });

  test('the stream follows new rows', () async {
    final seen = <int>[];
    final sub = usage
        .watchMonthSpend(from)
        .listen((s) => seen.add(s.totalMicros));
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await row(DateTime(2027, 1, 9), 700);
    // Wait until the stream has caught up, however long that takes.
    while (seen.isEmpty || seen.last != 700) {
      await pumpEventQueue();
    }
    expect(seen.first, 0);
    expect(seen.last, 700);
  });

  test('a pending row reserves its worst case until it is finished', () async {
    final id = await usage.recordPending(
      model: 'sample-model',
      feature: 'chat',
      reservedMicros: 90000,
      at: DateTime(2027, 1, 9),
    );
    expect(
      await usage.monthSpend(from),
      const MonthSpend(pendingMicros: 90000),
    );
    expect(
      await usage.finish(
        id,
        status: AiUsageStatus.ok,
        costMicros: 1234,
        inputTokens: 40,
        outputTokens: 33,
        cacheReadTokens: 5,
        cacheWriteTokens: 6,
        model: 'sample-model-answered',
        latencyMs: 820,
      ),
      isTrue,
    );
    expect(await usage.monthSpend(from), const MonthSpend(settledMicros: 1234));
    final row = await db.select(db.aiUsage).getSingle();
    expect(row.status, AiUsageStatus.ok);
    expect(row.inputTokens, 40);
    expect(row.outputTokens, 33);
    expect(row.cacheReadTokens, 5);
    expect(row.cacheWriteTokens, 6);
    expect(row.model, 'sample-model-answered');
    expect(row.feature, 'chat');
    expect(row.latencyMs, 820);
    expect(row.errorType, isNull);
  });

  test('a failure without usage keeps the counts at zero', () async {
    final id = await usage.recordPending(
      model: 'sample-model',
      feature: 'chat',
      reservedMicros: 90000,
      at: DateTime(2027, 1, 9),
    );
    await usage.finish(
      id,
      status: AiUsageStatus.error,
      costMicros: 90000,
      errorType: 'cutOff',
      latencyMs: 10,
    );
    final row = await db.select(db.aiUsage).getSingle();
    expect(row.status, AiUsageStatus.error);
    expect(row.costMicros, 90000);
    expect(row.inputTokens, 0);
    expect(row.model, 'sample-model');
    expect(row.errorType, 'cutOff');
  });

  test('finishing a row that is gone says so', () async {
    expect(
      await usage.finish(
        'missing',
        status: AiUsageStatus.ok,
        costMicros: 1,
        latencyMs: 1,
      ),
      isFalse,
    );
  });

  test('a reserved row that vanished (a restore during the request) is '
      'recorded settled when the request finishes', () async {
    final at = DateTime(2027, 1, 9, 10);
    final id = await usage.recordPending(
      model: 'sample-model',
      feature: 'chat',
      reservedMicros: 90000,
      at: at,
    );
    await db.delete(db.aiUsage).go();
    expect(
      await usage.finish(
        id,
        status: AiUsageStatus.ok,
        costMicros: 1234,
        inputTokens: 40,
        outputTokens: 33,
        model: 'sample-model-answered',
        latencyMs: 820,
      ),
      isTrue,
    );
    final row = await db.select(db.aiUsage).getSingle();
    expect(row.id, id);
    expect(row.status, AiUsageStatus.ok);
    expect(row.costMicros, 1234);
    expect(row.inputTokens, 40);
    expect(row.outputTokens, 33);
    expect(row.model, 'sample-model-answered');
    expect(row.feature, 'chat');
    expect(row.createdAt, at);
    expect(row.latencyMs, 820);
    expect(await usage.monthSpend(from), const MonthSpend(settledMicros: 1234));

    // Finishing it again changes that row; it is never counted twice.
    await usage.finish(
      id,
      status: AiUsageStatus.ok,
      costMicros: 1500,
      latencyMs: 900,
    );
    expect((await db.select(db.aiUsage).getSingle()).costMicros, 1500);
  });

  test('a vanished row keeps the reserved model when the answer named '
      'none', () async {
    final id = await usage.recordPending(
      model: 'sample-model',
      feature: 'chat',
      reservedMicros: 90000,
      at: DateTime(2027, 1, 9, 10),
    );
    await db.delete(db.aiUsage).go();
    await usage.finish(
      id,
      status: AiUsageStatus.error,
      costMicros: 0,
      errorType: 'notSent',
      latencyMs: 0,
    );
    final row = await db.select(db.aiUsage).getSingle();
    expect(row.model, 'sample-model');
    expect(row.status, AiUsageStatus.error);
    expect(row.errorType, 'notSent');
  });

  group(
    'pending rows left behind (a crash, or a restore brought them back)',
    () {
      final now = DateTime(2027, 1, 20, 15, 30);

      Future<String> pendingRow(DateTime at, int costMicros) async =>
          (await db
                  .into(db.aiUsage)
                  .insertReturning(
                    AiUsageCompanion.insert(
                      model: 'sample-model',
                      feature: 'chat',
                      costMicros: Value(costMicros),
                      status: const Value(AiUsageStatus.pending),
                      createdAt: Value(at),
                    ),
                  ))
              .id;

      test('settle at their reserved worst case once older than the longest '
          'timeout plus a margin, and keep counting', () async {
        expect(stalePendingAfter, greaterThan(const Duration(seconds: 600)));
        final stale = await pendingRow(
          now.subtract(stalePendingAfter + const Duration(seconds: 1)),
          700000,
        );
        final edge = await pendingRow(now.subtract(stalePendingAfter), 50000);
        final fresh = await pendingRow(
          now.subtract(const Duration(minutes: 5)),
          30000,
        );
        final before = await usage.monthSpend(from);
        expect(await usage.settleStalePending(now), 1);
        final rows = {
          for (final r in await db.select(db.aiUsage).get()) r.id: r,
        };
        expect(rows[stale]!.status, AiUsageStatus.error);
        expect(rows[stale]!.errorType, 'unfinished');
        expect(rows[stale]!.costMicros, 700000);
        expect(rows[edge]!.status, AiUsageStatus.pending);
        expect(rows[fresh]!.status, AiUsageStatus.pending);
        final after = await usage.monthSpend(from);
        expect(after.totalMicros, before.totalMicros);
        expect(after.settledMicros, 700000);
        expect(after.pendingMicros, 80000);
      });

      test('at start every pending row is left over, whatever its age: it is '
          'settled at its worst case', () async {
        await pendingRow(now.subtract(const Duration(minutes: 1)), 500000);
        // While the app runs, a minute-old row is left alone...
        expect(
          await usage.noteMonthSpend(now),
          const MonthSpend(pendingMicros: 500000),
        );
        // ...but at start nothing can still be running.
        expect(
          await usage.noteMonthSpend(now, atStart: true),
          const MonthSpend(settledMicros: 500000),
        );
      });

      test('counting the month settles them too', () async {
        await pendingRow(DateTime(2027, 1, 2), 700000);
        final s = await usage.noteMonthSpend(now);
        expect(s, const MonthSpend(settledMicros: 700000));
      });

      test('a request this session is still running is never settled early, '
          'however long it takes', () async {
        final running = await usage.recordPending(
          model: 'sample-model',
          feature: 'chat',
          reservedMicros: 90000,
          at: now.subtract(const Duration(hours: 2)),
        );
        expect(await usage.settleStalePending(now), 0);
        expect(
          (await db.select(db.aiUsage).getSingle()).status,
          AiUsageStatus.pending,
        );
        // Once it finishes, its real cost is written as usual.
        await usage.finish(
          running,
          status: AiUsageStatus.ok,
          costMicros: 1200,
          latencyMs: 7200000,
        );
        expect(
          await usage.monthSpend(from),
          const MonthSpend(settledMicros: 1200),
        );
      });

      test(
        'a row from another session (left by a crash) is settled even with a '
        'reservation running now',
        () async {
          await usage.recordPending(
            model: 'sample-model',
            feature: 'chat',
            reservedMicros: 90000,
            at: now,
          );
          await pendingRow(DateTime(2027, 1, 3), 400000);
          expect(await usage.settleStalePending(now), 1);
          expect(
            await usage.monthSpend(from),
            const MonthSpend(settledMicros: 400000, pendingMicros: 90000),
          );
        },
      );
    },
  );

  group('rows dated after today (the clock was ahead)', () {
    final today = DateTime(2027, 1, 20);
    final now = DateTime(2027, 1, 20, 15, 30);

    test('are added up; today and earlier are not', () async {
      await row(DateTime(2027, 1, 20, 23, 59, 59), 100); // today
      await row(DateTime(2027, 1, 21), 2000000); // the first instant after
      await row(DateTime(2027, 3, 9, 12), 300000);
      await row(DateTime(2027, 2, 1), 7, status: AiUsageStatus.pending);
      await row(DateTime(2027, 2, 2), -50); // a bad row lowers nothing
      expect(await usage.futureSpendMicros(today), 2300007);
    });

    test('none: nothing to show', () async {
      await row(DateTime(2027, 1, 3), 100);
      expect(await usage.futureSpendMicros(today), 0);
    });

    test(
      'moving them to now keeps them in this month and out of the next',
      () async {
        await row(DateTime(2027, 1, 3), 100);
        await row(DateTime(2027, 3, 9, 12), 4000000);
        await row(DateTime(2027, 2, 1), 5, status: AiUsageStatus.pending);
        final february = DateTime(2027, 2);
        // Before: a March date counts in January and in February.
        expect(await usage.monthSpendMicros(february), 4000005);

        expect(await usage.moveFutureRowsTo(now), 2);

        expect(await usage.futureSpendMicros(today), 0);
        final january = await usage.monthSpend(from);
        expect(january.settledMicros, 4000100);
        expect(january.pendingMicros, 5);
        expect(await usage.monthSpendMicros(february), 0);
        final dates =
            await (db.select(db.aiUsage)
                  ..where((u) => u.costMicros.isBiggerThanValue(100)))
                .map((u) => u.createdAt)
                .get();
        expect(dates, everyElement(now));
      },
    );

    test('moving when there are none changes nothing', () async {
      await row(DateTime(2027, 1, 20, 9), 100);
      expect(await usage.moveFutureRowsTo(now), 0);
      final dates = await db.select(db.aiUsage).map((u) => u.createdAt).get();
      expect(dates, [DateTime(2027, 1, 20, 9)]);
    });

    test('the stream follows a move', () async {
      await row(DateTime(2027, 2, 1), 900);
      final seen = <int>[];
      final sub = usage.watchFutureSpendMicros(today).listen(seen.add);
      addTearDown(sub.cancel);
      while (seen.isEmpty) {
        await pumpEventQueue();
      }
      expect(seen.first, 900);
      await usage.moveFutureRowsTo(now);
      while (seen.last != 0) {
        await pumpEventQueue();
      }
    });
  });
}
