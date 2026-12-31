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
