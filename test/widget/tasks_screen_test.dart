import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderEditable, RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/shell/right_panel.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/focus/application/focus.dart';
import 'package:personal_os/features/focus/application/focus_actions.dart';
import 'package:personal_os/features/tasks/presentation/widgets/task_calendar.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository repo;

  setUp(() async {
    db = newTestDatabase();
    repo = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_tasks_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings,
    size: size,
    location: '/tasks',
  );

  Future<void> settle(WidgetTester tester) => settleApp(tester);

  /// Scrolls the details panel (a lazily built list) until [finder] shows.
  Future<void> reveal(
    WidgetTester tester,
    Finder finder, {
    double step = 200,
  }) async {
    final panel = find.descendant(
      of: find.byType(RightPanel),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(finder, step, scrollable: panel.first);
    await settle(tester);
  }

  Future<String> seed(
    WidgetTester tester,
    String title, {
    LifeEnvironment env = LifeEnvironment.work,
    Priority priority = Priority.none,
    DateTime? due,
  }) async => (await tester.runAsync(
    () => repo.create(
      title: title,
      environment: env,
      priority: priority,
      dueAt: due,
    ),
  ))!;

  Future<List<Task>> allTasks(WidgetTester tester) async => (await tester
      .runAsync(() => repo.fetch(const TaskQuery(includeArchived: true))))!;

  testWidgets('opens on Tasks with an empty state, adds a task with Enter', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.text('Nothing to do yet'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('add-task-field')),
      'Call the accountant',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);

    expect(find.text('Call the accountant'), findsOneWidget);
    expect(find.text('NO DATE'), findsOneWidget);
    final saved = await allTasks(tester);
    expect(saved.single.title, 'Call the accountant');
    expect(
      saved.single.environment,
      LifeEnvironment.work,
      reason: 'ALL view uses the default capture environment',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+N focuses the add bar', (tester) async {
    await pumpApp(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const Key('add-task-field')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('completing hides a task; "Completed" shows it again', (
    tester,
  ) async {
    await seed(tester, 'Send invoice');
    await pumpApp(tester);
    await tester.tap(find.bySemanticsLabel('Complete Send invoice'));
    await settle(tester);
    expect(find.text('Send invoice'), findsNothing);
    expect((await allTasks(tester)).single.status, TaskStatus.completed);

    await tester.tap(find.byKey(const Key('show-completed')));
    await settle(tester);
    expect(find.text('Send invoice'), findsOneWidget);
    expect(find.text('COMPLETED'), findsOneWidget);
  });

  testWidgets('groups overdue and today first', (tester) async {
    final now = DateTime.now();
    await seed(tester, 'Old thing', due: now.subtract(const Duration(days: 3)));
    await seed(tester, 'Someday thing');
    await seed(
      tester,
      'Today thing',
      due: DateTime(now.year, now.month, now.day),
    );
    await pumpApp(tester);
    final overdue = tester.getTopLeft(find.text('OVERDUE')).dy;
    final today = tester.getTopLeft(find.text('TODAY').first).dy;
    final none = tester.getTopLeft(find.text('NO DATE')).dy;
    expect(overdue < today && today < none, isTrue);
  });

  testWidgets('details panel edits the title and priority', (tester) async {
    await seed(tester, 'Draft proposal');
    await pumpApp(tester);
    await tester.tap(find.text('Draft proposal'));
    await settle(tester);

    final title = find.descendant(
      of: find.byKey(const Key('detail-title')),
      matching: find.byType(TextField),
    );
    await tester.enterText(title, 'Draft Acme proposal');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect((await allTasks(tester)).single.title, 'Draft Acme proposal');
    expect(find.text('Draft Acme proposal'), findsWidgets);

    await tester.tap(find.text('No priority').first);
    await settle(tester);
    await tester.tap(find.text('High').last);
    await settle(tester);
    expect((await allTasks(tester)).single.priority, Priority.high);
  });

  testWidgets('an empty title is refused and the old one kept', (tester) async {
    await seed(tester, 'Keep me');
    await pumpApp(tester);
    await tester.tap(find.text('Keep me'));
    await settle(tester);
    final title = find.descendant(
      of: find.byKey(const Key('detail-title')),
      matching: find.byType(TextField),
    );
    await tester.enterText(title, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect((await allTasks(tester)).single.title, 'Keep me');
    expect(find.textContaining('A task needs a title'), findsOneWidget);
  });

  testWidgets('subtasks are added and ticked from the details', (tester) async {
    await seed(tester, 'Launch site');
    await pumpApp(tester);
    await tester.tap(find.text('Launch site'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('add-subtask')), 'Buy domain');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('0/1'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Buy domain'));
    await settle(tester);
    expect(find.text('1/1'), findsWidgets);
  });

  testWidgets('delete asks first, then Undo brings the task back', (
    tester,
  ) async {
    await seed(tester, 'Remove me');
    await pumpApp(tester);
    await tester.tap(find.text('Remove me'));
    await settle(tester);
    await tester.tap(find.byTooltip('Delete…'));
    await settle(tester);
    expect(find.text('Delete “Remove me”?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
    expect(find.text('Remove me'), findsNothing);
    expect(await allTasks(tester), isEmpty);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(find.text('Remove me'), findsOneWidget);
  });

  testWidgets('cancelling the delete changes nothing', (tester) async {
    await seed(tester, 'Stay');
    await pumpApp(tester);
    await tester.tap(find.text('Stay'));
    await settle(tester);
    await tester.tap(find.byTooltip('Delete…'));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(await allTasks(tester), hasLength(1));
  });

  testWidgets('search and the priority filter narrow the list', (tester) async {
    await seed(tester, 'Fix login bug', priority: Priority.critical);
    await seed(tester, 'Buy milk', env: LifeEnvironment.personal);
    await pumpApp(tester);

    await tester.enterText(find.byKey(const Key('task-search')), 'login');
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(find.text('Fix login bug'), findsOneWidget);
    expect(find.text('Buy milk'), findsNothing);

    await tester.tap(find.text('Clear filters'));
    await settle(tester);
    expect(find.text('Buy milk'), findsOneWidget);

    await tester.tap(find.text('Priority'));
    await settle(tester);
    await tester.tap(find.text('Critical').last);
    await settle(tester);
    expect(find.text('Fix login bug'), findsOneWidget);
    expect(find.text('Buy milk'), findsNothing);
  });

  testWidgets('the Work view hides personal tasks and adds work ones', (
    tester,
  ) async {
    await seed(tester, 'Gym', env: LifeEnvironment.personal);
    await seed(tester, 'Standup notes');
    await pumpApp(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(find.text('Standup notes'), findsOneWidget);
    expect(find.text('Gym'), findsNothing);
  });

  testWidgets('moving a task to Personal from the details', (tester) async {
    await seed(tester, 'Book dentist');
    await pumpApp(tester);
    await tester.tap(find.text('Book dentist'));
    await settle(tester);
    await reveal(tester, find.text('Move to Personal'));
    await settle(tester);
    await tester.tap(find.text('Move to Personal'));
    await settle(tester);
    expect(
      (await allTasks(tester)).single.environment,
      LifeEnvironment.personal,
    );
    // (nothing linked to it: the message says nothing about events)
    expect(
      find.text(
        'Moved to Personal. Its project, category and work tags were '
        'removed.',
      ),
      findsOneWidget,
    );
  });

  group('the move message says what came along', () {
    /// Calendar events linked to task [taskId], on a fixed day; the first
    /// [inProject] of them filed under [projectId].
    Future<void> linkEvents(
      WidgetTester tester,
      String taskId,
      int count, {
      String? projectId,
      int inProject = 0,
    }) async {
      final events = EventRepository(db, ActivityRepository(db));
      final start = DateTime(2027, 3, 10, 15);
      for (var i = 0; i < count; i++) {
        await tester.runAsync(
          () => events.create(
            title: 'Design review ${i + 1}',
            environment: LifeEnvironment.work,
            startAt: start,
            endAt: start.add(const Duration(hours: 1)),
            taskId: taskId,
            projectId: i < inProject ? projectId : null,
          ),
        );
      }
    }

    Future<void> moveFromDetails(WidgetTester tester, String title) async {
      await tester.tap(find.text(title));
      await settle(tester);
      await reveal(tester, find.text('Move to Personal'));
      await tester.tap(find.text('Move to Personal'));
      await settle(tester);
    }

    /// Ctrl-clicks [titles], then moves them with the bulk bar.
    Future<void> moveFromBulkBar(
      WidgetTester tester,
      List<String> titles,
    ) async {
      for (final t in titles) {
        await tester.ensureVisible(find.text(t).first);
        await settle(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text(t).first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(tester);
      }
      await tester.tap(find.byTooltip('Move all selected to Work or Personal'));
      await settle(tester);
      await tester.tap(find.text('Move to Personal').last);
      await settle(tester);
    }

    const removed =
        'Moved to Personal. Its project, category and work tags were '
        'removed.';

    testWidgets('one event', (tester) async {
      final id = await seed(tester, 'Book dentist');
      await linkEvents(tester, id, 1);
      await pumpApp(tester);
      await moveFromDetails(tester, 'Book dentist');
      expect(find.text('$removed 1 linked event came along.'), findsOneWidget);
    });

    testWidgets('a blocked-by link to a task that stays', (tester) async {
      final id = await seed(tester, 'Book dentist');
      final brief = await seed(tester, 'Write the brief');
      await tester.runAsync(() => repo.addDependency(id, brief));
      await pumpApp(tester);
      await moveFromDetails(tester, 'Book dentist');
      expect(
        find.text('$removed 1 blocked-by link to the other side was removed.'),
        findsOneWidget,
      );
    });

    testWidgets('several events, one of them leaving its project', (
      tester,
    ) async {
      final project = await tester.runAsync(
        () => ProjectRepository(
          db,
          ActivityRepository(db),
        ).create(name: 'Website relaunch', environment: LifeEnvironment.work),
      );
      final id = await seed(tester, 'Book dentist');
      await linkEvents(tester, id, 2, projectId: project, inProject: 1);
      await pumpApp(tester);
      await moveFromDetails(tester, 'Book dentist');
      expect(
        find.text('$removed 2 linked events came along; 1 left its project.'),
        findsOneWidget,
      );
    });

    testWidgets('an event that left its project, from the bulk bar', (
      tester,
    ) async {
      final project = await tester.runAsync(
        () => ProjectRepository(
          db,
          ActivityRepository(db),
        ).create(name: 'Website relaunch', environment: LifeEnvironment.work),
      );
      final a = await seed(tester, 'One');
      await seed(tester, 'Two');
      await linkEvents(tester, a, 1, projectId: project, inProject: 1);
      await pumpApp(tester);
      await moveFromBulkBar(tester, ['One', 'Two']);
      expect(
        find.text(
          'Moved 2 tasks to Personal. Their projects, categories and tags '
          'from the other side were removed. 1 linked event came along and '
          'left its project.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the longest message fits the smallest window at double '
        'text size', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final project = await tester.runAsync(
        () => ProjectRepository(
          db,
          ActivityRepository(db),
        ).create(name: 'Website relaunch', environment: LifeEnvironment.work),
      );
      // (from the bulk bar: its message is the longer one)
      final id = await seed(tester, 'Book dentist');
      final call = await seed(tester, 'Call Alex Doe');
      final brief = await seed(tester, 'Write the brief');
      await linkEvents(tester, id, 3, projectId: project, inProject: 2);
      // Both waited for the brief, which stays: both links go. (It's done,
      // so it is out of the list and neither row is "Blocked": a third row
      // and the chips would push the two off this small list.)
      await tester.runAsync(() async {
        await repo.addDependency(id, brief);
        await repo.addDependency(call, brief);
        await repo.setStatus(brief, TaskStatus.completed);
      });
      await tester.runAsync(
        () => db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                title: const Value('Agenda'),
                environment: LifeEnvironment.work,
                taskId: Value(id),
              ),
            ),
      );
      await pumpApp(tester, size: const Size(1100, 700));
      await moveFromBulkBar(tester, ['Book dentist', 'Call Alex Doe']);
      expect(
        find.text(
          'Moved 2 tasks to Personal. Their projects, categories and tags '
          'from the other side were removed. 3 linked events and 1 note '
          'came along; 2 left their projects. 2 blocked-by links to the '
          'other side were removed.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('no overflow at the minimum window size with busy rows', (
    tester,
  ) async {
    final id = await seed(
      tester,
      'A very long task title that keeps going to test wrapping in a narrow '
      'workspace without any horizontal overflow at all',
      priority: Priority.high,
      due: DateTime.now().add(const Duration(days: 2)),
    );
    final tags = TagRepository(db);
    final tagIds = <String>[];
    for (final name in ['design', 'frontend', 'urgent', 'client', 'acme']) {
      final t = await tester.runAsync(
        () => tags.getOrCreate(name, LifeEnvironment.work),
      );
      tagIds.add(t!.id);
    }
    await tester.runAsync(() => repo.setTags(id, tagIds));
    await pumpApp(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.textContaining('A very long task title'));
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'details panel open');
  });

  group('regressions from PR #21 review', () {
    testWidgets('empty-state "Clear filters" also empties the search box', (
      tester,
    ) async {
      await seed(tester, 'Pay rent');
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('task-search')), 'xyz');
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      expect(find.text('No tasks match these filters'), findsOneWidget);

      // The button in the empty state (the bar has one too).
      await tester.tap(find.widgetWithText(TextButton, 'Clear filters').last);
      await settle(tester);
      expect(find.text('Pay rent'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const Key('task-search')),
      );
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('moving a task clears its category field too', (tester) async {
      final id = await seed(tester, 'Pitch deck');
      await tester.runAsync(
        () => repo.update(id, const TasksCompanion(category: Value('Sales'))),
      );
      await pumpApp(tester);
      await tester.tap(find.text('Pitch deck'));
      await settle(tester);
      await reveal(tester, find.text('Move to Personal'));
      await settle(tester);
      await tester.tap(find.text('Move to Personal'));
      await settle(tester);
      expect(
        find.text('Sales'),
        findsNothing,
        reason: 'field shows no stale text',
      );

      // Focusing and leaving the field must not write "Sales" back.
      final category = find.byWidgetPredicate(
        (w) =>
            w is TextField && w.decoration?.hintText == 'e.g. Sales, Errands',
      );
      await tester.ensureVisible(category);
      await tester.tap(category);
      await settle(tester);
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      final task = (await allTasks(tester)).single;
      expect(task.environment, LifeEnvironment.personal);
      expect(task.category, isNull);
    });
  });

  group('board', () {
    Future<void> openBoard(WidgetTester tester) async {
      await tester.tap(find.bySemanticsLabel('Board'));
      await settle(tester);
    }

    /// Drags [card] onto [target] the way a mouse would.
    Future<void> drag(WidgetTester tester, Finder card, Offset target) async {
      final gesture = await tester.startGesture(tester.getCenter(card));
      await gesture.moveBy(const Offset(0, 12));
      await tester.pump();
      await gesture.moveTo(target);
      await tester.pump();
      await gesture.up();
      await settle(tester);
    }

    testWidgets('shows a column per status with counts', (tester) async {
      await seed(tester, 'Plan sprint');
      await pumpApp(tester);
      await openBoard(tester);
      for (final label in [
        'INBOX',
        'TO DO',
        'IN PROGRESS',
        'WAITING',
        'COMPLETED',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('Plan sprint'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dragging a card to another column changes its status', (
      tester,
    ) async {
      await seed(tester, 'Write tests');
      await pumpApp(tester);
      await openBoard(tester);
      final column = tester.getCenter(find.text('IN PROGRESS'));
      await drag(
        tester,
        find.text('Write tests'),
        column + const Offset(0, 120),
      );
      expect((await allTasks(tester)).single.status, TaskStatus.inProgress);
    });

    testWidgets('dropping on Completed completes the task', (tester) async {
      await seed(tester, 'Ship it');
      await pumpApp(tester);
      await openBoard(tester);
      final column = tester.getCenter(find.text('COMPLETED'));
      await drag(tester, find.text('Ship it'), column + const Offset(0, 120));
      final t = (await allTasks(tester)).single;
      expect(t.status, TaskStatus.completed);
      expect(t.completedAt, isNotNull);
    });

    testWidgets('dragging within a column reorders it', (tester) async {
      // Newest on top: C, B, A.
      await seed(tester, 'Card A');
      await seed(tester, 'Card B');
      await seed(tester, 'Card C');
      await pumpApp(tester);
      await openBoard(tester);
      double y(String t) => tester.getCenter(find.text(t)).dy;
      expect(y('Card C') < y('Card B') && y('Card B') < y('Card A'), isTrue);

      // C below A.
      final below =
          tester.getBottomLeft(find.text('Card A')) + const Offset(0, 40);
      await drag(
        tester,
        find.text('Card C'),
        Offset(tester.getCenter(find.text('Card A')).dx, below.dy),
      );
      expect(y('Card B') < y('Card A') && y('Card A') < y('Card C'), isTrue);
    });

    testWidgets('quick add puts a task straight into a column', (tester) async {
      await pumpApp(tester);
      await openBoard(tester);
      await tester.tap(find.byTooltip('Add to Waiting'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('quick-add-waiting')),
        'Reply from supplier',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      final t = (await allTasks(tester)).single;
      expect(t.title, 'Reply from supplier');
      expect(t.status, TaskStatus.waiting);
    });

    testWidgets('fits the minimum window size with the sidebar open', (
      tester,
    ) async {
      for (final s in TaskStatus.board.take(4)) {
        final id = await seed(
          tester,
          'A long task title for the ${s.label} column that wraps',
          due: DateTime.now(),
        );
        await tester.runAsync(() => repo.setStatus(id, s));
      }
      await pumpApp(tester, size: const Size(1100, 700));
      await openBoard(tester);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('on a narrow window, closing the details closes the panel', (
    tester,
  ) async {
    await seed(tester, 'Narrow task');
    await pumpApp(tester, size: const Size(1100, 700));
    expect(find.byType(MiniCalendar), findsNothing, reason: 'starts closed');
    await tester.tap(find.text('Narrow task'));
    await settle(tester);
    expect(find.byTooltip('Close details'), findsOneWidget);
    await tester.tap(find.byTooltip('Close details'));
    await settle(tester);
    expect(find.byTooltip('Close details'), findsNothing);
    expect(
      find.byType(MiniCalendar),
      findsNothing,
      reason: 'the floating panel closed instead of showing the calendar',
    );
  });

  group('regressions from PR #23 review', () {
    testWidgets('a card can be moved with the keyboard', (tester) async {
      await seed(tester, 'Keyboard card');
      await pumpApp(tester);
      await tester.tap(find.bySemanticsLabel('Board'));
      await settle(tester);
      // Tab to the card, then Shift+F10 for its menu.
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused != null &&
            find
                .descendant(
                  of: find.byWidget(focused.widget),
                  matching: find.text('Keyboard card'),
                )
                .evaluate()
                .isNotEmpty) {
          break;
        }
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
      await tester.tap(find.text('Move to In Progress'));
      await settle(tester);
      expect((await allTasks(tester)).single.status, TaskStatus.inProgress);
    });

    testWidgets('quick add: Enter twice quickly adds one task', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.bySemanticsLabel('Board'));
      await settle(tester);
      await tester.tap(find.byTooltip('Add to To Do'));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('quick-add-todo')), 'Once');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect((await allTasks(tester)).map((t) => t.title), ['Once']);
    });

    testWidgets('a new task hidden by the filters says so', (tester) async {
      await seed(tester, 'Existing');
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('task-search')), 'Existing');
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('add-task-field')),
        'Brand new',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(
        find.textContaining('hidden by the current filters'),
        findsOneWidget,
      );
    });
  });

  group('calendar day card', () {
    Finder inCard(Finder f) =>
        find.descendant(of: find.byKey(const Key('day-tasks')), matching: f);

    testWidgets('shows today split into Work and Personal', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      await seed(tester, 'Client call', due: today);
      await seed(tester, 'Gym', env: LifeEnvironment.personal, due: today);
      await seed(
        tester,
        'Later thing',
        due: today.add(const Duration(days: 3)),
      );
      await pumpApp(tester);
      expect(inCard(find.text('Client call')), findsOneWidget);
      expect(inCard(find.text('Gym')), findsOneWidget);
      expect(inCard(find.text('Later thing')), findsNothing);
      expect(inCard(find.text('WORK')), findsOneWidget);
      expect(inCard(find.text('PERSONAL')), findsOneWidget);
      expect(inCard(find.text('2 open')), findsOneWidget);
    });

    testWidgets('picking a day in the calendar shows that day', (tester) async {
      final now = DateTime.now();
      // A day in the current month that isn't today.
      final other = DateTime(now.year, now.month, now.day == 15 ? 16 : 15);
      await seed(tester, 'Dentist', due: other);
      await pumpApp(tester);
      expect(inCard(find.text('Dentist')), findsNothing);
      // That day is marked as having something due.
      final label = DateFormat.yMMMMd().format(other);
      // The day number's own text joins the label, so match its start.
      final cell = find.bySemanticsLabel(
        RegExp('^${RegExp.escape('$label; Work: 1 open')}'),
      );
      expect(cell, findsOneWidget);
      await tester.tap(cell);
      await settle(tester);
      expect(inCard(find.text('Dentist')), findsOneWidget);
    });

    testWidgets('a task in the card opens its details', (tester) async {
      final now = DateTime.now();
      await seed(
        tester,
        'Pay invoice',
        due: DateTime(now.year, now.month, now.day),
      );
      await pumpApp(tester);
      await tester.tap(inCard(find.text('Pay invoice')));
      await settle(tester);
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
    });
  });

  testWidgets('dialogs opened from the details keep the normal field style', (
    tester,
  ) async {
    await seed(tester, 'Theme check');
    await pumpApp(tester);
    await tester.tap(find.text('Theme check').first);
    await settle(tester);
    // Project: "No project" → "New project…" opens a dialog with a field.
    await tester.tap(find.text('No project').first);
    await settle(tester);
    await tester.tap(find.text('New project…').last);
    await settle(tester);
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(field, findsOneWidget);
    final theme = Theme.of(tester.element(field));
    expect(
      theme.inputDecorationTheme.enabledBorder?.borderSide.style,
      isNot(BorderStyle.none),
      reason: 'the dialog field keeps its normal outline',
    );
    await tester.tap(find.text('Cancel'));
    await settle(tester);
  });

  group('calendar and timeline views', () {
    Future<void> openView(WidgetTester tester, String name) async {
      await tester.tap(find.bySemanticsLabel(name));
      await settle(tester);
    }

    Finder dayNumber(DateTime d) => find.bySemanticsLabel(
      RegExp('^${RegExp.escape(DateFormat.yMMMMd().format(d))}, '),
    );

    testWidgets('a task shows on its day and can be dragged to another', (
      tester,
    ) async {
      final now = DateTime.now();
      // Two days in the current month, away from the edges.
      final from = DateTime(now.year, now.month, 10, 14, 30);
      final to = DateTime(now.year, now.month, 12);
      await seed(tester, 'Move me', due: from);
      await tester.runAsync(() async {
        final id = (await repo.fetch(const TaskQuery())).single.id;
        await repo.update(id, const TasksCompanion(hasDueTime: Value(true)));
      });
      await pumpApp(tester);
      await openView(tester, 'Calendar');
      final chip = find.bySemanticsLabel('Move me').first;
      expect(chip, findsOneWidget);

      final target =
          tester.getCenter(dayNumber(to).first) + const Offset(20, 30);
      final gesture = await tester.startGesture(tester.getCenter(chip));
      await gesture.moveBy(const Offset(0, 12));
      await tester.pump();
      await gesture.moveTo(target);
      await tester.pump();
      await gesture.up();
      await settle(tester);

      var task = (await allTasks(tester)).single;
      expect(
        task.dueAt!.toLocal(),
        DateTime(now.year, now.month, 12, 14, 30),
        reason: 'moved to the 12th, time kept',
      );

      await tester.tap(find.text('Undo'));
      await settle(tester);
      task = (await allTasks(tester)).single;
      expect(task.dueAt!.toLocal(), from, reason: 'Undo puts it back');
    });

    testWidgets('month navigation', (tester) async {
      await pumpApp(tester);
      await openView(tester, 'Calendar');
      final now = DateTime.now();
      expect(find.text(DateFormat('MMMM yyyy').format(now)), findsWidgets);
      // The view's own button (the side panel's calendar has one too).
      await tester.tap(
        find.descendant(
          of: find.byType(TaskCalendar),
          matching: find.byTooltip('Next month'),
        ),
      );
      await settle(tester);
      expect(
        find.text(
          DateFormat('MMMM yyyy').format(DateTime(now.year, now.month + 1)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the timeline draws a bar per dated task', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      await seed(tester, 'Spec work', due: today.add(const Duration(days: 2)));
      await seed(tester, 'No date at all');
      await pumpApp(tester);
      await openView(tester, 'Timeline');
      expect(find.bySemanticsLabel(RegExp('^Spec work, ')), findsOneWidget);
      expect(find.text('No date at all'), findsNothing);
    });

    testWidgets('both views fit the minimum window size', (tester) async {
      final now = DateTime.now();
      for (var i = 0; i < 8; i++) {
        await seed(
          tester,
          'A fairly long task title number $i',
          due: DateTime(now.year, now.month, now.day + (i % 3)),
        );
      }
      await pumpApp(tester, size: const Size(1100, 700));
      await openView(tester, 'Calendar');
      expect(tester.takeException(), isNull, reason: 'calendar');
      await openView(tester, 'Timeline');
      expect(tester.takeException(), isNull, reason: 'timeline');
    });
  });

  testWidgets('on a narrow window, picking a calendar day opens the panel', (
    tester,
  ) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, 10);
    for (var i = 0; i < 4; i++) {
      await seed(tester, 'Busy $i', due: day);
    }
    await pumpApp(tester, size: const Size(1100, 700));
    await tester.tap(find.bySemanticsLabel('Calendar'));
    await settle(tester);
    expect(find.byType(MiniCalendar), findsNothing, reason: 'panel closed');
    // The day's number (or its "+N more" / count, which do the same).
    await tester.tap(
      find.bySemanticsLabel(
        RegExp('^${RegExp.escape(DateFormat.yMMMMd().format(day))}, 4 tasks'),
      ),
    );
    await settle(tester);
    final card = find.byKey(const Key('day-tasks'));
    expect(card, findsOneWidget, reason: 'the panel opened on that day');
    for (var i = 0; i < 4; i++) {
      expect(
        find.descendant(of: card, matching: find.text('Busy $i')),
        findsOneWidget,
      );
    }
  });

  group('regressions from the calendar/timeline review', () {
    testWidgets('a hidden date filter does not show "Clear filters"', (
      tester,
    ) async {
      await seed(
        tester,
        'Late',
        due: DateTime.now().subtract(const Duration(days: 2)),
      );
      await pumpApp(tester);
      await tester.tap(find.text('Date'));
      await settle(tester);
      await tester.tap(find.text('Overdue').last);
      await settle(tester);
      expect(find.text('Clear filters'), findsOneWidget, reason: 'list view');
      await tester.tap(find.bySemanticsLabel('Calendar'));
      await settle(tester);
      expect(find.text('Clear filters'), findsNothing, reason: 'calendar');
    });

    testWidgets('a calendar chip opens with the keyboard', (tester) async {
      final now = DateTime.now();
      await seed(
        tester,
        'Keyboard chip',
        due: DateTime(now.year, now.month, 10),
      );
      await pumpApp(tester);
      await tester.tap(find.bySemanticsLabel('Calendar'));
      await settle(tester);
      var reached = false;
      for (var i = 0; i < 80 && !reached; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focus = FocusManager.instance.primaryFocus?.context;
        reached =
            focus != null &&
            find
                .descendant(
                  of: find.byWidget(focus.widget),
                  matching: find.text('Keyboard chip'),
                )
                .evaluate()
                .isNotEmpty;
      }
      expect(reached, isTrue, reason: 'Tab reaches the chip');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
    });
  });

  group('bulk actions', () {
    Future<void> ctrlTap(WidgetTester tester, String title) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text(title).first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
    }

    testWidgets('Ctrl-click selects; the bar completes them all', (
      tester,
    ) async {
      await seed(tester, 'One');
      await seed(tester, 'Two');
      await seed(tester, 'Three');
      await pumpApp(tester);
      await ctrlTap(tester, 'One');
      await ctrlTap(tester, 'Three');
      expect(find.text('2 selected'), findsOneWidget);
      expect(
        find.byKey(const Key('detail-title')),
        findsNothing,
        reason: 'Ctrl-click selects, it does not open details',
      );
      await tester.tap(find.text('Complete'));
      await settle(tester);
      final byTitle = {for (final t in await allTasks(tester)) t.title: t};
      expect(byTitle['One']!.status, TaskStatus.completed);
      expect(byTitle['Three']!.status, TaskStatus.completed);
      expect(byTitle['Two']!.status, TaskStatus.todo);
      expect(find.byKey(const Key('bulk-bar')), findsNothing);
    });

    testWidgets('Shift-click selects a range; priority with Undo', (
      tester,
    ) async {
      // Newest first in the list: D, C, B, A.
      for (final t in ['A', 'B', 'C', 'D']) {
        await seed(tester, 'Item $t');
      }
      await pumpApp(tester);
      await ctrlTap(tester, 'Item D');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('Item B'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
      expect(find.text('3 selected'), findsOneWidget);

      await tester.tap(find.text('Priority').last);
      await settle(tester);
      await tester.tap(find.text('High').last);
      await settle(tester);
      Map<String, Priority> prio() => {};
      var byTitle = {
        for (final t in await allTasks(tester)) t.title: t.priority,
      };
      expect(byTitle['Item D'], Priority.high);
      expect(byTitle['Item B'], Priority.high);
      expect(byTitle['Item A'], Priority.none);
      prio();
      await tester.tap(find.text('Undo'));
      await settle(tester);
      byTitle = {for (final t in await allTasks(tester)) t.title: t.priority};
      expect(byTitle.values.toSet(), {Priority.none});
    });

    testWidgets('bulk delete asks, then Undo restores', (tester) async {
      await seed(tester, 'Gone 1');
      await seed(tester, 'Gone 2');
      await pumpApp(tester);
      await ctrlTap(tester, 'Gone 1');
      await ctrlTap(tester, 'Gone 2');
      await tester.tap(find.text('Delete…'));
      await settle(tester);
      expect(find.text('Delete 2 tasks?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);
      expect(await allTasks(tester), isEmpty);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(await allTasks(tester), hasLength(2));
    });

    testWidgets('Ctrl+A selects everything shown; Escape clears', (
      tester,
    ) async {
      await seed(tester, 'X');
      await seed(tester, 'Y');
      await pumpApp(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const Key('bulk-bar')), findsNothing);
    });
  });

  group('dependencies', () {
    Future<void> addBlocker(
      WidgetTester tester,
      String task,
      String blocker,
    ) async {
      await tester.tap(find.text(task).first);
      await settle(tester);
      await reveal(tester, find.byKey(const Key('add-dependency')));
      await tester.tap(find.byKey(const Key('add-dependency')));
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(blocker),
        ),
      );
      await settle(tester);
    }

    testWidgets('a blocked task shows it until the blocker is done', (
      tester,
    ) async {
      await seed(tester, 'Write copy');
      await seed(tester, 'Publish page');
      await pumpApp(tester);
      await addBlocker(tester, 'Publish page', 'Write copy');
      expect(find.text('Blocked'), findsOneWidget);
      await reveal(tester, find.byTooltip('Close details'), step: -200);
      await tester.tap(find.byTooltip('Close details'));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Complete Write copy'));
      await settle(tester);
      expect(find.text('Blocked'), findsNothing);
    });

    // The default glass and none at all (the palest card).
    for (final glass in [const AppSettings().glassIntensity, 0.0]) {
      testWidgets('the Blocked label reads in the light theme, in the list '
          'and on the board, and so does the Completed column’s name '
          '(glass $glass)', (tester) async {
        final blocker = await seed(tester, 'Write copy');
        final blocked = await seed(tester, 'Publish page');
        await tester.runAsync(() => repo.addDependency(blocked, blocker));
        await pumpApp(
          tester,
          settings: AppSettings(
            themeMode: AppThemeMode.light,
            glassIntensity: glass,
          ),
        );
        expectReadablePill(tester, 'Blocked');
        await tester.tap(find.bySemanticsLabel('Board'));
        await settle(tester);
        expectReadablePill(tester, 'Blocked');
        expect(
          contrastBehind(tester, find.text('COMPLETED')),
          greaterThanOrEqualTo(4.5),
          reason: 'the Completed column’s name',
        );
      });
    }

    testWidgets('a loop of tasks waiting on each other is refused', (
      tester,
    ) async {
      await seed(tester, 'Egg');
      await seed(tester, 'Chicken');
      await pumpApp(tester);
      await addBlocker(tester, 'Chicken', 'Egg');
      await reveal(tester, find.byTooltip('Close details'), step: -200);
      await tester.tap(find.byTooltip('Close details'));
      await settle(tester);
      await addBlocker(tester, 'Egg', 'Chicken');
      expect(find.textContaining('already waits'), findsOneWidget);
    });
  });

  group('regressions from the bulk review', () {
    testWidgets('Ctrl+A in the search box selects its text, not tasks', (
      tester,
    ) async {
      await seed(tester, 'P');
      await seed(tester, 'Q');
      await pumpApp(tester);
      await tester.enterText(find.byKey(const Key('task-search')), 'abc');
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(find.byKey(const Key('bulk-bar')), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const Key('task-search')),
      );
      expect(field.controller!.selection.textInside('abc'), 'abc');
    });

    testWidgets('click then Shift-click selects the range', (tester) async {
      for (final t in ['A', 'B', 'C']) {
        await seed(tester, 'Row $t');
      }
      await pumpApp(tester);
      await tester.tap(find.text('Row C')); // newest first: C, B, A
      await settle(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('Row A').first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
      expect(find.text('3 selected'), findsOneWidget);
    });

    testWidgets('Ctrl+Space selects the focused task', (tester) async {
      await seed(tester, 'Pick me');
      await pumpApp(tester);
      var reached = false;
      for (var i = 0; i < 40 && !reached; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focus = FocusManager.instance.primaryFocus?.context;
        reached =
            focus != null &&
            find
                .descendant(
                  of: find.byWidget(focus.widget),
                  matching: find.text('Pick me'),
                )
                .evaluate()
                .isNotEmpty;
      }
      expect(reached, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(find.text('1 selected'), findsOneWidget);
    });
  });

  group('repeat and reminders', () {
    Future<void> openDetails(WidgetTester tester, String title) async {
      await tester.tap(find.text(title).first);
      await settle(tester);
    }

    testWidgets('the repeat dialog sets a weekly rule on chosen days', (
      tester,
    ) async {
      final now = DateTime.now();
      await seed(
        tester,
        'Team sync',
        due: DateTime(now.year, now.month, now.day + 1),
      );
      await pumpApp(tester);
      await openDetails(tester, 'Team sync');
      await tester.tap(find.byKey(const Key('repeat-button')));
      await settle(tester);
      await tester.tap(find.text('Mon'));
      await tester.tap(find.text('Wed'));
      await settle(tester);
      expect(
        find.text('Every week on Mon, Wed'),
        findsOneWidget,
        reason: 'live preview',
      );
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(
        find.text('Every week on Mon, Wed'),
        findsOneWidget,
        reason: 'shown in the details',
      );
      final t = (await allTasks(tester)).single;
      expect(t.recurrence, isNotNull);
    });

    testWidgets('a task without dates cannot repeat yet', (tester) async {
      await seed(tester, 'Someday');
      await pumpApp(tester);
      await openDetails(tester, 'Someday');
      expect(find.text('Needs a due date'), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.byKey(const Key('repeat-button')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('a reminder is added from a quick choice and removed', (
      tester,
    ) async {
      final now = DateTime.now();
      final id = await seed(
        tester,
        'Client call',
        due: DateTime(now.year, now.month, now.day + 2, 15),
      );
      await tester.runAsync(
        () => repo.update(id, const TasksCompanion(hasDueTime: Value(true))),
      );
      await pumpApp(tester);
      await openDetails(tester, 'Client call');
      await reveal(tester, find.byKey(const Key('add-reminder')));
      await tester.tap(find.byKey(const Key('add-reminder')));
      await settle(tester);
      await tester.tap(find.text('1 hour before').last);
      await settle(tester);
      expect(find.textContaining('1 hour before'), findsOneWidget);
      final saved = await tester.runAsync(
        () => ReminderRepository(
          db,
          ActivityRepository(db),
        ).watchForTask(id).first,
      );
      expect(
        saved!.single.remindAt.toLocal(),
        DateTime(now.year, now.month, now.day + 2, 14),
      );

      await tester.tap(find.byTooltip('Remove this reminder'));
      await settle(tester);
      expect(find.textContaining('1 hour before'), findsNothing);
    });
  });

  group('regressions from the reminders review', () {
    testWidgets('an undated task gets a reminder via "Pick a date and time"', (
      tester,
    ) async {
      final id = await seed(tester, 'Undated');
      await pumpApp(tester);
      await tester.tap(find.text('Undated').first);
      await settle(tester);
      await reveal(tester, find.byKey(const Key('add-reminder')));
      await tester.tap(find.byKey(const Key('add-reminder')));
      await settle(tester);
      await tester.tap(find.text('Pick a date and time…'));
      await settle(tester);
      await tester.tap(find.text('OK')); // date: tomorrow
      await settle(tester);
      await tester.tap(find.text('OK')); // time: 9:00
      await settle(tester);
      final saved = await tester.runAsync(
        () => ReminderRepository(
          db,
          ActivityRepository(db),
        ).watchForTask(id).first,
      );
      expect(saved, hasLength(1));
      expect(saved!.single.remindAt.toLocal().hour, 9);
    });

    testWidgets('an invalid repeat number blocks Save', (tester) async {
      final now = DateTime.now();
      await seed(
        tester,
        'Repeat me',
        due: DateTime(now.year, now.month, now.day + 1),
      );
      await pumpApp(tester);
      await tester.tap(find.text('Repeat me').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('repeat-button')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('repeat-interval')), '0');
      await settle(tester);
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);
      expect(find.text('1–99'), findsOneWidget);
    });
  });

  group('attachments', () {
    testWidgets('listed with size, counted on the row, removed after asking', (
      tester,
    ) async {
      final id = await seed(tester, 'With file');
      final attachments = AttachmentRepository(
        db,
        () async => Directory('${tmp.path}/attachments'),
      );
      await tester.runAsync(() async {
        final f = File('${tmp.path}/spec.pdf')..writeAsStringSync('x' * 2048);
        await attachments.add(EntityType.task, id, f);
      });
      await pumpApp(tester);
      expect(
        find.text('1'),
        findsWidgets,
        reason: 'paperclip count on the row',
      );
      await tester.tap(find.text('With file').first);
      await settle(tester);
      await reveal(tester, find.byKey(const Key('attach-files')));
      expect(find.textContaining('spec.pdf'), findsOneWidget);
      expect(find.textContaining('2 KB'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove spec.pdf'));
      await settle(tester);
      expect(find.text('Remove “spec.pdf”?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      // Removing deletes the file too, in real time: wait for it rather
      // than a fixed moment (a busy machine takes longer).
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await settle(tester);
        if (find.byTooltip('Remove spec.pdf').evaluate().isEmpty) break;
      }
      expect(
        find.byTooltip('Remove spec.pdf'),
        findsNothing,
        reason: 'the attachment is still listed 5 seconds after removing it',
      );
      // (and nothing said it failed)
      expect(find.textContaining('spec.pdf'), findsNothing);
    });

    testWidgets('a file missing from this computer says so', (tester) async {
      final id = await seed(tester, 'Restored elsewhere');
      final attachments = AttachmentRepository(
        db,
        () async => Directory('${tmp.path}/attachments'),
      );
      await tester.runAsync(() async {
        final f = File('${tmp.path}/notes.txt')..writeAsStringSync('n');
        final a = await attachments.add(EntityType.task, id, f);
        // As after restoring a backup on another computer.
        await (await attachments.fileOf(a)).delete();
      });
      await pumpApp(tester);
      await tester.tap(find.text('Restored elsewhere').first);
      await settle(tester);
      await reveal(tester, find.byKey(const Key('attach-files')));
      expect(find.textContaining('missing'), findsOneWidget);
    });
  });

  group('at double text size in the smallest window', () {
    void doubleText(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('the empty page fits', (tester) async {
      doubleText(tester);
      await pumpApp(tester, size: const Size(1100, 700));
      expect(find.text('Nothing to do yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a busy row, its details and the bulk bar fit', (tester) async {
      doubleText(tester);
      final projectId = await tester.runAsync(
        () => ProjectRepository(db, ActivityRepository(db)).create(
          name: 'Website relaunch with a long project name',
          environment: LifeEnvironment.work,
        ),
      );
      final tags = TagRepository(db);
      final tagIds = <String>[];
      for (final name in ['design', 'frontend', 'urgent', 'client']) {
        final t = await tester.runAsync(
          () => tags.getOrCreate(name, LifeEnvironment.work),
        );
        tagIds.add(t!.id);
      }
      await tester.runAsync(
        () => repo.create(
          title:
              'A very long task title that keeps going to test wrapping at '
              'double text size',
          environment: LifeEnvironment.work,
          priority: Priority.high,
          projectId: projectId,
          // A fixed date in another year: the longest due label ("24 Sept
          // 2031"-style), whatever today is. (The details panel words the
          // date from the system clock, not the clock provider.)
          dueAt: DateTime(2031, 9, 24),
          tagIds: tagIds,
        ),
      );
      await seed(tester, 'Second');
      await pumpApp(tester, size: const Size(1100, 700));
      expect(tester.takeException(), isNull, reason: 'the list');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.textContaining('A very long task title').first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(find.byKey(const Key('bulk-bar')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the bulk bar');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tester.tap(find.textContaining('A very long task title').first);
      await settle(tester);
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      // The whole long title shows: the field grows past three lines
      // rather than hiding words.
      final title = tester
          .renderObjectList(
            find.descendant(
              of: find.byKey(const Key('detail-title')),
              matching: find.byWidgetPredicate((_) => true),
            ),
          )
          .whereType<RenderEditable>()
          .first;
      expect(title.size.height, greaterThan(3 * title.preferredLineHeight));
      expect(tester.takeException(), isNull, reason: 'the details panel');
      await reveal(tester, find.byKey(const Key('attach-files')));
      expect(tester.takeException(), isNull, reason: 'the details, scrolled');
    });

    testWidgets('the details labels never break mid-word', (tester) async {
      doubleText(tester);
      await seed(tester, 'Labelled task');
      await pumpApp(tester, size: const Size(1100, 700));
      await tester.tap(find.text('Labelled task').first);
      await settle(tester);
      final panel = find.byType(RightPanel);
      for (final label in [
        'Status',
        'Priority',
        'Due',
        'Repeats',
        'Start',
        'Estimate',
        'Actual',
        'Project',
        'Category',
        'Tags',
      ]) {
        final text = find.descendant(of: panel, matching: find.text(label));
        await reveal(tester, text);
        final p = tester.renderObject<RenderParagraph>(text);
        // The widest word: narrower than that, a word is split.
        final word = p.getMinIntrinsicWidth(double.infinity);
        expect(
          p.size.width,
          greaterThanOrEqualTo(word),
          reason: '"$label" has ${p.size.width}px but its word needs $word',
        );
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('Focus on this', () {
    // A fixed day and clock: real time never matters.
    final day = DateTime(2026, 5, 4);
    final clock = DateTime(2026, 5, 4, 9);
    const button = Key('focus-on-task');

    Future<void> pumpFocus(
      WidgetTester tester, {
      Size size = const Size(1440, 900),
      AppSettings settings = const AppSettings(),
      FocusRepository Function(AppDatabase db)? focusRepo,
    }) => pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      settings: settings,
      size: size,
      location: '/tasks',
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(day),
        if (focusRepo != null)
          focusRepositoryProvider.overrideWithValue(focusRepo(db)),
      ],
    );

    FocusRepository focus() => FocusRepository(db, clock: () => clock);

    Future<FocusEntry?> running(WidgetTester tester) =>
        tester.runAsync<FocusEntry?>(() => focus().running());

    Future<List<FocusSession>> sessions(WidgetTester tester) async =>
        (await tester.runAsync(() => db.select(db.focusSessions).get()))!;

    Future<void> openDetails(WidgetTester tester, String title) async {
      await tester.tap(find.text(title).first);
      await settle(tester);
    }

    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AppShell)));

    testWidgets('starts a Pomodoro of the set length on the task, with its '
        'side and project, and opens Focus on it', (tester) async {
      final projectId = await tester.runAsync(
        () => ProjectRepository(db, ActivityRepository(db)).create(
          name: 'Website relaunch',
          environment: LifeEnvironment.personal,
        ),
      );
      final id = (await tester.runAsync(
        () => repo.create(
          title: 'Draft the launch plan',
          environment: LifeEnvironment.personal,
          projectId: projectId,
        ),
      ))!;
      await pumpFocus(tester, settings: const AppSettings(pomodoroMinutes: 40));
      await openDetails(tester, 'Draft the launch plan');
      expect(
        tester.widget<GlassIconButton>(find.byKey(button)).tooltip,
        'Focus on this: start a 40m Pomodoro',
      );
      await tester.tap(find.byKey(button));
      await settle(tester);

      final r = (await running(tester))!;
      expect(r.session.taskId, id);
      expect(r.session.projectId, projectId);
      expect(r.session.environment, LifeEnvironment.personal);
      expect(r.session.mode, FocusMode.pomodoro);
      expect(r.session.plannedMinutes, 40);
      expect(r.session.startedAt, clock);
      // On the Focus page, the session on that task; the details stay
      // with the Tasks page.
      expect(find.byKey(const Key('focus-page')), findsOneWidget);
      expect(find.byKey(const Key('detail-title')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('focus-running-task'))).data,
        'Draft the launch plan',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('focus-clock'))).data,
        '40:00',
      );
      expect(
        find.text('Focus started: Pomodoro, 40m on “Draft the launch plan”.'),
        findsOneWidget,
      );
    });

    testWidgets('on a narrow window the floating details close, so they '
        'do not cover the timer', (tester) async {
      await seed(tester, 'Draft the launch plan');
      await pumpFocus(tester, size: const Size(1100, 700));
      await openDetails(tester, 'Draft the launch plan');
      expect(container(tester).read(panelOverlayProvider), isTrue);
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(find.byKey(const Key('focus-page')), findsOneWidget);
      expect(container(tester).read(panelOverlayProvider), isFalse);
      expect(find.byKey(const Key('detail-title')), findsNothing);
    });

    testWidgets('the keyboard reaches it: Enter starts', (tester) async {
      await seed(tester, 'Draft the launch plan');
      await pumpFocus(tester);
      await openDetails(tester, 'Draft the launch plan');
      // The button's own focus (the InkWell's) takes Enter.
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(button),
            matching: find.byType(FocusRing),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(await running(tester), isNotNull);
      expect(find.byKey(const Key('focus-page')), findsOneWidget);
    });

    testWidgets('with a session already open (paused), none is started: it '
        'says which task it is on and offers to open Focus', (tester) async {
      final other = await seed(tester, 'Weekly review');
      await seed(tester, 'Draft the launch plan');
      // Started once the app is up (one open at launch is asked about).
      await pumpFocus(tester);
      final open = (await tester.runAsync(
        () => focus().start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          taskId: other,
          env: LifeEnvironment.work,
        ),
      ))!;
      await tester.runAsync(() => focus().pause(open));
      await settle(tester);
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await settle(tester);

      final all = await sessions(tester);
      expect(all, hasLength(1));
      expect(all.single.id, open);
      expect(
        find.text(
          'Focus is already paused on “Weekly review”. Stop it on the Focus '
          'page first.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('focus-page')), findsNothing);
      await tester.tap(find.text('Open Focus'));
      await settle(tester);
      expect(find.byKey(const Key('focus-page')), findsOneWidget);
    });

    testWidgets('a completed or archived task: the button is off and says '
        'why', (tester) async {
      final id = await seed(tester, 'Draft the launch plan');
      await pumpFocus(tester);
      await openDetails(tester, 'Draft the launch plan');
      await tester.runAsync(() => repo.setStatus(id, TaskStatus.completed));
      await settle(tester);
      var b = tester.widget<GlassIconButton>(find.byKey(button));
      expect(b.onPressed, isNull);
      expect(b.tooltip, 'Completed: reopen it to focus on it');
      await tester.tap(find.byKey(button), warnIfMissed: false);
      await settle(tester);
      expect(await sessions(tester), isEmpty);

      await tester.runAsync(() => repo.setStatus(id, TaskStatus.archived));
      await settle(tester);
      b = tester.widget<GlassIconButton>(find.byKey(button));
      expect(b.onPressed, isNull);
      expect(b.tooltip, 'Archived: unarchive it to focus on it');
    });

    testWidgets('a task deleted just before the press: says so and stays', (
      tester,
    ) async {
      final id = await seed(tester, 'Draft the launch plan');
      await pumpFocus(
        tester,
        focusRepo: (db) => _FocusRepoWithHook(
          db,
          clock: () => clock,
          beforeStart: () => repo.softDelete([id]),
        ),
      );
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(await sessions(tester), isEmpty);
      expect(
        find.text(
          'That task was deleted. Pick another or focus without a task.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('focus-page')), findsNothing);
    });

    testWidgets('a start that fails shows the error, stays, and leaves the '
        'Focus set-up as it was', (tester) async {
      await seed(tester, 'Draft the launch plan');
      await pumpFocus(
        tester,
        focusRepo: (db) => _FocusRepoWithHook(
          db,
          clock: () => clock,
          beforeStart: () async => throw StateError('the database is locked'),
        ),
      );
      // A mode other than the Pomodoro the button picks, so the check
      // below can fail.
      container(tester)
          .read(focusSetupProvider.notifier)
          .set((s) => s.copyWith(mode: FocusMode.stopwatch));
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(await sessions(tester), isEmpty);
      expect(
        find.textContaining(
          "Couldn't start the session: Bad state: the "
          'database is locked.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('focus-page')), findsNothing);
      final after = container(tester).read(focusSetupProvider);
      expect(after.task, isNull);
      expect(after.mode, FocusMode.stopwatch);
    });

    testWidgets('a start that fails for another reason keeps the task the '
        'Focus set-up already had', (tester) async {
      final id = await seed(tester, 'Draft the launch plan');
      final task = (await tester.runAsync(() => repo.getTask(id)))!;
      await pumpFocus(
        tester,
        focusRepo: (db) => _FocusRepoWithHook(
          db,
          clock: () => clock,
          beforeStart: () async => throw StateError('the database is locked'),
        ),
      );
      container(tester)
          .read(focusSetupProvider.notifier)
          .set((s) => s.copyWith(mode: FocusMode.stopwatch, task: () => task));
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(await sessions(tester), isEmpty);
      final after = container(tester).read(focusSetupProvider);
      expect(after.task?.id, id, reason: 'the task still exists');
      expect(after.mode, FocusMode.stopwatch);
    });

    testWidgets('a task deleted just before the press does not come back '
        'into the Focus set-up that had it', (tester) async {
      final id = await seed(tester, 'Draft the launch plan');
      final task = (await tester.runAsync(() => repo.getTask(id)))!;
      await pumpFocus(
        tester,
        focusRepo: (db) => _FocusRepoWithHook(
          db,
          clock: () => clock,
          beforeStart: () => repo.softDelete([id]),
        ),
      );
      container(tester)
          .read(focusSetupProvider.notifier)
          .set((s) => s.copyWith(mode: FocusMode.stopwatch, task: () => task));
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(await sessions(tester), isEmpty);
      final after = container(tester).read(focusSetupProvider);
      expect(after.task, isNull);
      expect(after.mode, FocusMode.stopwatch);
    });

    testWidgets('two presses in the same frame start one session, say so '
        'once, and keep the task in the Focus set-up', (tester) async {
      final id = await seed(tester, 'Draft the launch plan');
      await pumpFocus(tester, settings: const AppSettings(pomodoroMinutes: 25));
      await openDetails(tester, 'Draft the launch plan');
      await tester.tap(find.byKey(button));
      await tester.tap(find.byKey(button));
      await settle(tester);
      final all = await sessions(tester);
      expect(all, hasLength(1));
      expect(all.single.taskId, id);
      expect(
        find.text('Focus started: Pomodoro, 25m on “Draft the launch plan”.'),
        findsOneWidget,
      );
      expect(find.textContaining('already running'), findsNothing);
      expect(container(tester).read(focusSetupProvider).task?.id, id);
    });

    testWidgets('a second start while the first is still on its way is '
        'ignored (the menu goes the same way)', (tester) async {
      final id = await seed(tester, 'Draft the launch plan');
      final task = (await tester.runAsync(() => repo.getTask(id)))!;
      await pumpFocus(tester);
      final context = tester.element(find.byType(AppShell));
      var opened = 0;
      final first = FocusActions.of(
        context,
      ).startOn(task, openFocus: () => opened++);
      final second = FocusActions.of(
        context,
      ).startOn(task, openFocus: () => opened++);
      await settle(tester);
      expect(await tester.runAsync(() => Future.wait([first, second])), [
        isTrue,
        isFalse,
      ]);
      expect(opened, 1);
      expect(await sessions(tester), hasLength(1));
      expect(find.textContaining('already running'), findsNothing);
      expect(container(tester).read(focusSetupProvider).task?.id, id);
    });

    testWidgets('the right-click menu offers it on an open task, not on a '
        'completed one', (tester) async {
      final done = await seed(tester, 'Old report');
      await tester.runAsync(() => repo.setStatus(done, TaskStatus.completed));
      await seed(tester, 'Draft the launch plan');
      await pumpFocus(tester, settings: const AppSettings(pomodoroMinutes: 30));
      // A completed task: not offered.
      await tester.tap(find.byKey(const Key('show-completed')));
      await settle(tester);
      await tester.tap(
        find.text('Old report').first,
        buttons: kSecondaryMouseButton,
      );
      await settle(tester);
      expect(find.text('Focus on this'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);

      await tester.tap(
        find.text('Draft the launch plan').first,
        buttons: kSecondaryMouseButton,
      );
      await settle(tester);
      await tester.tap(find.text('Focus on this'));
      await settle(tester);
      expect((await running(tester))!.session.plannedMinutes, 30);
      expect(find.byKey(const Key('focus-page')), findsOneWidget);
    });

    testWidgets('the panel and the "already open" message fit the smallest '
        'window at double text size', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const long =
          'Prepare the quarterly planning workshop materials for the whole '
          'regional team, with the budget appendix and the speaker notes';
      final other = await seed(tester, long, env: LifeEnvironment.personal);
      await seed(
        tester,
        'Draft the launch plan',
        env: LifeEnvironment.personal,
      );
      await pumpFocus(tester, size: const Size(1100, 700));
      await tester.runAsync(
        () => focus().start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          taskId: other,
          env: LifeEnvironment.personal,
        ),
      );
      await settle(tester);
      await openDetails(tester, 'Draft the launch plan');
      expect(find.byKey(button), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the panel');
      await tester.tap(find.byKey(button));
      await settle(tester);
      expect(find.text('Open Focus'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the message');
    });
  });

  group('Focused time beside the estimate', () {
    // A fixed day and clock: real time never matters.
    final day = DateTime(2026, 5, 4);
    final clock = DateTime(2026, 5, 4, 15);
    const row = Key('task-focused');
    const figure = Key('task-focused-figure');
    const over = Key('task-focused-over');
    const now = Key('task-focused-now');
    const meter = Key('task-focused-meter');

    Future<void> pumpFocus(
      WidgetTester tester, {
      Size size = const Size(1440, 900),
    }) => pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: size,
      location: '/tasks',
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(day),
      ],
    );

    FocusRepository focus() => FocusRepository(db, clock: () => clock);

    /// A task with [estimate] minutes estimated and [actual] typed.
    Future<String> task(
      WidgetTester tester,
      String title, {
      int? estimate,
      int? actual,
    }) async {
      final id = await seed(tester, title);
      await tester.runAsync(
        () => repo.update(
          id,
          TasksCompanion(
            estimatedMinutes: Value(estimate),
            actualMinutes: Value(actual),
          ),
        ),
      );
      return id;
    }

    /// A finished session on [taskId]: [minutes] focused, with [paused]
    /// minutes of pause, ended an hour before the clock.
    Future<void> finished(
      WidgetTester tester,
      String? taskId,
      int minutes, {
      int paused = 0,
    }) => tester.runAsync(() async {
      final end = clock.subtract(const Duration(hours: 1));
      await db
          .into(db.focusSessions)
          .insert(
            FocusSessionsCompanion.insert(
              environment: LifeEnvironment.work,
              taskId: Value(taskId),
              startedAt: end.subtract(Duration(minutes: minutes + paused)),
              endedAt: Value(end),
              pausedSeconds: Value(paused * 60),
            ),
          );
    });

    Future<void> openDetails(WidgetTester tester, String title) async {
      await tester.tap(find.text(title).first);
      await settle(tester);
    }

    String text(WidgetTester tester, Key key) =>
        tester.widget<Text>(find.byKey(key)).data!;

    testWidgets('with an estimate: "Focused 1h 10m of 2h", a meter, read '
        'as one sentence', (tester) async {
      final semantics = tester.ensureSemantics();
      final id = await task(tester, 'Website relaunch', estimate: 120);
      await finished(tester, id, 25);
      await finished(tester, id, 45, paused: 15);
      await finished(tester, null, 50); // no task: not counted
      await pumpFocus(tester);
      await openDetails(tester, 'Website relaunch');

      expect(text(tester, figure), '1h 10m of 2h');
      expect(find.byKey(over), findsNothing);
      expect(find.byKey(now), findsNothing);
      expect(find.byKey(meter), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(row), matching: find.text('Focused')),
        findsOneWidget,
      );
      // Bold, never light.
      final style = tester.widget<Text>(find.byKey(figure)).style!;
      expect(style.fontWeight!.value, greaterThanOrEqualTo(700));
      expect(find.bySemanticsLabel('Focused 1h 10m of 2h'), findsOneWidget);
      final tip = tester.widget<Tooltip>(
        find.descendant(of: find.byKey(row), matching: find.byType(Tooltip)),
      );
      expect(tip.message, contains('Actual'));
      semantics.dispose();
    });

    testWidgets('without an estimate: the figure alone, no meter', (
      tester,
    ) async {
      final id = await task(tester, 'Website relaunch');
      await finished(tester, id, 70);
      await pumpFocus(tester);
      await openDetails(tester, 'Website relaunch');
      expect(text(tester, figure), '1h 10m');
      expect(find.byKey(meter), findsNothing);
    });

    testWidgets('over the estimate: says by how much, in the warning text '
        'colour', (tester) async {
      final semantics = tester.ensureSemantics();
      final id = await task(tester, 'Website relaunch', estimate: 120);
      await finished(tester, id, 150);
      await pumpFocus(tester);
      await openDetails(tester, 'Website relaunch');
      expect(text(tester, figure), '2h 30m of 2h');
      expect(text(tester, over), '30m over');
      final g = tester.element(find.byKey(over)).glass;
      expect(
        tester.widget<Text>(find.byKey(over)).style!.color,
        AppPalette.warningText(isDark: g.isDark),
      );
      expect(
        find.bySemanticsLabel('Focused 2h 30m of 2h, 30m over'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('no focus time: no row at all, not even "0m"', (tester) async {
      final other = await task(tester, 'Plan the move');
      await task(tester, 'Website relaunch', estimate: 120);
      await finished(tester, other, 30); // another task's
      await pumpFocus(tester);
      await openDetails(tester, 'Website relaunch');
      expect(find.byKey(const Key('estimate')), findsOneWidget);
      expect(find.byKey(row), findsNothing);
      expect(find.text('0m'), findsNothing);
    });

    testWidgets('a session finishing updates the row without reopening the '
        'panel, and leaves the typed Actual alone', (tester) async {
      final id = await task(
        tester,
        'Website relaunch',
        estimate: 120,
        actual: 45,
      );
      await finished(tester, id, 30);
      await pumpFocus(tester);
      await openDetails(tester, 'Website relaunch');
      expect(text(tester, figure), '30m of 2h');

      // A session on the task, started 40 minutes before the clock.
      final open = (await tester.runAsync(
        () =>
            FocusRepository(
              db,
              clock: () => clock.subtract(const Duration(minutes: 40)),
            ).start(
              mode: FocusMode.stopwatch,
              taskId: id,
              env: LifeEnvironment.work,
            ),
      ))!;
      await settle(tester);
      expect(text(tester, figure), '30m of 2h', reason: 'not until it stops');
      expect(text(tester, now), 'focusing now');

      await tester.runAsync(() => focus().stop(open));
      await settle(tester);
      expect(text(tester, figure), '1h 10m of 2h');
      expect(find.byKey(now), findsNothing);
      // The typed Actual is the user's: unchanged, stored and shown.
      expect((await allTasks(tester)).single.actualMinutes, 45);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('actual')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '45m',
      );
    });

    testWidgets('a failed read says so and offers to try again', (
      tester,
    ) async {
      final id = await task(tester, 'Website relaunch', estimate: 120);
      await finished(tester, id, 30);
      final failing = _FailingTaskFocusRepo(db, clock: () => clock);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [
          focusClockProvider.overrideWithValue(() => clock),
          todayProvider.overrideWithValue(day),
          focusRepositoryProvider.overrideWithValue(failing),
        ],
      );
      await openDetails(tester, 'Website relaunch');
      expect(find.text("Couldn't add up the focus time."), findsOneWidget);
      expect(find.byKey(figure), findsNothing);
      failing.fail = false;
      await tester.tap(find.byKey(const Key('task-focused-retry')));
      await settle(tester);
      expect(text(tester, figure), '30m of 2h');
    });

    testWidgets('completed and archived tasks still show it', (tester) async {
      final id = await task(tester, 'Website relaunch', estimate: 60);
      await finished(tester, id, 40);
      await tester.runAsync(() => repo.setStatus(id, TaskStatus.completed));
      await pumpFocus(tester);
      await tester.tap(find.byKey(const Key('show-completed')));
      await settle(tester);
      await openDetails(tester, 'Website relaunch');
      expect(text(tester, figure), '40m of 1h');
      await tester.runAsync(() => repo.setStatus(id, TaskStatus.archived));
      await settle(tester);
      expect(text(tester, figure), '40m of 1h');
    });

    testWidgets('fits the smallest window at double text size, over the '
        'estimate and focusing now', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const long =
          'Prepare the quarterly planning workshop materials for the whole '
          'regional team, with the budget appendix and the speaker notes';
      final id = await task(tester, long, estimate: 95);
      await finished(tester, id, 23 * 60 + 59);
      await pumpFocus(tester, size: const Size(1100, 700));
      await tester.runAsync(
        () => focus().start(
          mode: FocusMode.stopwatch,
          taskId: id,
          env: LifeEnvironment.work,
        ),
      );
      await settle(tester);
      await openDetails(tester, long);
      await reveal(tester, find.byKey(row));
      expect(text(tester, figure), '23h 59m of 1h 35m');
      expect(text(tester, over), '22h 24m over');
      expect(find.byKey(now), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

/// A focus repository that runs [beforeStart] first: a task deleted, or the
/// database failing, at the moment a session starts.
class _FocusRepoWithHook extends FocusRepository {
  _FocusRepoWithHook(super.db, {super.clock, required this.beforeStart});

  final Future<void> Function() beforeStart;

  @override
  Future<String> start({
    required FocusMode mode,
    int? plannedMinutes,
    String? taskId,
    required LifeEnvironment env,
  }) async {
    await beforeStart();
    return super.start(
      mode: mode,
      plannedMinutes: plannedMinutes,
      taskId: taskId,
      env: env,
    );
  }
}

/// A focus repository whose task total fails to read while [fail] is set.
class _FailingTaskFocusRepo extends FocusRepository {
  _FailingTaskFocusRepo(super.db, {super.clock});

  bool fail = true;

  @override
  Stream<Duration> watchTaskFocus(String taskId) => fail
      ? Stream.error(StateError('the database is locked'))
      : super.watchTaskFocus(taskId);
}
