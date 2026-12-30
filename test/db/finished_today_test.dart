import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';
import 'package:personal_os/features/overview/application/overview.dart';

import '../helpers/test_db.dart';

/// The Overview's "Completed today" and the Analytics page's count for
/// today read the same tasks the same way (issue #200): archived finished
/// tasks count, reopened and deleted ones don't.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  final now = DateTime(2026, 3, 14, 15);

  setUp(() {
    db = newTestDatabase();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        nowProvider.overrideWithValue(now),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  /// A task finished at [at] (set directly: setStatus stamps the real now).
  Future<String> finished(
    String title,
    DateTime at, {
    LifeEnvironment env = LifeEnvironment.work,
  }) async {
    final tasks = container.read(taskRepositoryProvider);
    final id = await tasks.create(title: title, environment: env);
    await tasks.update(
      id,
      TasksCompanion(
        status: const Value(TaskStatus.completed),
        completedAt: Value(at),
      ),
    );
    return id;
  }

  Future<({int overview, int analytics})> counts() async {
    container.listen(todayStatsProvider, (_, _) {});
    container.listen(completedPerDayProvider, (_, _) {});
    final stats = await container.read(todayStatsProvider.future);
    await container.read(completedInPeriodProvider.future);
    final days = container.read(completedPerDayProvider).value!;
    return (overview: stats.completed, analytics: days.last.total);
  }

  Future<void> seed() async {
    final tasks = container.read(taskRepositoryProvider);
    await finished('Write release notes', DateTime(2026, 3, 14, 9));
    await finished(
      'Book dentist',
      DateTime(2026, 3, 14, 10),
      env: LifeEnvironment.personal,
    );
    final archived = await finished(
      'Website relaunch brief',
      DateTime(2026, 3, 14, 11),
    );
    await tasks.setStatus(archived, TaskStatus.archived);
    final reopened = await finished(
      'Expense report',
      DateTime(2026, 3, 14, 12),
    );
    await tasks.setStatus(reopened, TaskStatus.todo);
    final deleted = await finished('Old draft', DateTime(2026, 3, 14, 13));
    await tasks.softDelete([deleted]);
    await finished('Yesterday', DateTime(2026, 3, 13, 23, 59));
    await finished('Tomorrow', DateTime(2026, 3, 15));
  }

  test('both count the same tasks finished today', () async {
    await seed();
    final c = await counts();
    // Two still finished plus the archived one.
    expect(c, (overview: 3, analytics: 3));
  });

  test('both count the same in the Work view', () async {
    await seed();
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.work);
    final c = await counts();
    expect(c, (overview: 2, analytics: 2));
  });
}
