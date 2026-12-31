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
}
