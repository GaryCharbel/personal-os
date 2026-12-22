import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/archive/application/archive.dart';
import 'package:personal_os/features/archive/presentation/archive_screen.dart';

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

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/archive',
    size: size ?? const Size(1440, 900),
    overrides: [nowProvider.overrideWithValue(now)],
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
    expect(
      find.text('its project “Website relaunch” is deleted too'),
      findsOneWidget,
    );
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

  testWidgets('Ctrl+8 opens the Archive', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    expect(find.byType(ArchiveScreen), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byType(ArchiveScreen), findsOneWidget);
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
