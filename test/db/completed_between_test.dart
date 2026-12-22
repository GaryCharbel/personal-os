import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;

  setUp(() {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
  });
  tearDown(() => db.close());

  final start = DateTime(2026, 3, 12);
  final end = DateTime(2026, 3, 19);

  /// A task finished at [at] (set directly: setStatus stamps the real now).
  Future<String> finished(
    String title,
    DateTime at, {
    LifeEnvironment env = LifeEnvironment.work,
    int? estimated,
    int? actual,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: env,
      estimatedMinutes: estimated,
    );
    await tasks.update(
      id,
      TasksCompanion(
        status: const Value(TaskStatus.completed),
        completedAt: Value(at),
        actualMinutes: Value(actual),
      ),
    );
    return id;
  }

  test(
    'returns tasks finished in the range with the counted columns',
    () async {
      await finished(
        'Write release notes',
        DateTime(2026, 3, 14, 9),
        estimated: 30,
        actual: 45,
      );
      await finished(
        'Book dentist',
        DateTime(2026, 3, 18, 20),
        env: LifeEnvironment.personal,
      );
      final rows = await tasks.watchCompletedBetween(start, end).first;
      expect(rows, hasLength(2));
      expect(rows.first.completedAt, DateTime(2026, 3, 14, 9));
      expect(rows.first.environment, LifeEnvironment.work);
      expect(rows.first.estimatedMinutes, 30);
      expect(rows.first.actualMinutes, 45);
      expect(rows.last.environment, LifeEnvironment.personal);
    },
  );

  test('the range is start-inclusive and end-exclusive', () async {
    await finished('On the start', start);
    await finished('Just before', start.subtract(const Duration(seconds: 1)));
    await finished('On the end', end);
    final rows = await tasks.watchCompletedBetween(start, end).first;
    expect(rows.map((r) => r.completedAt), [start]);
  });

  test(
    'archived finished tasks count; deleted and reopened ones do not',
    () async {
      final archived = await finished('Archived', DateTime(2026, 3, 13, 10));
      await tasks.setStatus(archived, TaskStatus.archived);
      final deleted = await finished('Deleted', DateTime(2026, 3, 13, 11));
      await tasks.softDelete([deleted]);
      final reopened = await finished('Reopened', DateTime(2026, 3, 13, 12));
      await tasks.setStatus(reopened, TaskStatus.todo);
      await tasks.create(
        title: 'Never finished',
        environment: LifeEnvironment.work,
      );

      final rows = await tasks.watchCompletedBetween(start, end).first;
      expect(rows.map((r) => r.completedAt), [DateTime(2026, 3, 13, 10)]);
    },
  );

  test('updates when a task is finished', () async {
    final stream = tasks.watchCompletedBetween(start, end);
    final seen = <int>[];
    final sub = stream.listen((rows) => seen.add(rows.length));
    await pumpEventQueue();
    await finished('Late finish', DateTime(2026, 3, 15, 8));
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.first, 0);
    expect(seen.last, 1);
  });
}
