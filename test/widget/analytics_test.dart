import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/widgets/charts.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// A fixed Wednesday morning: nothing depends on the real date.
final _now = DateTime(2026, 3, 18, 10);
const _small = Size(1100, 700);

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository repo;

  setUp(() async {
    db = newTestDatabase();
    repo = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_analytics_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> finished(
    WidgetTester tester,
    DateTime at, {
    LifeEnvironment env = LifeEnvironment.work,
    String title = 'Finished task',
  }) => tester.runAsync(() async {
    final id = await repo.create(title: title, environment: env);
    await repo.update(
      id,
      TasksCompanion(
        status: const Value(TaskStatus.completed),
        completedAt: Value(at),
      ),
    );
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    List<Override> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: _small,
    settings: settings,
    location: '/analytics',
    overrides: [nowProvider.overrideWithValue(_now), ...overrides],
  );

  String tile(WidgetTester tester, String key) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
      )
      .map((t) => t.data)
      .join(' | ');

  testWidgets('counts the last 7 days, with a bar per day', (tester) async {
    await finished(tester, DateTime(2026, 3, 12, 9)); // first day of 7
    await finished(tester, DateTime(2026, 3, 16, 9));
    await finished(tester, DateTime(2026, 3, 16, 17));
    await finished(
      tester,
      DateTime(2026, 3, 16, 20),
      env: LifeEnvironment.personal,
    );
    await finished(tester, DateTime(2026, 3, 18, 8));
    // Outside the 7 days: not counted.
    await finished(tester, DateTime(2026, 3, 11, 23));
    await open(tester);

    expect(find.text('Analytics'), findsWidgets);
    expect(tile(tester, 'analytics-completed'), contains('5'));
    expect(tile(tester, 'analytics-completed'), contains('The last 7 days'));
    expect(tile(tester, 'analytics-average'), contains('0.7'));
    expect(tile(tester, 'analytics-best'), contains('3'));
    expect(tile(tester, 'analytics-best'), contains('Mon 16 Mar'));
    final chart = tester.widget<BarChart>(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    expect(chart.bars.map((b) => b.value), [1, 0, 0, 0, 3, 0, 1]);
    expect(chart.bars.last.emphasis, isTrue);
    expect(
      chart.bars[4].tooltip,
      'Mon 16 Mar: 3 completed (2 Work, 1 Personal)',
    );
    expect(find.byKey(const Key('analytics-empty')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches period by click and by the keys 1, 2 and 3', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 1, 9));
    await finished(tester, DateTime(2026, 1, 5, 9));
    await open(tester);
    expect(find.byKey(const Key('analytics-empty')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('30 days'));
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('The last 30 days'));
    expect(
      tester
          .widget<BarChart>(find.byKey(const Key('analytics-per-day-chart')))
          .bars,
      hasLength(30),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('2'));
    // 11 whole weeks from Monday 29 Dec, plus Monday to Wednesday.
    expect(
      tester
          .widget<BarChart>(find.byKey(const Key('analytics-per-day-chart')))
          .bars,
      hasLength(80),
    );
    expect(tester.takeException(), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('The last 7 days'));
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await finished(tester, DateTime(2026, 3, 17, 9));
    await finished(
      tester,
      DateTime(2026, 3, 17, 19),
      env: LifeEnvironment.personal,
    );
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(tile(tester, 'analytics-completed'), contains('1'));
    expect(find.text('Work only'), findsOneWidget);
    final chart = tester.widget<BarChart>(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    // No split in a one-sided view.
    expect(chart.bars[5].tooltip, 'Tue 17 Mar: 1 completed');
  });

  testWidgets('empty: says so and leads to Tasks', (tester) async {
    await open(tester);
    expect(find.text('Nothing completed in the last 7 days'), findsOneWidget);
    expect(tile(tester, 'analytics-best'), contains('Nothing finished yet'));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('analytics-open-tasks')));
    await settleApp(tester);
    expect(find.byKey(const Key('analytics-per-day')), findsNothing);
    expect(find.text('Tasks'), findsWidgets);
  });

  testWidgets('a read error is explained, with Try again', (tester) async {
    await open(
      tester,
      overrides: [
        completedInPeriodProvider.overrideWith(
          (ref) => Stream<List<CompletedTask>>.error(
            StateError('database is locked'),
          ),
        ),
      ],
    );
    expect(find.byKey(const Key('analytics-error')), findsOneWidget);
    expect(find.text('Couldn’t count your finished tasks.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long history at the smallest window: no overflow', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (var d = 0; d < 84; d++) {
        for (var n = 0; n < (d * 7) % 13; n++) {
          final id = await repo.create(
            title:
                'A rather long task name that would never fit anywhere $d-$n',
            environment: n.isEven
                ? LifeEnvironment.work
                : LifeEnvironment.personal,
          );
          await repo.update(
            id,
            TasksCompanion(
              status: const Value(TaskStatus.completed),
              completedAt: Value(DateTime(2026, 3, 18 - d, 9, n)),
            ),
          );
        }
      }
    });
    await open(tester);
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
    ]) {
      await tester.sendKeyEvent(key);
      await settleApp(tester);
      expect(find.byKey(const Key('analytics-per-day-chart')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a wide window: wide bars and their labels lay out', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 18, 8));
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1920, 1080),
      location: '/analytics',
      overrides: [nowProvider.overrideWithValue(_now)],
    );
    expect(find.byKey(const Key('analytics-per-day-chart')), findsOneWidget);
    expect(find.text('Wed'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+8 opens Analytics', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: _small,
      overrides: [nowProvider.overrideWithValue(_now)],
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('analytics-per-day')), findsOneWidget);
  });
}
