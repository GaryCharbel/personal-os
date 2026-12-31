import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/rendering.dart' show RenderParagraph;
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
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';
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
  late HabitRepository habits;
  late InboxRepository inbox;
  late FinanceRepository finance;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
    notes = NoteRepository(db, activity);
    habits = HabitRepository(db);
    inbox = InboxRepository(db);
    finance = FinanceRepository(db);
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
    expect(
      find.text(
        'Deleted tasks, projects, events, reminders, notes, habits, Inbox '
        'items and Finance entries land here, ready to restore.',
      ),
      findsOneWidget,
    );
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

  group('delete forever', () {
    Finder purgeButton(String key) =>
        find.byKey(ValueKey('archive-purge-$key'));
    final dialog = find.byKey(const Key('archive-purge-dialog'));
    final confirm = find.byKey(const Key('archive-purge-confirm'));
    final cancel = find.byKey(const Key('archive-purge-cancel'));

    /// Whether the keyboard is on [target] or inside it.
    bool focusIn(Finder target) {
      final c = FocusManager.instance.primaryFocus?.context;
      if (c == null) return false;
      final want = target.evaluate().single.widget;
      var found = c.widget == want;
      c.visitAncestorElements((e) {
        found = found || e.widget == want;
        return !found;
      });
      return found;
    }

    testWidgets('asks first, saying what goes and that there’s no Undo; '
        'Cancel keeps it', (tester) async {
      final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      await tasks.addSubtask(id, 'Draft');
      await tasks.addSubtask(id, 'Totals');
      await open(tester);

      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      expect(dialog, findsOneWidget);
      expect(find.text('Delete “Send the invoice” forever?'), findsOneWidget);
      expect(find.text('2 subtasks'), findsOneWidget);
      expect(find.textContaining('history entr'), findsOneWidget);
      expect(
        find.text('This can’t be undone: there’s no Undo.'),
        findsOneWidget,
      );
      // Cancel has the keyboard, so Enter can't delete by accident.
      expect(focusIn(cancel), isTrue);

      await tester.tap(cancel);
      await settleApp(tester);
      expect(dialog, findsNothing);
      expect(await task(tester, id), isA<Task>());
      expect(row('task:$id'), findsOneWidget);
    });

    testWidgets('Delete on a row asks; confirmed, it’s gone for good and the '
        'next row gets the keys', (tester) async {
      final first = await deletedTask('Book the venue', DateTime(2030, 3, 9));
      final second = await deletedTask(
        'Send the invoice',
        DateTime(2030, 3, 7),
      );
      await open(tester);

      await tester.tap(find.byKey(ValueKey('archive-title-task:$first')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(dialog, findsOneWidget);
      await tester.tap(confirm);
      await settleApp(tester);

      expect(await tester.runAsync(() => tasks.getTask(first)), isNull);
      expect(row('task:$first'), findsNothing);
      expect(find.text('Deleted “Book the venue” forever.'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      expect(focused(), 'archive-task:$second');

      // Esc cancels; the keyboard is back on the row.
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(dialog, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(dialog, findsNothing);
      expect(focused(), 'archive-task:$second');
      expect((await task(tester, second)).deletedAt, isNotNull);

      // The last one: the keyboard goes back to the page.
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(focused(), 'archive');
      expect(find.byKey(const Key('archive-empty')), findsOneWidget);
    });

    testWidgets('a project: its tasks, deleted or not, stay without it', (
      tester,
    ) async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final live = await tasks.create(
        title: 'Write the copy',
        environment: work,
        projectId: project,
      );
      final gone = await deletedTask(
        'Pick a font',
        DateTime(2030, 3, 8),
        projectId: project,
      );
      await projects.softDelete(project);
      await open(tester);

      await tester.tap(purgeButton('project:$project'));
      await settleApp(tester);
      expect(
        find.text('1 deleted task stays in the Archive, without a project'),
        findsOneWidget,
      );
      expect(find.text('1 task stays, without a project'), findsOneWidget);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(row('project:$project'), findsNothing);
      // Its deleted task stays, no longer pointing at the project.
      expect(row('task:$gone'), findsOneWidget);
      expect(find.byKey(ValueKey('archive-parent-task:$gone')), findsNothing);
      expect((await task(tester, live)).projectId, isNull);
      expect(find.text('Deleted “Website relaunch” forever.'), findsOneWidget);
    });

    testWidgets('when rows next to it go with it, the keys land on the '
        'nearest row left', (tester) async {
      // Its reminder (deleted too) is the row right after it: both go.
      final t = await tasks.create(title: 'Pay rent', environment: work);
      final reminders = ReminderRepository(db, ActivityRepository(db));
      final r = await reminders.create(
        title: 'Pay rent',
        environment: work,
        remindAt: DateTime(2030, 3, 12, 9),
        taskId: t,
      );
      await reminders.softDelete(r);
      await tasks.softDelete([t]);
      final n = await notes.create(environment: work, title: 'Ideas');
      await notes.softDelete(n);
      await open(tester);
      expect(row('reminder:$r'), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('archive-title-task:$t')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(find.text('1 reminder'), findsOneWidget);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(row('reminder:$r'), findsNothing);
      expect(focused(), 'archive-note:$n');
    });

    testWidgets('changed while the question was open: nothing deleted, says '
        'to look again', (tester) async {
      final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      await open(tester);
      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      await tester.runAsync(() => tasks.addSubtask(id, 'One more'));
      await tester.tap(confirm);
      await settleApp(tester);
      expect(
        find.textContaining('changed while you were deciding'),
        findsOneWidget,
      );
      expect((await task(tester, id)).deletedAt, isNotNull);
      expect(row('task:$id'), findsOneWidget);
    });

    testWidgets('a long title wraps in a dialog of capped width', (
      tester,
    ) async {
      final long = ('Prepare the quarterly report for the board ' * 3).trim();
      final id = await deletedTask(long, DateTime(2030, 3, 9));
      await open(tester, size: const Size(1100, 700));
      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      final title = find.byKey(const Key('archive-purge-title'));
      final card = find
          .descendant(of: dialog, matching: find.byType(Material))
          .first;
      expect(tester.getSize(card).width, lessThan(620));
      expect(tester.getSize(title).width, lessThanOrEqualTo(460));
      expect(
        find.ancestor(of: title, matching: find.byType(Tooltip)),
        findsWidgets,
      );
      final tip = tester.widget<Tooltip>(
        find.ancestor(of: title, matching: find.byType(Tooltip)).first,
      );
      expect(tip.message, long);
      expect(tester.takeException(), isNull);
    });

    testWidgets('already gone elsewhere: says so, nothing asked', (
      tester,
    ) async {
      final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      await open(tester);
      await tester.runAsync(() => tasks.restore([id]));
      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      expect(dialog, findsNothing);
      expect(
        find.textContaining('is no longer in the Archive'),
        findsOneWidget,
      );
      expect((await task(tester, id)).deletedAt, isNull);
    });

    testWidgets('a failure says nothing changed and what to do; the log gets '
        'the kind and id, never the title', (tester) async {
      final logs = Directory(p.join(tmp.path, 'logs'));
      await tester.runAsync(() => log.init(logs));
      addTearDown(log.close);
      final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      await open(
        tester,
        overrides: [
          archivePurgeRepositoryProvider.overrideWithValue(
            _FailingPurge(db, AttachmentRepository(db, () async => tmp)),
          ),
        ],
      );
      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(
        find.textContaining(
          'Couldn\'t delete “Send the invoice” forever: Bad state: disk full. '
          'Nothing was changed.',
        ),
        findsOneWidget,
      );
      expect(row('task:$id'), findsOneWidget);

      await log.flush();
      final written = File(
        p.join(logs.path, 'personal_os.log'),
      ).readAsStringSync();
      expect(written, contains('archive action failed: delete forever'));
      expect(written, contains('"kind":"task"'));
      expect(written, contains('"id":"$id"'));
      expect(written, isNot(contains('invoice')));
    });

    testWidgets('a file that can’t be removed: gone anyway, says where it is', (
      tester,
    ) async {
      final id = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      final store = Directory('${tmp.path}/attachments');
      final locked = AttachmentRepository(
        db,
        () async => store,
        deleteFolder: (d) async => throw FileSystemException('in use', d.path),
      );
      final source = File('${tmp.path}/invoice.pdf')..writeAsStringSync('x');
      // (file work needs real time; the app isn't running yet)
      final folder = (await tester.runAsync(() async {
        final a = await locked.add(EntityType.task, id, source);
        return (await locked.fileOf(a)).parent.path;
      }))!;
      await open(
        tester,
        overrides: [
          archivePurgeRepositoryProvider.overrideWithValue(
            ArchivePurgeRepository(db, locked),
          ),
        ],
      );
      await tester.tap(purgeButton('task:$id'));
      await settleApp(tester);
      expect(find.text('1 attached file, removed from disk'), findsOneWidget);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(row('task:$id'), findsNothing);
      expect(
        find.textContaining('(open in another app?): $folder.'),
        findsOneWidget,
      );
      expect(find.textContaining('delete that folder by hand'), findsOneWidget);
    });

    testWidgets('fits the smallest window, with large text too', (
      tester,
    ) async {
      final long = ('Prepare the quarterly report for the board ' * 8).trim();
      final id = await deletedTask(long, DateTime(2030, 3, 9));
      for (var i = 0; i < 6; i++) {
        await tasks.addSubtask(id, 'Step $i');
      }
      await tasks.addSubtask(id, 'Check', kind: SubtaskKind.checklist);
      for (var i = 0; i < 20; i++) {
        await deletedTask('Task number $i', DateTime(2030, 3, 1 + i % 9));
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'list at $scale');
        final button = purgeButton('task:$id');
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
        await tester.tap(button);
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'dialog at $scale');
        expect(tester.getRect(confirm).bottom, lessThanOrEqualTo(700));
        await tester.tap(cancel);
        await settleApp(tester);
      }
    });
  });

  group('empty the Archive', () {
    final button = find.byKey(const Key('archive-empty-button'));
    final dialog = find.byKey(const Key('archive-empty-dialog'));
    final confirm = find.byKey(const Key('archive-empty-confirm'));
    final cancel = find.byKey(const Key('archive-empty-cancel'));
    final understood = find.byKey(const Key('archive-empty-understood'));

    bool confirmEnabled(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(confirm).onPressed != null;

    /// Pumps until [done] holds (real time passes for the database).
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue);
    }

    /// A Work task with two subtasks, a Work note and a Personal task.
    Future<({String task, String note, String home})> seed() async {
      final task = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      await tasks.addSubtask(task, 'Draft');
      await tasks.addSubtask(task, 'Totals');
      final note = await notes.create(environment: work, title: 'Ideas');
      await notes.softDelete(note);
      final home = await tasks.create(
        title: 'Fix the tap',
        environment: LifeEnvironment.personal,
      );
      await tasks.softDelete([home]);
      return (task: task, note: note, home: home);
    }

    void view(WidgetTester tester, EnvironmentFilter f) =>
        ProviderScope.containerOf(
          tester.element(find.byType(ArchiveScreen)),
        ).read(environmentFilterProvider.notifier).set(f);

    testWidgets('nothing deleted: no Empty button', (tester) async {
      await open(tester);
      expect(button, findsNothing);
    });

    testWidgets('asks with the totals and what goes; needs “I understand”; '
        'Cancel keeps everything', (tester) async {
      final s = await seed();
      await open(tester);
      await tester.tap(button);
      await settleApp(tester);
      expect(dialog, findsOneWidget);
      expect(
        find.text('Delete all 3 items in the Archive forever?'),
        findsOneWidget,
      );
      expect(find.text('2 tasks'), findsOneWidget);
      expect(find.text('1 note'), findsOneWidget);
      expect(find.text('2 subtasks'), findsOneWidget);
      expect(find.textContaining('history entr'), findsOneWidget);
      expect(
        find.text('This can’t be undone: there’s no Undo.'),
        findsOneWidget,
      );
      // Cancel has the keyboard; Delete waits for the tick.
      expect(focused(), isNot('archive-empty-understood'));
      expect(confirmEnabled(tester), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(dialog, findsNothing);
      expect((await task(tester, s.task)).deletedAt, isNotNull);
      expect(row('note:${s.note}'), findsOneWidget);
      expect(focused(), 'archive-empty-button');
    });

    testWidgets('confirmed: everything goes, says so, the page is empty and '
        'has the keys', (tester) async {
      final s = await seed();
      await open(tester);
      await tester.tap(button);
      await settleApp(tester);
      await tester.tap(understood);
      await tester.pump();
      expect(confirmEnabled(tester), isTrue);
      await tester.tap(confirm);
      await settleApp(tester);
      expect(await tester.runAsync(() => tasks.getTask(s.task)), isNull);
      expect(await tester.runAsync(() => tasks.getTask(s.home)), isNull);
      expect(await tester.runAsync(() => notes.getNote(s.note)), isNull);
      expect(
        find.text('Deleted 3 items forever. The Archive is empty.'),
        findsOneWidget,
      );
      expect(find.text('Undo'), findsNothing);
      expect(find.byKey(const Key('archive-empty')), findsOneWidget);
      expect(button, findsNothing);
      expect(focused(), 'archive');
    });

    testWidgets('in the Work view only Work items go, and it says so', (
      tester,
    ) async {
      final s = await seed();
      await open(tester);
      view(tester, EnvironmentFilter.work);
      await settleApp(tester);
      await tester.tap(button);
      await settleApp(tester);
      expect(
        find.text('Delete all 2 Work items in the Archive forever?'),
        findsOneWidget,
      );
      expect(
        find.text('Everything deleted in Personal stays in the Archive'),
        findsOneWidget,
      );
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await settleApp(tester);
      expect(await tester.runAsync(() => tasks.getTask(s.task)), isNull);
      expect((await task(tester, s.home)).deletedAt, isNotNull);
      expect(
        find.text(
          'Deleted 2 Work items forever. Nothing in Work is left in the '
          'Archive.',
        ),
        findsOneWidget,
      );
      // The page says which side is empty.
      expect(find.text('Nothing deleted in Work'), findsOneWidget);
      view(tester, EnvironmentFilter.all);
      await settleApp(tester);
      expect(row('task:${s.home}'), findsOneWidget);
    });

    testWidgets('in the Personal view, a reminder left on the other side '
        '(older data) stays, and the question says so', (tester) async {
      final reminders = ReminderRepository(db, ActivityRepository(db));
      const home = LifeEnvironment.personal;
      final id = await tasks.create(title: 'Fix the tap', environment: home);
      final r = await reminders.create(
        title: 'Fix the tap',
        environment: home,
        remindAt: DateTime(2030, 3, 12, 9),
        taskId: id,
      );
      // The app moves a task's reminders with it now: only older data has
      // one left on the other side.
      await db.customStatement(
        "UPDATE reminders SET environment = 'work' WHERE id = '$r'",
      );
      await reminders.softDelete(r);
      await tasks.softDelete([id]);
      await open(tester);
      view(tester, EnvironmentFilter.personal);
      await settleApp(tester);
      await tester.tap(button);
      await settleApp(tester);
      expect(
        find.text('Delete the Personal item in the Archive forever?'),
        findsOneWidget,
      );
      expect(
        find.text(
          '1 reminder of these tasks from Work stays, without its task',
        ),
        findsOneWidget,
      );
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await settleApp(tester);
      expect(await tester.runAsync(() => tasks.getTask(id)), isNull);
      final kept = (await tester.runAsync(() => reminders.getReminder(r)))!;
      expect(kept.deletedAt, isNotNull);
      expect(kept.taskId, isNull);
    });

    testWidgets('the tick box is read out with what it means', (tester) async {
      final handle = tester.ensureSemantics();
      await seed();
      await open(tester);
      await tester.tap(button);
      await settleApp(tester);
      expect(
        tester.getSemantics(understood),
        isSemantics(
          label: 'I understand these 3 items can’t be brought back',
          hasCheckedState: true,
          isChecked: false,
        ),
      );
      await tester.tap(cancel);
      await settleApp(tester);
      handle.dispose();
    });

    testWidgets('from the keyboard: Tab to Empty, Enter, tick with Space, '
        'Esc cancels back to the button', (tester) async {
      await seed();
      await open(tester);
      for (var i = 0; i < 40 && focused() != 'archive-empty-button'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), 'archive-empty-button');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(dialog, findsOneWidget);
      for (var i = 0; i < 6 && focused() != 'archive-empty-understood'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), 'archive-empty-understood');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(confirmEnabled(tester), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(dialog, findsNothing);
      expect(focused(), 'archive-empty-button');
    });

    testWidgets('changed while the question was open: nothing deleted, says '
        'to look again', (tester) async {
      final s = await seed();
      await open(tester);
      await tester.tap(button);
      await settleApp(tester);
      await tester.runAsync(() => tasks.addSubtask(s.task, 'One more'));
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await settleApp(tester);
      expect(
        find.textContaining('changed while you were deciding'),
        findsOneWidget,
      );
      expect((await task(tester, s.task)).deletedAt, isNotNull);
      expect(row('task:${s.task}'), findsOneWidget);
    });

    testWidgets('a failure says nothing changed and what to do', (
      tester,
    ) async {
      final s = await seed();
      await open(
        tester,
        overrides: [
          archivePurgeRepositoryProvider.overrideWithValue(
            _FailingEmpty(db, AttachmentRepository(db, () async => tmp)),
          ),
        ],
      );
      await tester.tap(button);
      await settleApp(tester);
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await settleApp(tester);
      expect(
        find.textContaining(
          'Couldn\'t empty the Archive: Bad state: disk full. Nothing was '
          'changed.',
        ),
        findsOneWidget,
      );
      expect(row('task:${s.task}'), findsOneWidget);
    });

    testWidgets('while counting, the button says it’s working; a second press '
        'is ignored', (tester) async {
      await seed();
      final counted = Completer<void>();
      await open(
        tester,
        overrides: [
          archivePurgeRepositoryProvider.overrideWithValue(
            _SlowEmpty(db, AttachmentRepository(db, () async => tmp), counted),
          ),
        ],
      );
      await tester.tap(button);
      await tester.pump();
      expect(find.byKey(const Key('archive-emptying')), findsOneWidget);
      expect(find.text('Emptying…'), findsOneWidget);
      await tester.tap(button);
      counted.complete();
      await until(tester, () => dialog.evaluate().isNotEmpty);
      await settleApp(tester);
      expect(dialog, findsOneWidget, reason: 'asked once');
      expect(find.text('Empty'), findsOneWidget);
      await tester.tap(cancel);
      await settleApp(tester);
    });

    testWidgets('while deleting, the button says it’s working; a second press '
        'is ignored', (tester) async {
      final s = await seed();
      final deleted = Completer<void>();
      final slow = _SlowEmpty(
        db,
        AttachmentRepository(db, () async => tmp),
        Completer<void>()..complete(),
        deleted,
      );
      await open(
        tester,
        overrides: [archivePurgeRepositoryProvider.overrideWithValue(slow)],
      );
      await tester.tap(button);
      await settleApp(tester);
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(dialog, findsNothing);
      expect(find.text('Emptying…'), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(dialog, findsNothing, reason: 'not asked again');
      deleted.complete();
      await until(
        tester,
        () => find.byKey(const Key('archive-empty')).evaluate().isNotEmpty,
      );
      await settleApp(tester);
      expect(slow.empties, 1);
      expect(await tester.runAsync(() => tasks.getTask(s.task)), isNull);
    });

    testWidgets('a few hundred items go in one go', (tester) async {
      for (var i = 0; i < 300; i++) {
        await tasks.create(title: 'Task number $i', environment: work);
      }
      await db.customStatement('UPDATE tasks SET deleted_at = 1900000000');
      await open(tester, size: const Size(1100, 700));
      await tester.tap(button);
      await until(tester, () => dialog.evaluate().isNotEmpty);
      await settleApp(tester);
      expect(find.text('300 tasks'), findsOneWidget);
      await tester.tap(understood);
      await tester.pump();
      await tester.tap(confirm);
      await until(
        tester,
        () => find.byKey(const Key('archive-empty')).evaluate().isNotEmpty,
      );
      await settleApp(tester);
      expect(
        find.text('Deleted 300 items forever. The Archive is empty.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits the smallest window, with large text too', (
      tester,
    ) async {
      final s = await seed();
      final project = await projects.create(
        name: 'A very long project name that goes on and on ' * 3,
        environment: work,
      );
      await tasks.create(
        title: 'Write the copy',
        environment: work,
        projectId: project,
      );
      await projects.softDelete(project);
      for (var i = 0; i < 6; i++) {
        await tasks.addSubtask(s.task, 'Step $i');
      }
      for (var i = 0; i < 20; i++) {
        await deletedTask('Task number $i', DateTime(2030, 3, 1 + i % 9));
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'page at $scale');
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
        await tester.tap(button);
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'dialog at $scale');
        expect(tester.getRect(confirm).bottom, lessThanOrEqualTo(700));
        expect(tester.getRect(confirm).right, lessThanOrEqualTo(1100));
        await tester.tap(cancel);
        await settleApp(tester);
      }
    });
  });

  group('deleted habits', () {
    final purgeDialog = find.byKey(const Key('archive-purge-dialog'));
    final purgeConfirm = find.byKey(const Key('archive-purge-confirm'));

    /// A Work habit with [days] logged days, deleted at [at]; archived
    /// first when [archived].
    Future<String> deletedHabit(
      String name,
      DateTime at, {
      int days = 3,
      bool archived = false,
      LifeEnvironment env = work,
    }) async {
      final id = await habits.create(name: name, environment: env);
      for (var i = 0; i < days; i++) {
        await habits.setDone(
          id,
          DateTime(2030, 3, 9 - i),
          true,
          today: DateTime(2030, 3, 10),
        );
      }
      if (archived) await habits.setArchived(id, archived: true);
      await habits.softDelete(id);
      await deletedAt('habits', id, at);
      return id;
    }

    Future<Habit?> habit(WidgetTester tester, String id) =>
        tester.runAsync<Habit?>(() => habits.getHabit(id));

    testWidgets('a group of their own, with schedule and logged days', (
      tester,
    ) async {
      final id = await deletedHabit('Read 20 pages', DateTime(2030, 3, 8));
      final shelved = await deletedHabit(
        'Stretch',
        DateTime(2030, 3, 7),
        days: 1,
        archived: true,
      );
      await open(tester);
      expect(find.byKey(const Key('archive-group-habit')), findsOneWidget);
      expect(find.text('Habits'), findsWidgets);
      expect(find.byKey(ValueKey('archive-detail-habit:$id')), findsOneWidget);
      expect(find.text('Every day · 3 logged days'), findsOneWidget);
      expect(find.text('Every day · 1 logged day'), findsOneWidget);
      // Archived before it was deleted: marked, not confused with the
      // Habits page's archived ones.
      expect(
        find.byKey(ValueKey('archive-was-archived-habit:$shelved')),
        findsOneWidget,
      );
      // Not "this row is archived": what it was before it was deleted.
      expect(find.text('archived before it was deleted'), findsOneWidget);
      expect(
        find.byKey(ValueKey('archive-was-archived-habit:$id')),
        findsNothing,
      );
    });

    testWidgets('Restore brings it back with its days; Undo deletes it again', (
      tester,
    ) async {
      final id = await deletedHabit('Read 20 pages', DateTime(2030, 3, 8));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-restore-habit:$id')));
      await settleApp(tester);
      expect((await habit(tester, id))!.deletedAt, isNull);
      expect(
        find.text(
          'Restored “Read 20 pages”. Days while it was deleted count as '
          'missed; tick any you did.',
        ),
        findsOneWidget,
      );
      expect(row('habit:$id'), findsNothing);
      final logs = await tester.runAsync(() => habits.watchHabitLogs(id).first);
      expect(logs, hasLength(3));

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await habit(tester, id))!.deletedAt, isNotNull);
      expect(row('habit:$id'), findsOneWidget);
    });

    testWidgets('an archived one comes back archived, and says where', (
      tester,
    ) async {
      final id = await deletedHabit(
        'Stretch',
        DateTime(2030, 3, 8),
        archived: true,
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-restore-habit:$id')));
      await settleApp(tester);
      final back = (await habit(tester, id))!;
      expect(back.deletedAt, isNull);
      expect(back.archivedAt, isNotNull);
      expect(
        find.textContaining('still archived: Habits page → Show archived'),
        findsOneWidget,
      );
    });

    testWidgets('Delete forever says how many logged days go; confirmed, the '
        'next row gets the keys', (tester) async {
      final first = await deletedHabit(
        'Read 20 pages',
        DateTime(2030, 3, 9),
        days: 4,
      );
      final second = await deletedHabit('Stretch', DateTime(2030, 3, 7));
      await open(tester);

      await tester.tap(find.byKey(ValueKey('archive-title-habit:$first')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(purgeDialog, findsOneWidget);
      expect(find.text('Delete “Read 20 pages” forever?'), findsOneWidget);
      expect(find.text('Goes with this habit'), findsOneWidget);
      expect(find.text('4 logged days'), findsOneWidget);
      await tester.tap(purgeConfirm);
      await settleApp(tester);

      expect(await habit(tester, first), isNull);
      expect(row('habit:$first'), findsNothing);
      expect(find.text('Deleted “Read 20 pages” forever.'), findsOneWidget);
      expect(focused(), 'archive-habit:$second');
      expect((await habit(tester, second))!.deletedAt, isNotNull);
    });

    testWidgets('Empty counts and takes them, in the view’s side only', (
      tester,
    ) async {
      final mine = await deletedHabit('Read 20 pages', DateTime(2030, 3, 8));
      final theirs = await deletedHabit(
        'Water the plants',
        DateTime(2030, 3, 8),
        env: LifeEnvironment.personal,
      );
      await open(tester);
      ProviderScope.containerOf(
        tester.element(find.byType(ArchiveScreen)),
      ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('archive-empty-button')));
      await settleApp(tester);
      expect(find.text('1 habit'), findsOneWidget);
      expect(find.text('3 logged days'), findsOneWidget);
      await tester.tap(find.byKey(const Key('archive-empty-understood')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await settleApp(tester);
      expect(await habit(tester, mine), isNull);
      expect((await habit(tester, theirs))!.deletedAt, isNotNull);
    });

    testWidgets('fits the smallest window with long names and many rows', (
      tester,
    ) async {
      // (as long as a habit's name can be)
      final long = ('Practise the piano scales and arpeggios ' * 6).substring(
        0,
        120,
      );
      final id = await deletedHabit(long, DateTime(2030, 3, 9), archived: true);
      for (var i = 0; i < 15; i++) {
        await deletedHabit('Habit number $i', DateTime(2030, 3, 1 + i % 9));
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'list at $scale');
        final button = find.byKey(ValueKey('archive-purge-habit:$id'));
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
        await tester.tap(button);
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'dialog at $scale');
        expect(tester.getRect(purgeConfirm).bottom, lessThanOrEqualTo(700));
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settleApp(tester);
      }
    });
  });

  group('deleted Inbox items', () {
    /// A deleted Inbox item, deleted at [at].
    Future<String> deletedItem(
      String text,
      DateTime at, {
      LifeEnvironment? env,
      InboxKind kind = InboxKind.task,
    }) async {
      final id = await inbox.add(text, env: env, kind: kind);
      await inbox.softDelete(id);
      await deletedAt('inbox_items', id, at);
      return id;
    }

    Future<InboxItem?> item(WidgetTester tester, String id) =>
        tester.runAsync<InboxItem?>(() => inbox.getItem(id));

    testWidgets('a group of their own: first line, kind and side; the whole '
        'text on hover', (tester) async {
      final id = await deletedItem(
        'Buy stamps\nand envelopes for the cards',
        DateTime(2030, 3, 9),
        kind: InboxKind.idea,
      );
      final work = await deletedItem(
        'Call the plumber',
        DateTime(2030, 3, 8),
        env: LifeEnvironment.work,
      );
      // Organised, not deleted: never here.
      final done = await deletedItem('Book a table', DateTime(2030, 3, 7));
      await (db.update(db.inboxItems)..where((i) => i.id.equals(done))).write(
        InboxItemsCompanion(processedAt: Value(DateTime(2030, 3, 7))),
      );
      await open(tester);
      expect(find.byKey(const Key('archive-group-inbox')), findsOneWidget);
      expect(find.text('Buy stamps'), findsOneWidget);
      expect(
        find.byTooltip('Buy stamps\nand envelopes for the cards'),
        findsOneWidget,
      );
      expect(find.text('Idea · no side, so in both views'), findsOneWidget);
      expect(find.text('Task'), findsOneWidget);
      expect(row('inbox:$work'), findsOneWidget);
      expect(row('inbox:$done'), findsNothing);
      expect(row('inbox:$id'), findsOneWidget);

      // In the Personal view, the one with no side is still there.
      ProviderScope.containerOf(tester.element(find.byType(ArchiveScreen)))
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.personal);
      await settleApp(tester);
      expect(row('inbox:$id'), findsOneWidget);
      expect(row('inbox:$work'), findsNothing);
    });

    testWidgets('Restore puts it back in the Inbox, waiting; Undo deletes it '
        'again', (tester) async {
      final id = await deletedItem('Call the plumber', DateTime(2030, 3, 9));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-restore-inbox:$id')));
      await settleApp(tester);
      final back = (await item(tester, id))!;
      expect(back.deletedAt, isNull);
      expect(back.processedAt, isNull);
      expect(
        find.text(
          'Restored “Call the plumber”. It’s back in your Inbox, '
          'waiting.',
        ),
        findsOneWidget,
      );
      expect(row('inbox:$id'), findsNothing);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await item(tester, id))!.deletedAt, isNotNull);
      expect(row('inbox:$id'), findsOneWidget);
    });

    testWidgets('Delete forever: only it goes; the next row gets the keys', (
      tester,
    ) async {
      final first = await deletedItem('Call the plumber', DateTime(2030, 3, 9));
      final second = await deletedItem('Buy stamps', DateTime(2030, 3, 8));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-title-inbox:$first')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(find.text('Delete “Call the plumber” forever?'), findsOneWidget);
      expect(find.text('Only this Inbox item goes.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('archive-purge-confirm')));
      await settleApp(tester);
      expect(await item(tester, first), isNull);
      expect(find.text('Deleted “Call the plumber” forever.'), findsOneWidget);
      expect(focused(), 'archive-inbox:$second');
    });

    testWidgets('Empty in the Work view: Work’s and the ones with no side', (
      tester,
    ) async {
      final mine = await deletedItem(
        'Call the plumber',
        DateTime(2030, 3, 9),
        env: LifeEnvironment.work,
      );
      final none = await deletedItem('Buy stamps', DateTime(2030, 3, 8));
      final theirs = await deletedItem(
        'Water the plants',
        DateTime(2030, 3, 8),
        env: LifeEnvironment.personal,
      );
      await open(tester);
      ProviderScope.containerOf(
        tester.element(find.byType(ArchiveScreen)),
      ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('archive-empty-button')));
      await settleApp(tester);
      expect(
        find.text('Delete all 2 items shown in Work forever?'),
        findsOneWidget,
      );
      expect(
        find.text('2 Inbox items, 1 with no side (also shown in Personal)'),
        findsOneWidget,
      );
      expect(
        find.text('Everything else deleted in Personal stays in the Archive'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('archive-empty-understood')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await settleApp(tester);
      expect(
        find.text(
          'Deleted 2 items shown in Work forever, 1 of them with no side. '
          'Nothing shown in Work is left in the Archive.',
        ),
        findsOneWidget,
      );
      expect(await item(tester, mine), isNull);
      expect(await item(tester, none), isNull);
      expect((await item(tester, theirs))!.deletedAt, isNotNull);
    });

    testWidgets('fits the smallest window with long text and many rows', (
      tester,
    ) async {
      final long =
          '${'Ask the landlord about the boiler service and the window ' * 12}'
          '\nand the second line';
      final id = await deletedItem(long, DateTime(2030, 3, 9));
      for (var i = 0; i < 15; i++) {
        await deletedItem(
          'Inbox thought number $i',
          DateTime(2030, 3, 1 + i % 9),
          env: i.isEven ? LifeEnvironment.work : null,
        );
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'list at $scale');
        // Its tooltip holds at most about 500 characters, not 4,000.
        final tip = tester.widget<Tooltip>(
          find
              .ancestor(
                of: find.byKey(ValueKey('archive-title-inbox:$id')),
                matching: find.byType(Tooltip),
              )
              .first,
        );
        expect(tip.message!.length, lessThanOrEqualTo(501));
        expect(tip.message, endsWith('…'));
        final button = find.byKey(ValueKey('archive-purge-inbox:$id'));
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
        await tester.tap(button);
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'dialog at $scale');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settleApp(tester);
      }
    });
  });

  group('deleted Finance entries', () {
    /// A deleted Finance entry, deleted at [at]: an expense of [minor]
    /// cents on 20 February 2030 unless said otherwise.
    Future<String> deletedEntry(
      String category,
      DateTime at, {
      int minor = 4250,
      LifeEnvironment env = LifeEnvironment.personal,
      MoneyDirection direction = MoneyDirection.expense,
      String currency = 'USD',
      String note = '',
      String day = '2030-02-20',
    }) async {
      final id = await finance.create(
        environment: env,
        direction: direction,
        amountMinor: minor,
        currency: currency,
        day: day,
        category: category,
        note: note,
      );
      await finance.softDelete(id);
      await deletedAt('money_transactions', id, at);
      return id;
    }

    Future<MoneyTransaction?> entry(WidgetTester tester, String id) =>
        tester.runAsync<MoneyTransaction?>(() => finance.getTransaction(id));

    void view(WidgetTester tester, EnvironmentFilter filter) =>
        ProviderScope.containerOf(
          tester.element(find.byType(ArchiveScreen)),
        ).read(environmentFilterProvider.notifier).set(filter);

    testWidgets('a group of their own: category, signed amount, day and '
        'side; newest deleted first; follows the view', (tester) async {
      final groceries = await deletedEntry(
        'Groceries',
        DateTime(2030, 3, 9),
        minor: 123450,
        note: 'Weekly shop',
      );
      final invoice = await deletedEntry(
        'Client invoice',
        DateTime(2030, 3, 8),
        minor: 150000,
        currency: 'JPY',
        direction: MoneyDirection.income,
        env: LifeEnvironment.work,
        day: '2030-01-31',
      );
      // Not deleted: never here.
      final live = await finance.create(
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        amountMinor: 900,
        currency: 'USD',
        day: '2030-03-01',
        category: 'Coffee',
      );
      await open(tester);
      expect(find.byKey(const Key('archive-group-finance')), findsOneWidget);
      expect(find.text('Finance'), findsWidgets);
      expect(find.text('Groceries'), findsOneWidget);
      expect(
        find.text('-1,234.50 USD · Expense · 20 Feb 2030 · Weekly shop'),
        findsOneWidget,
      );
      expect(find.text('+150,000 JPY · Income · 31 Jan 2030'), findsOneWidget);
      expect(find.byTooltip('Groceries: Weekly shop'), findsOneWidget);
      expect(row('finance:$live'), findsNothing);
      expect(
        tester.getTopLeft(row('finance:$groceries')).dy,
        lessThan(tester.getTopLeft(row('finance:$invoice')).dy),
      );
      // Both sides shown: each row says its side.
      expect(
        find.descendant(
          of: row('finance:$invoice'),
          matching: find.text('Work'),
        ),
        findsOneWidget,
      );

      view(tester, EnvironmentFilter.work);
      await settleApp(tester);
      expect(row('finance:$invoice'), findsOneWidget);
      expect(row('finance:$groceries'), findsNothing);
    });

    testWidgets('Restore puts it back on its month; Undo deletes it again', (
      tester,
    ) async {
      final id = await deletedEntry('Groceries', DateTime(2030, 3, 9));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-restore-finance:$id')));
      await settleApp(tester);
      final back = (await entry(tester, id))!;
      expect(back.deletedAt, isNull);
      expect(back.day, '2030-02-20');
      expect(
        find.text(
          'Restored “42.50 USD, Groceries”. It’s back in Finance, in '
          'February 2030.',
        ),
        findsOneWidget,
      );
      expect(row('finance:$id'), findsNothing);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await entry(tester, id))!.deletedAt, isNotNull);
      expect(row('finance:$id'), findsOneWidget);
    });

    testWidgets('R on a focused row restores it; the next row gets the keys', (
      tester,
    ) async {
      final first = await deletedEntry('Groceries', DateTime(2030, 3, 9));
      final second = await deletedEntry('Rent', DateTime(2030, 3, 8));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-title-finance:$first')));
      await tester.pump();
      expect(focused(), 'archive-finance:$first');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await settleApp(tester);
      expect((await entry(tester, first))!.deletedAt, isNull);
      expect((await entry(tester, second))!.deletedAt, isNotNull);
      expect(focused(), 'archive-finance:$second');
    });

    testWidgets('restored elsewhere meanwhile: says so, writes nothing', (
      tester,
    ) async {
      final id = await deletedEntry('Groceries', DateTime(2030, 3, 9));
      await open(tester);
      // Restored elsewhere: the click comes before the page knows.
      await tester.runAsync(() => finance.restore(id));
      // Any write now fails: the second restore must not try one (it would
      // say "Couldn't restore").
      await tester.runAsync(
        () => db.customStatement(
          'CREATE TRIGGER no_write BEFORE UPDATE ON money_transactions '
          "BEGIN SELECT RAISE(ABORT, 'written again'); END",
        ),
      );
      await tester.tap(find.byKey(ValueKey('archive-restore-finance:$id')));
      await settleApp(tester);
      expect(
        find.textContaining(
          '“42.50 USD, Groceries” is no longer in the Archive',
        ),
        findsOneWidget,
      );
      expect(find.textContaining("Couldn't restore"), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed restore logs the kind and id, never the note or '
        'amount', (tester) async {
      final logs = Directory(p.join(tmp.path, 'logs'));
      await tester.runAsync(() => log.init(logs));
      addTearDown(log.close);
      final id = await deletedEntry(
        'Gift for Alex Doe',
        DateTime(2030, 3, 9),
        minor: 98765,
        note: 'Birthday present',
      );
      await db.customStatement(
        'CREATE TRIGGER refuse_money BEFORE UPDATE ON money_transactions '
        "BEGIN SELECT RAISE(ABORT, 'refused by test'); END",
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-restore-finance:$id')));
      await settleApp(tester);
      expect(
        find.textContaining(
          'Couldn\'t restore “987.65 USD, Gift for Alex Doe”',
        ),
        findsOneWidget,
        reason: 'the toast still names it',
      );

      await log.flush();
      final written = File(
        p.join(logs.path, 'personal_os.log'),
      ).readAsStringSync();
      expect(written, contains('archive action failed: restore'));
      expect(written, contains('"kind":"finance"'));
      expect(written, contains('"id":"$id"'));
      expect(written, isNot(contains('Alex Doe')));
      expect(written, isNot(contains('Birthday')));
      expect(written, isNot(contains('987.65')));
      expect(written, isNot(contains('98765')));
    });

    testWidgets('Delete forever asks first, Cancel focused, no Undo; only it '
        'goes; the next row gets the keys', (tester) async {
      final first = await deletedEntry('Groceries', DateTime(2030, 3, 9));
      final second = await deletedEntry('Rent', DateTime(2030, 3, 8));
      await open(tester);
      await tester.tap(find.byKey(ValueKey('archive-title-finance:$first')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(
        find.text('Delete “42.50 USD, Groceries” forever?'),
        findsOneWidget,
      );
      expect(find.text('Only this Finance entry goes.'), findsOneWidget);
      expect(
        find.text('This can’t be undone: there’s no Undo.'),
        findsOneWidget,
      );
      expect(
        Focus.of(tester.element(find.text('Cancel'))).hasPrimaryFocus,
        isTrue,
        reason: 'Enter never deletes by accident',
      );
      await tester.tap(find.byKey(const Key('archive-purge-confirm')));
      await settleApp(tester);
      expect(await entry(tester, first), isNull);
      expect((await entry(tester, second))!.deletedAt, isNotNull);
      expect(
        find.text('Deleted “42.50 USD, Groceries” forever.'),
        findsOneWidget,
      );
      expect(focused(), 'archive-finance:$second');
    });

    testWidgets('Empty counts them per side and takes only that side’s', (
      tester,
    ) async {
      final mine = await deletedEntry(
        'Client invoice',
        DateTime(2030, 3, 9),
        env: LifeEnvironment.work,
      );
      final also = await deletedEntry(
        'Office chair',
        DateTime(2030, 3, 8),
        env: LifeEnvironment.work,
      );
      final theirs = await deletedEntry('Groceries', DateTime(2030, 3, 8));
      await open(tester);
      view(tester, EnvironmentFilter.work);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('archive-empty-button')));
      await settleApp(tester);
      expect(
        find.text('Delete all 2 Work items in the Archive forever?'),
        findsOneWidget,
      );
      expect(find.text('2 Finance entries'), findsOneWidget);
      expect(
        find.text('Everything deleted in Personal stays in the Archive'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('archive-empty-understood')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await settleApp(tester);
      expect(
        find.text(
          'Deleted 2 Work items forever. Nothing in Work is left in the '
          'Archive.',
        ),
        findsOneWidget,
      );
      expect(await entry(tester, mine), isNull);
      expect(await entry(tester, also), isNull);
      expect((await entry(tester, theirs))!.deletedAt, isNotNull);
    });

    testWidgets('fits the smallest window with long names and many rows', (
      tester,
    ) async {
      final long = await deletedEntry(
        // (close to the longest a category can be: 60 characters)
        'Household and garden supplies for the whole spring season..',
        DateTime(2030, 3, 9),
        minor: 999999999999999,
        note: 'Bought for the spring clean-up ' * 12,
      );
      for (var i = 0; i < 15; i++) {
        await deletedEntry(
          'Category number $i',
          DateTime(2030, 3, 1 + i % 9),
          env: i.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
          direction: i % 3 == 0
              ? MoneyDirection.income
              : MoneyDirection.expense,
          currency: i.isEven ? 'EUR' : 'KWD',
        );
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'list at $scale');
        final button = find.byKey(ValueKey('archive-purge-finance:$long'));
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
        await tester.tap(button);
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'dialog at $scale');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settleApp(tester);
        await tester.tap(find.byKey(const Key('archive-empty-button')));
        await settleApp(tester);
        expect(tester.takeException(), isNull, reason: 'Empty at $scale');
        await tester.tap(find.byKey(const Key('archive-empty-cancel')));
        await settleApp(tester);
      }
    });
  });

  group('archived tasks', () {
    /// A Work task archived from [from] at [at].
    Future<String> archivedTask(
      String title,
      DateTime at, {
      TaskStatus from = TaskStatus.inProgress,
    }) async {
      final id = await tasks.create(title: title, environment: work);
      await tasks.setStatus(id, from);
      await tasks.archive([id]);
      await db.customUpdate(
        'UPDATE tasks SET archived_at = ? WHERE id = ?',
        variables: [Variable.withDateTime(at), Variable.withString(id)],
      );
      return id;
    }

    testWidgets('a group of their own, apart from deleted tasks; no Delete '
        'forever', (tester) async {
      final gone = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      final id = await archivedTask('Pick a font', DateTime(2030, 3, 9));
      await open(tester);
      expect(find.byKey(const Key('archive-group-task')), findsOneWidget);
      expect(
        find.byKey(const Key('archive-group-archivedTask')),
        findsOneWidget,
      );
      expect(find.text('Archived tasks'), findsOneWidget);
      expect(row('task:$gone'), findsOneWidget);
      expect(row('archivedTask:$id'), findsOneWidget);
      expect(find.text('archived yesterday'), findsOneWidget);
      expect(
        find.text('Unarchived, it goes back to In Progress'),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('archive-restore-archivedTask:$id')),
        findsOneWidget,
      );
      expect(find.text('Unarchive'), findsOneWidget);
      expect(
        find.byKey(ValueKey('archive-purge-archivedTask:$id')),
        findsNothing,
      );
      // Delete on its row does nothing: it isn't deleted.
      await tester.tap(find.byKey(ValueKey('archive-title-archivedTask:$id')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      expect(find.byKey(const Key('archive-purge-dialog')), findsNothing);
      expect((await task(tester, id)).status, TaskStatus.archived);
    });

    testWidgets('Unarchive puts it back as it was; Undo archives it again', (
      tester,
    ) async {
      final id = await archivedTask(
        'Pick a font',
        DateTime(2030, 3, 9),
        from: TaskStatus.waiting,
      );
      await open(tester);
      await tester.tap(
        find.byKey(ValueKey('archive-restore-archivedTask:$id')),
      );
      await settleApp(tester);
      expect((await task(tester, id)).status, TaskStatus.waiting);
      expect(
        find.text(
          'Unarchived “Pick a font”: it’s back in your tasks, Waiting.',
        ),
        findsOneWidget,
      );
      expect(row('archivedTask:$id'), findsNothing);

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await task(tester, id)).status, TaskStatus.archived);
      expect(row('archivedTask:$id'), findsOneWidget);
    });

    testWidgets('R on a focused row unarchives; the next row gets the keys', (
      tester,
    ) async {
      final first = await archivedTask('Pick a font', DateTime(2030, 3, 9));
      final second = await archivedTask('Old idea', DateTime(2030, 3, 2));
      await open(tester);
      await tester.tap(
        find.byKey(ValueKey('archive-title-archivedTask:$first')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await settleApp(tester);
      expect((await task(tester, first)).status, TaskStatus.inProgress);
      expect(focused(), 'archive-archivedTask:$second');
    });

    testWidgets('unarchived elsewhere meanwhile: says so', (tester) async {
      final id = await archivedTask('Pick a font', DateTime(2030, 3, 9));
      await open(tester);
      await tester.runAsync(() => tasks.unarchive([id]));
      await tester.tap(
        find.byKey(ValueKey('archive-restore-archivedTask:$id')),
      );
      await settleApp(tester);
      expect(find.textContaining('is no longer archived'), findsOneWidget);
    });

    testWidgets('a failed unarchive logs the kind and id, never the title', (
      tester,
    ) async {
      final logs = Directory(p.join(tmp.path, 'logs'));
      await tester.runAsync(() => log.init(logs));
      addTearDown(log.close);
      final id = await archivedTask('Call Alex Doe', DateTime(2030, 3, 9));
      // Every task update fails, the way a full disk would.
      await db.customStatement(
        'CREATE TRIGGER refuse_tasks BEFORE UPDATE ON tasks '
        "BEGIN SELECT RAISE(ABORT, 'refused by test'); END",
      );
      await open(tester);
      await tester.tap(
        find.byKey(ValueKey('archive-restore-archivedTask:$id')),
      );
      await settleApp(tester);
      expect(
        find.textContaining('Couldn\'t unarchive “Call Alex Doe”'),
        findsOneWidget,
        reason: 'the toast still names it',
      );
      expect((await task(tester, id)).status, TaskStatus.archived);

      await log.flush();
      final written = File(
        p.join(logs.path, 'personal_os.log'),
      ).readAsStringSync();
      expect(written, contains('archive action failed: unarchive'));
      expect(written, contains('"kind":"archivedTask"'));
      expect(written, contains('"id":"$id"'));
      expect(written, isNot(contains('Alex Doe')));
    });

    testWidgets('only archived tasks: no Empty button', (tester) async {
      await archivedTask('Pick a font', DateTime(2030, 3, 9));
      await open(tester);
      expect(find.byKey(const Key('archive-empty-button')), findsNothing);
    });

    testWidgets('Empty leaves them and says so', (tester) async {
      final gone = await deletedTask('Send the invoice', DateTime(2030, 3, 7));
      final id = await archivedTask('Pick a font', DateTime(2030, 3, 9));
      await open(tester);
      await tester.tap(find.byKey(const Key('archive-empty-button')));
      await settleApp(tester);
      expect(
        find.text('1 archived task stays: it isn’t deleted'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('archive-empty-understood')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await settleApp(tester);
      expect(await tester.runAsync(() => tasks.getTask(gone)), isNull);
      expect((await task(tester, id)).status, TaskStatus.archived);
      expect(row('archivedTask:$id'), findsOneWidget);
    });

    testWidgets('fits the smallest window with long titles and many rows', (
      tester,
    ) async {
      final long = ('Collect the signed contracts from the suppliers ' * 6)
          .trim();
      final id = await archivedTask(long, DateTime(2030, 3, 9));
      for (var i = 0; i < 15; i++) {
        await archivedTask('Task number $i', DateTime(2030, 3, 1 + i % 9));
      }
      for (final scale in [1.0, 1.6]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull, reason: 'list at $scale');
        final button = find.byKey(ValueKey('archive-restore-archivedTask:$id'));
        expect(tester.getRect(button).right, lessThanOrEqualTo(1100));
      }
    });

    testWidgets('the tooltips say what Unarchive, its project link and Empty '
        'do', (tester) async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final id = await tasks.create(
        title: 'Pick a font',
        environment: work,
        projectId: project,
      );
      await tasks.archive([id]);
      await projects.softDelete(project);
      await open(tester);
      expect(
        find.byTooltip(
          'Unarchive “Pick a font” (R). Archived tasks aren’t deleted: to '
          'delete one, unarchive it first.',
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip(
          'Its project, “Website relaunch”, is deleted too. Unarchiving this '
          "doesn't bring the project back: go to it to restore it as well.",
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip(
          'Delete every deleted item shown here forever, asking first; '
          'archived tasks stay',
        ),
        findsOneWidget,
      );
    });

    testWidgets('large text: the project link wraps rather than being cut', (
      tester,
    ) async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final id = await tasks.create(
        title: 'Pick a font for the new homepage',
        environment: work,
        projectId: project,
      );
      await tasks.archive([id]);
      await projects.softDelete(project);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
      final link = tester.renderObject<RenderParagraph>(
        find.text('project deleted too'),
      );
      expect(link.didExceedMaxLines, isFalse);
    });

    testWidgets('restoring a deleted task that was archived says where it '
        'went', (tester) async {
      final id = await tasks.create(title: 'Old idea', environment: work);
      await tasks.archive([id]);
      await tasks.softDelete([id]);
      await open(tester);
      expect(
        find.byKey(ValueKey('archive-was-archived-task:$id')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ValueKey('archive-restore-task:$id')));
      await settleApp(tester);
      expect(
        find.text(
          'Restored “Old idea”, still archived: it’s back among your archived '
          'tasks.',
        ),
        findsOneWidget,
      );
      expect(row('archivedTask:$id'), findsOneWidget);
    });
  });
}

/// An empty that waits for [counted] before it gives the totals.
class _SlowEmpty extends ArchivePurgeRepository {
  _SlowEmpty(
    super.db,
    super.attachments,
    this.counted, [
    Completer<void>? deleted,
  ]) : deleted = deleted ?? (Completer<void>()..complete());

  final Completer<void> counted;

  /// What the delete waits for.
  final Completer<void> deleted;

  /// How many times it was asked to delete.
  int empties = 0;

  @override
  Future<EmptyImpact> emptyImpactOf({LifeEnvironment? env}) async {
    await counted.future;
    return super.emptyImpactOf(env: env);
  }

  @override
  Future<PurgeOutcome> empty({
    LifeEnvironment? env,
    required EmptyImpact shown,
  }) async {
    empties++;
    await deleted.future;
    return super.empty(env: env, shown: shown);
  }
}

/// An empty whose database part fails.
class _FailingEmpty extends ArchivePurgeRepository {
  _FailingEmpty(super.db, super.attachments);

  @override
  Future<PurgeOutcome> empty({
    LifeEnvironment? env,
    required EmptyImpact shown,
  }) async => throw StateError('disk full');
}

/// A purge whose database part fails.
class _FailingPurge extends ArchivePurgeRepository {
  _FailingPurge(super.db, super.attachments);

  @override
  Future<PurgeOutcome?> purge(
    EntityType type,
    String id, {
    PurgeImpact? shown,
  }) async => throw StateError('disk full');
}
