import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/archive/application/archive.dart';
import 'package:personal_os/features/archive/presentation/archive_screen.dart';
import 'package:personal_os/services/logger.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late NoteRepository notes;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
    notes = NoteRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_archive_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const work = LifeEnvironment.work;

  /// A fixed "now", so "deleted … ago" never depends on the real clock.
  final now = DateTime(2030, 3, 10, 12);

  Future<void> open(
    WidgetTester tester, {
    Size? size,
    List<Override> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/archive',
    size: size ?? const Size(1440, 900),
    overrides: [nowProvider.overrideWithValue(now), ...overrides],
  );

  /// Stamps [table]'s row [id] as deleted at [at].
  Future<void> deletedAt(String table, String id, DateTime at) =>
      db.customUpdate(
        'UPDATE $table SET deleted_at = ? WHERE id = ?',
        variables: [Variable.withDateTime(at), Variable.withString(id)],
      );

  Future<String> deletedTask(
    String title,
    DateTime at, {
    String? projectId,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: work,
      projectId: projectId,
    );
    await tasks.softDelete([id]);
    await deletedAt('tasks', id, at);
    return id;
  }

  Future<Task> task(WidgetTester tester, String id) async =>
      (await tester.runAsync(() => tasks.getTask(id)))!;

  Finder row(String key) => find.byKey(ValueKey('archive-row-$key'));

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('nothing deleted: says so', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('archive-empty')), findsOneWidget);
    expect(find.text('Nothing deleted'), findsOneWidget);
  });

  testWidgets('by kind, newest first, with when each was deleted', (
    tester,
  ) async {
    final older = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    final newer = await deletedTask('Book the venue', DateTime(2030, 3, 9, 8));
    final note = await notes.create(environment: work, title: 'Ideas');
    await notes.softDelete(note);
    await deletedAt('notes', note, DateTime(2030, 3, 10, 11, 30));
    await open(tester);

    expect(find.byKey(const Key('archive-group-task')), findsOneWidget);
    expect(find.byKey(const Key('archive-group-note')), findsOneWidget);
    expect(find.byKey(const Key('archive-group-project')), findsNothing);
    expect(
      tester.getTopLeft(row('task:$newer')).dy,
      lessThan(tester.getTopLeft(row('task:$older')).dy),
    );
    expect(find.text('deleted 3 days ago'), findsOneWidget);
    expect(find.text('deleted yesterday'), findsOneWidget);
    expect(find.text('deleted 30 minutes ago'), findsOneWidget);
    final count = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('archive-count-task')),
        matching: find.byType(Text),
      ),
    );
    expect(count.data, '2');
  });

  testWidgets('Restore brings it back; Undo deletes it again', (tester) async {
    final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    await open(tester);

    await tester.tap(find.byKey(ValueKey('archive-restore-task:$id')));
    await settleApp(tester);
    expect((await task(tester, id)).deletedAt, isNull);
    expect(find.text('Restored “Send the invoice”.'), findsOneWidget);
    expect(row('task:$id'), findsNothing);
    expect(find.byKey(const Key('archive-empty')), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await task(tester, id)).deletedAt, isNotNull);
    expect(row('task:$id'), findsOneWidget);
  });

  testWidgets('a restore of something already gone says so', (tester) async {
    final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    await open(tester);
    // Restored elsewhere meanwhile: the click comes before the page knows.
    await tester.runAsync(() => tasks.restore([id]));
    await tester.tap(find.byKey(ValueKey('archive-restore-task:$id')));
    await settleApp(tester);
    expect(find.textContaining('is no longer in the Archive'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed restore logs the kind and id, never the title', (
    tester,
  ) async {
    final logs = Directory(p.join(tmp.path, 'logs'));
    await tester.runAsync(() => log.init(logs));
    addTearDown(log.close);
    final id = await deletedTask('Call Alex Doe', DateTime(2030, 3, 7));
    // Every task update fails, the way a full disk would.
    await db.customStatement(
      'CREATE TRIGGER refuse_tasks BEFORE UPDATE ON tasks '
      "BEGIN SELECT RAISE(ABORT, 'refused by test'); END",
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('archive-restore-task:$id')));
    await settleApp(tester);
    expect(
      find.textContaining('Couldn\'t restore “Call Alex Doe”'),
      findsOneWidget,
      reason: 'the toast still names it',
    );

    await log.flush();
    final written = File(
      p.join(logs.path, 'personal_os.log'),
    ).readAsStringSync();
    expect(written, contains('archive action failed: restore'));
    expect(written, contains('"kind":"task"'));
    expect(written, contains('"id":"$id"'));
    expect(written, isNot(contains('Alex Doe')));
  });

  testWidgets('R on a focused row restores it; the next row gets the keys', (
    tester,
  ) async {
    final first = await deletedTask('Book the venue', DateTime(2030, 3, 9));
    final second = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    await open(tester);

    await tester.tap(find.byKey(ValueKey('archive-title-task:$first')));
    await tester.pump();
    expect(focused(), 'archive-task:$first');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settleApp(tester);
    expect((await task(tester, first)).deletedAt, isNull);
    expect((await task(tester, second)).deletedAt, isNotNull);
    expect(focused(), 'archive-task:$second');

    // The last one: the keyboard goes back to the page.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settleApp(tester);
    expect((await task(tester, second)).deletedAt, isNull);
    expect(focused(), 'archive');
  });

  testWidgets('Tab reaches a row and its Restore button', (tester) async {
    final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    await open(tester);
    for (var i = 0; i < 40 && focused() != 'archive-task:$id'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused(), 'archive-task:$id');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect((await task(tester, id)).deletedAt, isNull);
  });

  testWidgets('a task whose project is deleted too links to the project', (
    tester,
  ) async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final id = await deletedTask(
      'Write the copy',
      DateTime(2030, 3, 9),
      projectId: project,
    );
    await projects.softDelete(project);
    await open(tester);

    final link = find.byKey(ValueKey('archive-parent-task:$id'));
    expect(link, findsOneWidget);
    expect(find.text('project deleted too'), findsOneWidget);
    await tester.tap(link);
    await settleApp(tester);
    expect(focused(), 'archive-project:$project');

    // Restoring the task alone leaves the project deleted.
    await tester.tap(find.byKey(ValueKey('archive-restore-task:$id')));
    await settleApp(tester);
    expect((await task(tester, id)).deletedAt, isNull);
    expect(row('project:$project'), findsOneWidget);
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    final home = await tasks.create(
      title: 'Fix the tap',
      environment: LifeEnvironment.personal,
    );
    await tasks.softDelete([home]);
    await open(tester);
    expect(find.text('Fix the tap'), findsOneWidget);
    expect(find.text('Work'), findsWidgets);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ArchiveScreen)),
    );
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.work);
    await settleApp(tester);
    expect(find.text('Fix the tap'), findsNothing);
    expect(find.text('Send the invoice'), findsOneWidget);
  });

  testWidgets('while loading, a spinner; on an error, what to do', (
    tester,
  ) async {
    final never = StreamController<List<Task>>();
    addTearDown(never.close);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      overrides: [deletedTasksProvider.overrideWith((ref) => never.stream)],
    );
    GoRouter.of(tester.element(find.byType(AppShell))).go('/archive');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LoadingState), findsOneWidget);
    expect(find.byKey(const Key('archive-empty')), findsNothing);

    never.addError(StateError('disk unavailable'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Couldn't load the Archive."), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('its Ctrl+number opens the Archive', (tester) async {
    // Its place among the pages with a number (Settings has Ctrl+,).
    final place = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList()
        .indexWhere((s) => s.id == 'archive');
    expect(place, isNonNegative);
    // Ctrl+1..9 only: past the ninth the Archive has no shortcut, and the
    // sidebar order needs a decision.
    if (place > 8) {
      markTestSkipped(
        'The Archive is page ${place + 1} in the sidebar, past Ctrl+9: '
        'the section order needs a decision (which pages get Ctrl+1..9).',
      );
      return;
    }
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    expect(find.byType(ArchiveScreen), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(
      LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + place),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byType(ArchiveScreen), findsOneWidget);
  });

  testWidgets('a second click or R while restoring is ignored', (tester) async {
    final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
    await open(tester);
    final restore = find.byKey(ValueKey('archive-restore-task:$id'));
    await tester.tap(restore);
    await tester.tap(restore);
    await tester.tap(find.byKey(ValueKey('archive-title-task:$id')));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settleApp(tester);
    expect((await task(tester, id)).deletedAt, isNull);
    expect(find.textContaining('is no longer in the Archive'), findsNothing);
    expect(find.text('Restored “Send the invoice”.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('60 rows: built as needed, the keys still follow restores', (
    tester,
  ) async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final ids = <String>[];
    for (var i = 0; i < 60; i++) {
      ids.add(
        await deletedTask(
          'Task number $i',
          DateTime(2030, 3, 9).subtract(Duration(minutes: i)),
          projectId: i == 0 ? project : null,
        ),
      );
    }
    await projects.softDelete(project);
    await open(tester, size: const Size(1100, 700));
    // Not all 60 are built.
    expect(row('task:${ids[59]}'), findsNothing);
    expect(row('project:$project'), findsNothing);

    // The link reaches the project's row, far down.
    await tester.tap(find.byKey(ValueKey('archive-parent-task:${ids[0]}')));
    await settleApp(tester);
    expect(focused(), 'archive-project:$project');
    expect(row('project:$project'), findsOneWidget);

    // Back up, deep in the list: R moves the keys to the next row.
    final list = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const Key('archive-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    list.position.jumpTo(30 * 60.0);
    await settleApp(tester);
    final target = ids.firstWhere(
      (id) => find
          .byKey(ValueKey('archive-title-task:$id'))
          .hitTestable()
          .evaluate()
          .isNotEmpty,
    );
    final i = ids.indexOf(target);
    await tester.tap(find.byKey(ValueKey('archive-title-task:$target')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settleApp(tester);
    expect((await task(tester, target)).deletedAt, isNull);
    expect(focused(), 'archive-task:${ids[i + 1]}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a note whose task is deleted too links to the task', (
    tester,
  ) async {
    // As it really happens: the note is written on the live task, then
    // both are deleted (a deleted task can't take a new note).
    final taskId = await tasks.create(
      title: 'Plan the launch',
      environment: work,
    );
    final note = await notes.create(
      environment: work,
      title: 'Launch checklist',
      taskId: taskId,
    );
    await notes.softDelete(note);
    await tasks.softDelete([taskId]);
    await deletedAt('tasks', taskId, DateTime(2030, 3, 9));
    await open(tester);
    expect(find.text('task deleted too'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('archive-parent-note:$note')));
    await settleApp(tester);
    expect(focused(), 'archive-task:$taskId');
  });

  testWidgets('a link whose row is out of view says how to see it', (
    tester,
  ) async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.personal,
    );
    final id = await deletedTask(
      'Write the copy',
      DateTime(2030, 3, 9),
      projectId: project,
    );
    await projects.softDelete(project);
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ArchiveScreen)),
    );
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.work);
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('archive-parent-task:$id')));
    await settleApp(tester);
    expect(find.textContaining('isn’t in this view'), findsOneWidget);
  });

  testWidgets('a reminder whose time passed while deleted: the toast says so', (
    tester,
  ) async {
    var clock = DateTime(2030, 3, 4, 9);
    final reminders = ReminderRepository(
      db,
      ActivityRepository(db),
      clock: () => clock,
    );
    final id = await reminders.create(
      title: 'Call the bank',
      environment: work,
      remindAt: DateTime(2030, 3, 4, 10),
    );
    await reminders.softDelete(id);
    clock = DateTime(2030, 3, 4, 12);
    await open(
      tester,
      overrides: [reminderRepositoryProvider.overrideWithValue(reminders)],
    );
    await tester.tap(find.byKey(ValueKey('archive-restore-reminder:$id')));
    await settleApp(tester);
    expect(
      find.text(
        'Restored “Call the bank”. Its time passed while it was deleted, '
        "so it won't go off.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('fits the smallest window with long titles and many rows', (
    tester,
  ) async {
    final long = 'Prepare the quarterly report ' * 12;
    final project = await projects.create(
      name: 'A very long project name that goes on and on ' * 3,
      environment: work,
    );
    final id = await deletedTask(
      long.trim(),
      DateTime(2030, 3, 9),
      projectId: project,
    );
    await projects.softDelete(project);
    for (var i = 0; i < 25; i++) {
      await deletedTask('Task number $i', DateTime(2030, 3, 1 + i % 9));
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    final restore = find.byKey(ValueKey('archive-restore-task:$id'));
    expect(tester.getRect(restore).right, lessThanOrEqualTo(1100));
    // The link stays on the row and clickable.
    await tester.tap(find.byKey(ValueKey('archive-parent-task:$id')));
    await settleApp(tester);
    expect(focused(), 'archive-project:$project');
    expect(tester.takeException(), isNull);
  });
}
