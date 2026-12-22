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
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/habits/application/habits.dart';
import 'package:personal_os/features/projects/application/projects.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// A fixed Wednesday morning: nothing depends on the real date. The 7 days
/// are Thursday 12 to Wednesday 18 March.
final _now = DateTime(2026, 3, 18, 10);
final _today = DateTime(2026, 3, 18);
const _small = Size(1100, 700);

void main() {
  late AppDatabase db;
  late Directory tmp;
  late HabitRepository habits;
  late ProjectRepository projects;
  late TaskRepository tasks;

  setUp(() async {
    db = newTestDatabase();
    habits = HabitRepository(db);
    projects = ProjectRepository(db, ActivityRepository(db));
    tasks = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_analytics_cards_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// A habit added on [added], done on [days] (of March 2026).
  Future<String> habit(
    WidgetTester tester,
    String name, {
    List<int> days = const [],
    DateTime? added,
    DateTime? archived,
    LifeEnvironment env = LifeEnvironment.personal,
    HabitSchedule schedule = HabitSchedule.daily,
  }) async => (await tester.runAsync(() async {
    final id = await habits.create(
      name: name,
      environment: env,
      schedule: schedule,
    );
    for (final d in days) {
      await habits.setDone(id, DateTime(2026, 3, d), true, today: _today);
    }
    await habits.update(
      id,
      HabitsCompanion(
        createdAt: Value(added ?? DateTime(2025, 6, 1)),
        archivedAt: Value(archived),
      ),
    );
    return id;
  }))!;

  /// An active project with [done] finished tasks (on [finishedOn]) and
  /// [open] open ones.
  Future<void> project(
    WidgetTester tester,
    String name, {
    int done = 0,
    int open = 0,
    DateTime? finishedOn,
    ProjectStatus status = ProjectStatus.active,
    LifeEnvironment env = LifeEnvironment.work,
  }) => tester.runAsync(() async {
    final id = await projects.create(
      name: name,
      environment: env,
      status: status,
    );
    for (var i = 0; i < done + open; i++) {
      final t = await tasks.create(
        title: '$name task $i',
        environment: env,
        projectId: id,
      );
      if (i < done) {
        await tasks.update(
          t,
          TasksCompanion(
            status: const Value(TaskStatus.completed),
            completedAt: Value(finishedOn ?? DateTime(2026, 1, 5, 9)),
          ),
        );
      }
    }
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    List<Override> overrides = const [],
    Size size = _small,
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    settings: settings,
    location: '/analytics',
    overrides: [nowProvider.overrideWithValue(_now), ...overrides],
  );

  String texts(WidgetTester tester, String key) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
      )
      .map((t) => t.data)
      .join(' | ');

  List<MeterRow> rows(WidgetTester tester, String key) =>
      tester.widget<MeterList>(find.byKey(Key(key))).rows;

  testWidgets('habits over the period, best first, with their average', (
    tester,
  ) async {
    await habit(tester, 'Read', days: [12, 13, 14, 15, 16, 17, 18]);
    await habit(tester, 'Walk', days: [12, 14, 16]);
    // Added on Monday: done that day, missed Tuesday, today still open.
    await habit(tester, 'Stretch', days: [16], added: DateTime(2026, 3, 16));
    await open(tester);

    final list = rows(tester, 'analytics-habits-list');
    expect([for (final r in list) r.label], ['Read', 'Walk', 'Stretch']);
    expect([for (final r in list) r.value], ['100%', '50%', '50%']);
    expect(
      [for (final r in list) r.detail],
      ['7 of 7 days', '3 of 6 days', '1 of 2 days'],
    );
    expect(
      list[1].tooltip,
      'Walk: 3 of 6 scheduled days done in the last 7 days (50%)',
    );
    // (100 + 50 + 50) / 3.
    expect(texts(tester, 'analytics-habits-overall'), contains('67%'));
    expect(texts(tester, 'analytics-habits-overall'), contains('3 habits'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the period switch drives the habits and the projects', (
    tester,
  ) async {
    // Every day from 1 March: 7 of 7 in a week, 18 of 30 in a month.
    await habit(tester, 'Read', days: [for (var d = 1; d <= 18; d++) d]);
    await project(
      tester,
      'Website relaunch',
      done: 2,
      open: 1,
      finishedOn: DateTime(2026, 3, 1, 9),
    );
    await open(tester);
    expect(rows(tester, 'analytics-habits-list').single.detail, '7 of 7 days');
    // Finished on 1 March: not in the last 7 days.
    expect(rows(tester, 'analytics-projects-list').single.tag, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await settleApp(tester);
    expect(
      rows(tester, 'analytics-habits-list').single.detail,
      '18 of 30 days',
    );
    final relaunch = rows(tester, 'analytics-projects-list').single;
    expect((relaunch.detail, relaunch.tag), ('67%', '+2 in 30 days'));
    expect(texts(tester, 'analytics-projects-overall'), contains('2 of 3'));
  });

  testWidgets('archived habits count up to the day they were archived', (
    tester,
  ) async {
    await habit(
      tester,
      'Journal',
      days: [12, 13],
      archived: DateTime(2026, 3, 14, 20),
    );
    // Archived before the 7 days: not there.
    await habit(
      tester,
      'Old habit',
      days: [1, 2],
      archived: DateTime(2026, 3, 3, 20),
    );
    await open(tester);
    final row = rows(tester, 'analytics-habits-list').single;
    expect(
      (row.label, row.detail, row.tag),
      ('Journal', '2 of 2 days', 'Archived'),
    );
  });

  testWidgets('projects: active only, most open tasks first, capped', (
    tester,
  ) async {
    for (var i = 0; i < 8; i++) {
      await project(tester, 'Project $i', done: i, open: 8 - i);
    }
    await project(tester, 'Someday', open: 20, status: ProjectStatus.planning);
    await open(tester);
    final list = rows(tester, 'analytics-projects-list');
    expect(
      [for (final r in list) r.label],
      [for (var i = 0; i < 6; i++) 'Project $i'],
    );
    expect(list[1].value, '1 of 8');
    expect(
      list[1].tooltip,
      'Project 1: 1 of 8 tasks done (13%), 7 open; 0 finished in the last '
      '7 days',
    );
    expect(
      texts(tester, 'analytics-projects-more'),
      '+2 more active projects: 13 of 16 tasks done',
    );
    expect(
      texts(tester, 'analytics-projects-overall'),
      contains('8 active projects'),
    );
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await habit(tester, 'Read', days: [18]);
    await habit(tester, 'Review the inbox', env: LifeEnvironment.work);
    await project(tester, 'Website relaunch', open: 2);
    await project(tester, 'Garden', open: 1, env: LifeEnvironment.personal);
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(
      [for (final r in rows(tester, 'analytics-habits-list')) r.label],
      ['Review the inbox'],
    );
    expect(
      [for (final r in rows(tester, 'analytics-projects-list')) r.label],
      ['Website relaunch'],
    );
  });

  testWidgets('empty: both cards say so and lead to their pages', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('No habits yet'), findsOneWidget);
    expect(find.text('No active projects'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('analytics-open-habits')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('analytics-open-habits')));
    await settleApp(tester);
    expect(find.byKey(const Key('analytics-habits')), findsNothing);
    expect(find.text('Habits'), findsWidgets);
  });

  testWidgets('a habit with nothing to count yet is said so', (tester) async {
    await habit(tester, 'Stretch', added: _today);
    await open(tester);
    expect(find.text('Nothing to count yet'), findsOneWidget);
  });

  testWidgets('read errors are explained in each card, with Try again', (
    tester,
  ) async {
    await open(
      tester,
      overrides: [
        habitDoneDaysProvider.overrideWith(
          (ref) => Stream<Map<String, Set<String>>>.error(
            StateError('database is locked'),
          ),
        ),
        projectProgressProvider.overrideWith(
          (ref) => Stream<Map<String, ProjectProgress>>.error(
            StateError('database is locked'),
          ),
        ),
      ],
    );
    expect(find.byKey(const Key('analytics-habits-error')), findsOneWidget);
    expect(find.text('Couldn’t count your habits.'), findsOneWidget);
    expect(find.byKey(const Key('analytics-projects-error')), findsOneWidget);
    expect(find.text('Try again'), findsNWidgets(2));
    // The rest of the page still works.
    expect(find.byKey(const Key('analytics-per-day')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  bool listFocused() =>
      FocusManager.instance.primaryFocus?.debugLabel == 'MeterList';

  testWidgets('a list is one tab stop; Up, Down, Home and End move', (
    tester,
  ) async {
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        final m = message as Map<dynamic, dynamic>;
        if (m['type'] == 'announce') {
          said.add((m['data'] as Map<dynamic, dynamic>)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );
    await habit(tester, 'Read', days: [12, 13, 14, 15, 16, 17, 18]);
    await habit(tester, 'Walk', days: [12]);
    await habit(tester, 'Swim');
    await open(tester);
    for (var n = 0; n < 60 && !listFocused(); n++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(listFocused(), isTrue);
    expect(find.byKey(const Key('meter-list-cursor')), findsOneWidget);
    expect(said.last, startsWith('Read: 7 of 7'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(said.last, startsWith('Walk: 1 of 6'));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(said.last, startsWith('Swim: 0 of 6'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // stays put
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(said.last, startsWith('Read'));
    // The period keys still work from the list.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await settleApp(tester);
    expect(listFocused(), isTrue);
    // One stop: the next Tab leaves it.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(listFocused(), isFalse);
    expect(find.byKey(const Key('meter-list-cursor')), findsNothing);
  });

  testWidgets('long names, many items, large text, smallest window', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (var i = 0; i < 9; i++) {
      await habit(
        tester,
        'A habit with a rather long name that never fits anywhere $i',
        days: [for (var d = 12; d <= 18 - i % 7; d++) d],
      );
      await project(
        tester,
        'A project with a rather long name that never fits anywhere $i',
        done: i * 3,
        open: 40 - i,
        finishedOn: DateTime(2026, 3, 17, 9),
      );
    }
    await open(tester);
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
    ]) {
      await tester.sendKeyEvent(key);
      await settleApp(tester);
      // (below the chart: scrolled to)
      await tester.scrollUntilVisible(
        find.byKey(const Key('analytics-projects-list')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const Key('analytics-body')),
          matching: find.byType(Scrollable),
        ),
      );
      await settleApp(tester);
      expect(find.byKey(const Key('analytics-habits-list')), findsOneWidget);
      expect(find.byKey(const Key('analytics-projects-list')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
