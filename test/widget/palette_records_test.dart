import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/search_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/palette/presentation/command_palette.dart';
import 'package:personal_os/features/tasks/application/task_list.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Counts the searches and can hold them back or make them fail.
class _FakeSearch extends SearchRepository {
  _FakeSearch(super.db);

  final asked = <String>[];
  Completer<void>? hold;
  bool fail = false;

  /// Titles left out of what is found.
  Set<String> hidden = {};

  @override
  Future<List<TaskHit>> findTasks(
    String query, {
    LifeEnvironment? environment,
    int limit = SearchRepository.defaultLimit,
  }) async {
    asked.add(query);
    await hold?.future;
    if (fail) throw StateError('the database is locked');
    return [
      for (final h in await super.findTasks(
        query,
        environment: environment,
        limit: limit,
      ))
        if (!hidden.contains(h.task.title)) h,
    ];
  }
}

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_palette_records');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final field = find.byKey(const Key('palette-field'));

  /// The clock the dates on the rows are read against.
  final now = DateTime(2026, 12, 22, 10);

  /// The app at [location], its clock at [now].
  Future<void> start(
    WidgetTester tester, {
    String? location,
    AppSettings settings = const AppSettings(),
    Size size = const Size(1440, 900),
    List<Override> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: location,
    settings: settings,
    size: size,
    overrides: [nowProvider.overrideWithValue(now), ...overrides],
  );
  Finder row(String id) => find.byKey(ValueKey('palette-item-$id'));
  Finder group(String kind) => find.byKey(ValueKey('palette-group-$kind'));

  /// Made-up records on both sides; their ids by name.
  Future<Map<String, String>> seed(WidgetTester tester) async {
    final ids = <String, String>{};
    await tester.runAsync(() async {
      final activity = ActivityRepository(db);
      final projects = ProjectRepository(db, activity);
      final tasks = TaskRepository(db, activity);
      ids['project'] = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
        deadline: DateTime(2027, 4, 2),
      );
      ids['task'] = await tasks.create(
        title: 'Relaunch checklist',
        environment: LifeEnvironment.work,
        projectId: ids['project'],
      );
      ids['note'] = await NoteRepository(db, activity).create(
        title: 'Relaunch retro',
        body: 'What went well\n- the new menu',
        environment: LifeEnvironment.work,
      );
      ids['habit'] = await HabitRepository(
        db,
      ).create(name: 'Relaunch review', environment: LifeEnvironment.work);
      ids['personal'] = await tasks.create(
        title: 'Relaunch the garden plan',
        environment: LifeEnvironment.personal,
      );
      // Of equal matches the latest changed comes first: fixed times, so
      // the work task is listed first whatever second it was made in.
      for (final (key, day) in [('task', 2), ('personal', 1)]) {
        await (db.update(db.tasks)..where((t) => t.id.equals(ids[key]!))).write(
          TasksCompanion(updatedAt: Value(DateTime.utc(2026, 2, day))),
        );
      }
    });
    return ids;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
  }

  Future<void> typeAndWait(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
    await tester.pump(CommandPalette.searchDelay);
    await settleApp(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  bool isSelected(String id) => find
      .descendant(
        of: row(id),
        matching: find.byKey(const Key('palette-selected-mark')),
      )
      .evaluate()
      .isNotEmpty;

  String location(WidgetTester tester) => GoRouter.of(
    tester.element(find.byType(AppShell)),
  ).routerDelegate.currentConfiguration.uri.toString();

  double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

  testWidgets('typing finds tasks, projects, notes and habits, each kind '
      'under its heading after the pages, with its side and context', (
    tester,
  ) async {
    final ids = await seed(tester);
    await start(tester, location: '/tasks');
    await open(tester);
    // Nothing but pages, and no headings, before anything is typed.
    expect(group('task'), findsNothing);
    await typeAndWait(tester, 'relaunch');
    for (final kind in ['task', 'project', 'note', 'habit']) {
      expect(group(kind), findsOneWidget, reason: kind);
      expect(row('$kind:${ids[kind]}'), findsOneWidget, reason: kind);
    }
    expect(group('section'), findsNothing, reason: 'no page matches');
    // Grouped in order: tasks, projects, notes, habits.
    expect(top(tester, group('task')), lessThan(top(tester, group('project'))));
    expect(top(tester, group('project')), lessThan(top(tester, group('note'))));
    expect(top(tester, group('note')), lessThan(top(tester, group('habit'))));
    // Kind, side and a line of context on each row.
    final task = row('task:${ids['task']}');
    for (final text in ['Task', 'Work', 'Website relaunch']) {
      expect(
        find.descendant(of: task, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    expect(
      find.descendant(
        of: row('project:${ids['project']}'),
        matching: find.text('Active · Due 2 Apr 2027'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('note:${ids['note']}'),
        matching: find.text('What went well'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('habit:${ids['habit']}'),
        matching: find.text('Every day'),
      ),
      findsOneWidget,
    );
    // Both sides by default: the personal task is there too.
    expect(row('task:${ids['personal']}'), findsOneWidget);

    // A page that matches comes first, under its own heading.
    await typeAndWait(tester, 'tasks');
    expect(group('section'), findsOneWidget);
    expect(isSelected('section:tasks'), isTrue);
  });

  testWidgets('the arrows move through the groups, skipping the headings; '
      'Enter opens a task\'s details on Tasks', (tester) async {
    final ids = await seed(tester);
    await start(tester, location: '/overview');
    await open(tester);
    await typeAndWait(tester, 'relaunch');
    // Two tasks (equal matches go by name), then the project, note and
    // habit; the headings are skipped.
    final order = [
      'task:${ids['task']}',
      'task:${ids['personal']}',
      'project:${ids['project']}',
      'note:${ids['note']}',
      'habit:${ids['habit']}',
    ];
    expect(isSelected(order.first), isTrue);
    for (final id in order.skip(1)) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(isSelected(id), isTrue, reason: id);
    }
    // Down from the last wraps to the first, Up back to the last.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(isSelected(order.first), isTrue);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(isSelected(order.last), isTrue);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(field, findsNothing);
    expect(location(tester), '/tasks');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    expect(container.read(selectedTaskProvider), ids['task']);
    expect(find.byType(TaskDetailPanel), findsOneWidget);
  });

  testWidgets('Enter opens a project\'s dashboard, a habit\'s page and a '
      'note to read', (tester) async {
    final ids = await seed(tester);
    await start(tester, location: '/tasks');

    Future<void> pick(String id) async {
      await open(tester);
      await typeAndWait(tester, 'relaunch');
      while (!isSelected(id)) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      await press(tester, LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(field, findsNothing);
    }

    await pick('project:${ids['project']}');
    expect(location(tester), '/projects?id=${ids['project']}');

    await pick('habit:${ids['habit']}');
    expect(location(tester), '/habits?id=${ids['habit']}');
    expect(find.byKey(const Key('habit-details')), findsOneWidget);

    await pick('note:${ids['note']}');
    expect(location(tester), '/notes');
    expect(find.byKey(const Key('note-reading')), findsOneWidget);
  });

  testWidgets('follows the Work/Personal toggle', (tester) async {
    final ids = await seed(tester);
    await start(
      tester,
      location: '/tasks',
      settings: const AppSettings(
        defaultEnvironment: EnvironmentFilter.personal,
      ),
    );
    await open(tester);
    await typeAndWait(tester, 'relaunch');
    expect(row('task:${ids['personal']}'), findsOneWidget);
    for (final kind in ['task', 'project', 'note', 'habit']) {
      expect(row('$kind:${ids[kind]}'), findsNothing, reason: kind);
    }
    expect(
      find.descendant(
        of: row('task:${ids['personal']}'),
        matching: find.text('Personal'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('searches once typing pauses, never for an empty box; shows '
      'that it is searching', (tester) async {
    await seed(tester);
    final search = _FakeSearch(db)..hold = Completer<void>();
    await start(
      tester,
      location: '/tasks',
      overrides: [searchRepositoryProvider.overrideWithValue(search)],
    );
    await open(tester);
    expect(search.asked, isEmpty, reason: 'nothing typed');
    for (final text in ['r', 're', 'rel']) {
      await tester.enterText(field, text);
      await tester.pump();
    }
    expect(search.asked, isEmpty, reason: 'still typing');
    // Pages show at once; the rest is on its way.
    expect(find.byKey(const Key('palette-searching')), findsOneWidget);
    await tester.pump(CommandPalette.searchDelay);
    await tester.pump();
    expect(search.asked, ['rel']);
    expect(find.byKey(const Key('palette-searching')), findsOneWidget);
    search.hold!.complete();
    await settleApp(tester);
    expect(find.byKey(const Key('palette-searching')), findsNothing);
    expect(find.byKey(const ValueKey('palette-group-task')), findsOneWidget);

    // Emptied: no search, and no records shown.
    await tester.enterText(field, '');
    await tester.pump();
    await tester.pump(CommandPalette.searchDelay);
    await settleApp(tester);
    expect(search.asked, ['rel']);
    expect(find.byKey(const ValueKey('palette-group-task')), findsNothing);
  });

  testWidgets('a failed search says so and what to do; pages still work', (
    tester,
  ) async {
    await seed(tester);
    final search = _FakeSearch(db)..fail = true;
    await start(
      tester,
      location: '/overview',
      overrides: [searchRepositoryProvider.overrideWithValue(search)],
    );
    await open(tester);
    await typeAndWait(tester, 'tasks');
    expect(find.byKey(const Key('palette-search-failed')), findsOneWidget);
    expect(
      find.text('Couldn’t search tasks, projects, notes and habits'),
      findsOneWidget,
    );
    expect(isSelected('section:tasks'), isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(location(tester), '/tasks');
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('many results with long names fit the smallest window, the '
        'last reachable from the keyboard (text x$scale)', (tester) async {
      const long =
          'Relaunch the website for the spring campaign with a name far '
          'longer than the palette can show';
      final habits = <String>[];
      await tester.runAsync(() async {
        final activity = ActivityRepository(db);
        final p = await ProjectRepository(
          db,
          activity,
        ).create(name: '$long, the project', environment: LifeEnvironment.work);
        for (var i = 0; i < 8; i++) {
          await TaskRepository(db, activity).create(
            title: '$long $i',
            environment: LifeEnvironment.work,
            projectId: p,
            dueAt: DateTime(2027, 1, 1 + i),
          );
          await NoteRepository(db, activity).create(
            title: '$long $i',
            body: long,
            environment: LifeEnvironment.personal,
          );
          habits.add(
            await HabitRepository(db).create(
              name: 'Relaunch habit $i with a long name to see it shorten',
              environment: LifeEnvironment.personal,
            ),
          );
        }
        // The palette lists the most recently changed first. Give each habit
        // its own time: created in a loop they share a second on a fast
        // machine and straddle two on a slow one, which changed the order.
        for (var i = 0; i < habits.length; i++) {
          await (db.update(
            db.habits,
          )..where((h) => h.id.equals(habits[i]))).write(
            HabitsCompanion(updatedAt: Value(DateTime(2026, 1, 1, i))),
          );
        }
      });
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, location: '/overview', size: const Size(1100, 700));
      // The page behind may not fit very large text; only the palette is
      // checked here.
      tester.takeException();
      await open(tester);
      await typeAndWait(tester, 'relaunch');
      expect(tester.takeException(), isNull);
      // Up wraps to the last row: the fifth most recent habit (five of a
      // kind at most), scrolled into view.
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(isSelected('habit:${habits[3]}'), isTrue);
      expect(row('habit:${habits[3]}').hitTestable(), findsOneWidget);
      expect(row('habit:${habits[2]}'), findsNothing);
      expect(tester.takeException(), isNull);
      // And back down to the first, at the top again.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester.getRect(group('task')).top,
        greaterThanOrEqualTo(
          tester.getRect(find.byKey(const Key('palette-results'))).top,
        ),
        reason: 'the first heading is scrolled back into view',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Enter opens the row that is highlighted, even after new '
      'results move it', (tester) async {
    final ids = await seed(tester);
    await tester.runAsync(() async {
      final id = await TaskRepository(
        db,
        ActivityRepository(db),
      ).create(title: 'Relaunch aardvark', environment: LifeEnvironment.work);
      // The newest: it will be listed first among the tasks.
      await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(updatedAt: Value(DateTime.utc(2026, 3, 1))),
      );
    });
    final search = _FakeSearch(db)..hidden = {'Relaunch aardvark'};
    await start(
      tester,
      location: '/overview',
      overrides: [searchRepositoryProvider.overrideWithValue(search)],
    );
    await open(tester);
    await typeAndWait(tester, 'relaunc');
    // One more letter: the last finds are shown again at once, and the
    // keyboard picks the second task before the new search is back.
    await tester.enterText(field, 'relaunch');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(isSelected('task:${ids['personal']}'), isTrue);
    // The new search finds one more task, listed above it.
    search.hidden = {};
    await tester.pump(CommandPalette.searchDelay);
    await settleApp(tester);
    expect(find.text('Relaunch aardvark'), findsOneWidget);
    expect(isSelected('task:${ids['personal']}'), isTrue, reason: 'kept');
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    expect(container.read(selectedTaskProvider), ids['personal']);
  });
}
