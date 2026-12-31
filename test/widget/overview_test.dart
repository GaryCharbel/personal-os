import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/overview/application/briefing.dart';
import 'package:personal_os/features/overview/presentation/overview_screen.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';
import 'package:personal_os/services/bootstrap_config.dart';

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
    tmp = await Directory.systemTemp.createTemp('pos_overview_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  String tile(WidgetTester tester, String key) {
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .toList();
    return texts.join(' | ');
  }

  testWidgets('opens on the Overview with a greeting and the date', (
    tester,
  ) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      settings: const AppSettings(userName: 'Sam  Smith'),
    );
    // First name only, so it fits.
    expect(find.textContaining(', Sam.'), findsOneWidget);
    expect(find.byKey(const Key('overview-date')), findsOneWidget);
    expect(find.byKey(const Key('overview-capture')), findsOneWidget);
  });

  for (final glass in [const AppSettings().glassIntensity, 0.0]) {
    testWidgets('the date in the page header reads straight on the light '
        'page, with no card behind it (glass $glass)', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: AppSettings(
          themeMode: AppThemeMode.light,
          glassIntensity: glass,
        ),
      );
      final pill = find.byKey(const Key('overview-date'));
      expect(tester.widget<Pill>(pill).onCard, isFalse);
      // Against the page and its tint under every glow at full strength.
      expectReadablePill(tester, tester.widget<Pill>(pill).label, within: pill);
    });
  }

  testWidgets('the default name is left out of the greeting', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    expect(find.textContaining(', You.'), findsNothing);
    expect(find.textContaining(RegExp(r'^Good \w+\.$')), findsOneWidget);
  });

  testWidgets("today's numbers", (tester) async {
    final now = DateTime.now();
    final done = await repo.create(
      title: 'Done',
      environment: LifeEnvironment.work,
      dueAt: now,
    );
    await repo.toggleComplete(done);
    await repo.create(
      title: 'Due today',
      environment: LifeEnvironment.work,
      // (no time: one at 23:00 is overdue, not remaining, in the last hour
      // of the day)
      dueAt: DateTime(now.year, now.month, now.day),
    );
    await repo.create(
      title: 'Late',
      environment: LifeEnvironment.work,
      dueAt: now.subtract(const Duration(days: 3)),
    );
    await repo.create(title: 'Someday', environment: LifeEnvironment.work);
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    expect(tile(tester, 'tile-completed'), contains('1'));
    expect(tile(tester, 'tile-remaining'), contains('1'));
    expect(tile(tester, 'tile-overdue'), contains('1'));
    expect(tile(tester, 'tile-percent'), contains('33%'));
    expect(tile(tester, 'tile-percent'), contains('1 of 3'));
  });

  testWidgets('next reminder shows its time and title', (tester) async {
    final reminders = ReminderRepository(db, ActivityRepository(db));
    await reminders.create(
      title: 'Call the bank',
      environment: LifeEnvironment.work,
      remindAt: DateTime.now().add(const Duration(hours: 2)),
    );
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    expect(tile(tester, 'tile-next-reminder'), contains('Call the bank'));
  });

  testWidgets('typing in the capture field opens the box pre-filled', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    await tester.enterText(
      find.byKey(const Key('overview-capture')),
      'Plan the trip tomorrow',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('capture-field')),
    );
    expect(field.controller!.text, 'Plan the trip tomorrow');
    expect(find.byKey(const Key('capture-preview')), findsOneWidget);
    // Confirming adds it, and clears the Overview's field for the next one.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('overview-capture')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('fits the smallest window', (tester) async {
    await repo.create(
      title: 'x',
      environment: LifeEnvironment.work,
      dueAt: DateTime.now(),
    );
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
    );
    expect(tester.takeException(), isNull);
    expect(dayKey(DateTime.now()), isNotEmpty);
  });

  group('review regressions', () {
    testWidgets('the next reminder follows the Work/Personal view', (
      tester,
    ) async {
      final reminders = ReminderRepository(db, ActivityRepository(db));
      await reminders.create(
        title: 'Dentist',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().add(const Duration(hours: 1)),
      );
      await reminders.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        remindAt: DateTime.now().add(const Duration(hours: 3)),
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      expect(tile(tester, 'tile-next-reminder'), contains('Dentist'));
      await tester.tap(find.text('WORK').first);
      await settleApp(tester);
      expect(tile(tester, 'tile-next-reminder'), contains('Standup'));
    });

    testWidgets('cancelling the box keeps what was typed; the cursor is at '
        'the end', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await tester.enterText(
        find.byKey(const Key('overview-capture')),
        'Long thought',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      final box = tester
          .widget<TextField>(find.byKey(const Key('capture-field')))
          .controller!;
      expect(box.selection, const TextSelection.collapsed(offset: 12));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('overview-capture')))
            .controller!
            .text,
        'Long thought',
      );
    });
  });

  group('layout', () {
    testWidgets('the greeting is not cut off when there is room', (
      tester,
    ) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        // Test fonts draw every glyph as a wide block: keep it short and
        // the window wide so it fits when the title gets its full room
        // (before the fix it was capped at half and cut off anyway).
        settings: const AppSettings(userName: 'Al'),
        size: const Size(1800, 900),
      );
      final title = find.textContaining(', Al.');
      expect(title, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: 'not ellipsized');
    });

    testWidgets('tiles in a row match in height; the last row fills', (
      tester,
    ) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
        // Pinned so the row layout the test relies on (3 + 2) can't shift.
        settings: const AppSettings(sidebarCollapsed: false),
      );
      final next = tester.getRect(find.byKey(const Key('tile-next-reminder')));
      final work = tester.getRect(find.byKey(const Key('tile-percent')));
      final all = tester.getRect(find.byKey(const Key('today-tiles')));
      expect(next.top, work.top, reason: 'same row');
      expect(next.height, work.height);
      expect(next.left, closeTo(all.left, 0.5));
      expect(work.right, closeTo(all.right, 0.5), reason: 'row fills width');
    });
  });

  for (final scale in [1.5, 2.0]) {
    testWidgets('at text size x$scale the tile labels are whole', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
      );
      expect(tester.takeException(), isNull);
      for (final (key, label) in [
        ('tile-completed', 'Completed today'),
        ('tile-remaining', 'Remaining today'),
        ('tile-overdue', 'Overdue'),
        ('tile-next-reminder', 'Next reminder'),
        ('tile-percent', 'Today’s work'),
      ]) {
        final p = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.byKey(Key(key)), matching: find.text(label)),
        );
        expect(p.didExceedMaxLines, isFalse, reason: '"$label" is cut short');
        expect(
          p.size.height,
          greaterThanOrEqualTo(p.getMaxIntrinsicHeight(p.size.width)),
          reason: '"$label" is squeezed',
        );
      }
    });
  }

  testWidgets('wider: tiles stay balanced (3 + 2, not 4 + 1)', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      settings: const AppSettings(sidebarCollapsed: true),
    );
    final first = tester.getRect(find.byKey(const Key('tile-completed')));
    final fourth = tester.getRect(find.byKey(const Key('tile-next-reminder')));
    expect(fourth.top, greaterThan(first.top), reason: '4th starts row 2');
  });

  testWidgets('the Tasks header fits the smallest window; info icon follows '
      'the title', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      location: '/tasks',
    );
    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('Tasks').last);
    final info = tester.getRect(find.byIcon(Icons.info_outline_rounded).first);
    expect(info.left, closeTo(title.right + 8, 1));
  });

  group("today's schedule", () {
    testWidgets('nothing today: says so', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      expect(find.byKey(const Key('schedule-empty')), findsOneWidget);
    });

    testWidgets('timed tasks and reminders in order; a task opens', (
      tester,
    ) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      await repo.create(
        title: 'Late meeting prep',
        environment: LifeEnvironment.work,
        dueAt: day.add(const Duration(hours: 23)),
        hasDueTime: true,
      );
      await ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Night stretch',
        environment: LifeEnvironment.work,
        remindAt: day.add(const Duration(hours: 23, minutes: 30)),
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      final schedule = find.byKey(const Key('today-schedule'));
      final prep = find.descendant(
        of: schedule,
        matching: find.text('Late meeting prep'),
      );
      final stretch = find.descendant(
        of: schedule,
        matching: find.text('Night stretch'),
      );
      expect(prep, findsOneWidget);
      expect(stretch, findsOneWidget);
      expect(
        tester.getTopLeft(prep).dy < tester.getTopLeft(stretch).dy,
        isTrue,
        reason: 'in time order',
      );
      await tester.tap(prep);
      await settleApp(tester);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });
  });

  // The default glass and none at all (the palest card).
  for (final glass in [const AppSettings().glassIntensity, 0.0]) {
    testWidgets('a missed reminder’s label reads in the light theme '
        '(glass $glass)', (tester) async {
      final now = DateTime(2026, 3, 10, 14);
      await ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Call the bank',
        environment: LifeEnvironment.work,
        remindAt: DateTime(2026, 3, 10, 9),
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: AppSettings(
          themeMode: AppThemeMode.light,
          glassIntensity: glass,
        ),
        overrides: [nowProvider.overrideWithValue(now)],
      );
      final missed = find.descendant(
        of: find.byKey(const Key('today-schedule')),
        matching: find.text('Missed'),
      );
      expect(missed, findsOneWidget);
      expect(contrastBehind(tester, missed), greaterThanOrEqualTo(4.5));
    });
  }

  group('schedule (review regressions)', () {
    testWidgets('updates when a task changes after the page is open', (
      tester,
    ) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      final id = await repo.create(
        title: 'Evening review',
        environment: LifeEnvironment.work,
        dueAt: day.add(const Duration(hours: 23)),
        hasDueTime: true,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      final schedule = find.byKey(const Key('today-schedule'));
      expect(
        find.descendant(of: schedule, matching: find.text('Evening review')),
        findsOneWidget,
      );
      // A second change: a new task, then a rename.
      await repo.create(
        title: 'Late call',
        environment: LifeEnvironment.work,
        dueAt: day.add(const Duration(hours: 22)),
        hasDueTime: true,
      );
      await repo.update(id, const TasksCompanion(title: Value('Renamed')));
      await settleApp(tester);
      expect(
        find.descendant(of: schedule, matching: find.text('Late call')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: schedule, matching: find.text('Renamed')),
        findsOneWidget,
      );
    });

    testWidgets("a completed task's pending reminder is not listed", (
      tester,
    ) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      final taskId = await repo.create(
        title: 'Pay rent',
        environment: LifeEnvironment.work,
        dueAt: day.add(const Duration(days: 2)),
      );
      await ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Pay rent',
        environment: LifeEnvironment.work,
        remindAt: day.add(const Duration(hours: 23, minutes: 50)),
        taskId: taskId,
      );
      await repo.toggleComplete(taskId);
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      expect(find.byKey(const Key('schedule-empty')), findsOneWidget);
    });
  });

  group('priority tasks and the coming week', () {
    /// The Overview is a lazily built list: scroll it until [finder] is
    /// built and visible.
    Future<void> reveal(WidgetTester tester, Finder finder) =>
        tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find
              .ancestor(
                of: find.byKey(const Key('today-tiles')),
                matching: find.byType(Scrollable),
              )
              .first,
        );

    testWidgets('nothing pressing / nothing this week: says so', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(const Key('priority-empty')));
      expect(find.byKey(const Key('priority-empty')), findsOneWidget);
      await reveal(tester, find.byKey(const Key('upcoming-empty')));
      expect(find.byKey(const Key('upcoming-empty')), findsOneWidget);
    });

    testWidgets('complete, change the priority and the deadline in place', (
      tester,
    ) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final id = await repo.create(
        title: 'Ship the build',
        environment: LifeEnvironment.work,
        dueAt: today,
        priority: Priority.low,
      );
      final other = await repo.create(
        title: 'Reply to email',
        environment: LifeEnvironment.work,
        dueAt: today,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(ValueKey('priority-level-$id')));
      final section = find.byKey(const Key('priority-tasks'));
      expect(
        find.descendant(of: section, matching: find.text('Ship the build')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(ValueKey('priority-level-$id')));
      await settleApp(tester);
      await tester.tap(find.text('Critical').last);
      await settleApp(tester);
      expect((await repo.getTask(id))!.priority, Priority.critical);

      await tester.tap(find.byKey(ValueKey('priority-due-$id')));
      await settleApp(tester);
      await tester.tap(find.text('Tomorrow').last);
      await settleApp(tester);
      final due = (await repo.getTask(id))!.dueAt!.toLocal();
      expect(
        DateTime(due.year, due.month, due.day),
        today.add(const Duration(days: 1)),
      );
      // Moved out of today and into the coming week.
      await reveal(tester, find.byKey(ValueKey('upcoming-$id')));
      expect(find.byKey(ValueKey('upcoming-$id')), findsOneWidget);

      await reveal(tester, find.byKey(ValueKey('priority-complete-$other')));
      await tester.tap(find.byKey(ValueKey('priority-complete-$other')));
      await settleApp(tester);
      expect((await repo.getTask(other))!.status, TaskStatus.completed);
      await reveal(tester, find.byKey(const Key('priority-empty')));
      expect(find.byKey(const Key('priority-empty')), findsOneWidget);
    });

    testWidgets('fits the smallest window with everything filled in', (
      tester,
    ) async {
      final now = DateTime.now();
      for (var i = 0; i < 5; i++) {
        await repo.create(
          title: 'A long task title number $i that has to ellipsize nicely',
          environment: LifeEnvironment.work,
          dueAt: now.add(Duration(days: i)),
          priority: Priority.high,
        );
      }
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('priority & week (review regressions)', () {
    Future<void> reveal(WidgetTester tester, Finder finder) =>
        tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find
              .ancestor(
                of: find.byKey(const Key('today-tiles')),
                matching: find.byType(Scrollable),
              )
              .first,
        );

    testWidgets('moving a timed task to tomorrow keeps its time', (
      tester,
    ) async {
      final now = DateTime.now();
      final at = DateTime(now.year, now.month, now.day, 23, 45);
      final id = await repo.create(
        title: 'Late call',
        environment: LifeEnvironment.work,
        dueAt: at,
        hasDueTime: true,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(ValueKey('priority-due-$id')));
      await tester.tap(find.byKey(ValueKey('priority-due-$id')));
      await settleApp(tester);
      await tester.tap(find.text('Tomorrow').last);
      await settleApp(tester);
      final t = (await repo.getTask(id))!;
      final due = t.dueAt!.toLocal();
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      expect(
        (due.year, due.month, due.day),
        (tomorrow.year, tomorrow.month, tomorrow.day),
      );
      expect((due.hour, due.minute, t.hasDueTime), (23, 45, true));
    });

    testWidgets("a repeating task's deadline chip opens its details", (
      tester,
    ) async {
      final id = await repo.create(
        title: 'Daily standup',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now(),
        recurrence: RecurrenceRule.daily,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(ValueKey('priority-due-$id')));
      await tester.tap(find.byKey(ValueKey('priority-due-$id')));
      await settleApp(tester);
      expect(find.text('Tomorrow'), findsNothing, reason: 'no quick menu');
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });

    testWidgets('a busy day shows the top five and "+N more"', (tester) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day + 2);
      for (var i = 0; i < 7; i++) {
        await repo.create(
          title: 'Busy $i',
          environment: LifeEnvironment.work,
          dueAt: day,
        );
      }
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      final more = find.byKey(ValueKey('upcoming-more-${day.day}'));
      await reveal(tester, more);
      expect(find.text('+2 more in Tasks'), findsOneWidget);
    });
  });

  group('undo after completing', () {
    Future<void> reveal(WidgetTester tester, Finder finder) =>
        tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find
              .ancestor(
                of: find.byKey(const Key('today-tiles')),
                matching: find.byType(Scrollable),
              )
              .first,
        );

    testWidgets('completing says so; Undo brings it back', (tester) async {
      final id = await repo.create(
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        dueAt: DateTime.now(),
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(ValueKey('priority-complete-$id')));
      await tester.tap(find.byKey(ValueKey('priority-complete-$id')));
      await settleApp(tester);
      expect(find.text('Completed “Pay rent”.'), findsOneWidget);
      expect((await repo.getTask(id))!.status, TaskStatus.completed);

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      final back = (await repo.getTask(id))!;
      expect(back.status, TaskStatus.todo);
      expect(back.completedAt, isNull);
    });

    testWidgets('Undo on a repeating task removes its next copy', (
      tester,
    ) async {
      final id = await repo.create(
        title: 'Stretch',
        environment: LifeEnvironment.personal,
        dueAt: DateTime.now(),
        recurrence: RecurrenceRule.daily,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp);
      await reveal(tester, find.byKey(ValueKey('priority-complete-$id')));
      await tester.tap(find.byKey(ValueKey('priority-complete-$id')));
      await settleApp(tester);
      expect(find.textContaining('Next “Stretch”'), findsOneWidget);
      expect(
        (await repo.fetch(
          const TaskQuery(),
        )).where((t) => t.title == 'Stretch'),
        hasLength(2),
      );

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      final all = (await repo.fetch(
        const TaskQuery(),
      )).where((t) => t.title == 'Stretch').toList();
      expect(all.single.id, id, reason: 'only the original is left');
      expect(all.single.status, TaskStatus.todo);
    });
  });

  group('briefing', () {
    // A fixed afternoon on the app clock: nothing depends on the real date.
    final now = DateTime(2026, 12, 12, 13, 30);
    final today = DateTime(2026, 12, 12);
    final overrides = [nowProvider.overrideWithValue(now)];

    String briefing(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('overview-briefing-text')))
        .textSpan!
        .toPlainText();

    Future<void> seed() async {
      final events = EventRepository(db, ActivityRepository(db));
      final reminders = ReminderRepository(db, ActivityRepository(db));
      await repo.create(
        title: 'Website relaunch',
        environment: LifeEnvironment.work,
        priority: Priority.high,
        dueAt: today,
      );
      await repo.create(
        title: 'Send the invoice',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2026, 12, 10),
      );
      await events.create(
        title: 'Team stand-up',
        environment: LifeEnvironment.work,
        startAt: DateTime(2026, 12, 12, 15),
        endAt: DateTime(2026, 12, 12, 15, 30),
      );
      await reminders.create(
        title: 'Call the bank',
        environment: LifeEnvironment.work,
        remindAt: DateTime(2026, 12, 12, 16),
      );
      // Personal: left out of the Work view.
      await repo.create(
        title: 'Book the dentist',
        environment: LifeEnvironment.personal,
        priority: Priority.critical,
        dueAt: today,
      );
      await events.create(
        title: 'Gym class',
        environment: LifeEnvironment.personal,
        startAt: DateTime(2026, 12, 12, 18),
        endAt: DateTime(2026, 12, 12, 19),
      );
    }

    testWidgets('built locally from today: tasks, events, reminder, top '
        'priority, under the greeting', (tester) async {
      await seed();
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: const AppSettings(userName: 'Alex Doe'),
        overrides: overrides,
      );
      expect(find.text('Good afternoon, Alex.'), findsOneWidget);
      expect(
        briefing(tester),
        'You have 2 tasks left today and 1 overdue. '
        '2 events left today, starting with “Team stand-up” at 3:00 PM. '
        'Next reminder: “Call the bank” at 4:00 PM. '
        'Your top priority is “Book the dentist”.',
      );
    });

    testWidgets('the Work view leaves Personal out', (tester) async {
      await seed();
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
        overrides: overrides,
      );
      expect(
        briefing(tester),
        'You have 1 task left today and 1 overdue. '
        '1 event left today: “Team stand-up” at 3:00 PM. '
        'Next reminder: “Call the bank” at 4:00 PM. '
        'Your top priority is “Website relaunch”.',
      );
      expect(briefing(tester), isNot(contains('dentist')));
      expect(briefing(tester), isNot(contains('Gym')));
    });

    testWidgets('an empty day reads as one clear line', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, overrides: overrides);
      expect(
        briefing(tester),
        'Nothing is due today and your calendar is clear.',
      );
    });

    testWidgets('a long name and long titles fit the smallest window, also '
        'at double text size', (tester) async {
      const long =
          'Antidisestablishmentarianism pneumonoultramicroscopic '
          'silicovolcanoconiosis report for the quarterly planning review';
      for (var i = 0; i < 12; i++) {
        await repo.create(
          title: '$long $i',
          environment: LifeEnvironment.work,
          priority: Priority.high,
          dueAt: today,
        );
      }
      await EventRepository(db, ActivityRepository(db)).create(
        title: long,
        environment: LifeEnvironment.work,
        startAt: DateTime(2026, 12, 12, 15),
        endAt: DateTime(2026, 12, 12, 16),
      );
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          size: const Size(1100, 700),
          settings: const AppSettings(
            userName: 'Maximilianalexanderjonathanchristopher Doe',
          ),
          overrides: overrides,
        );
        expect(tester.takeException(), isNull, reason: 'at ${scale}x');
        expect(find.byKey(const Key('overview-briefing')), findsOneWidget);
      }
    });

    testWidgets('the capture field comes first and stays on the first '
        'screen at double text size in the smallest window', (tester) async {
      await seed();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
        overrides: overrides,
      );
      expect(tester.takeException(), isNull);
      final page = tester.getRect(
        find
            .descendant(
              of: find.byType(OverviewScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final capture = tester.getRect(find.byKey(const Key('overview-capture')));
      final card = tester.getRect(find.byKey(const Key('overview-briefing')));
      expect(capture.top, lessThan(card.top), reason: 'capture first');
      expect(capture.top, greaterThanOrEqualTo(page.top));
      expect(capture.bottom, lessThanOrEqualTo(page.bottom));
    });

    testWidgets('a spinner while a source is still loading', (tester) async {
      final never = StreamController<List<EventOccurrence>>();
      addTearDown(never.close);
      await pumpUnsettled(
        tester,
        db: db,
        dataDir: tmp,
        overrides: [
          ...overrides,
          todayEventsProvider.overrideWith((ref) => never.stream),
        ],
      );
      final card = find.byKey(const Key('overview-briefing'));
      expect(
        find.descendant(of: card, matching: find.byType(LoadingState)),
        findsOneWidget,
      );
      expect(find.byKey(const Key('overview-briefing-text')), findsNothing);
    });

    testWidgets('an error is one compact line with Try again', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
        overrides: [
          ...overrides,
          todayEventsProvider.overrideWith(
            (ref) => Stream.error(StateError('the database is busy')),
          ),
        ],
      );
      expect(tester.takeException(), isNull);
      final card = find.byKey(const Key('overview-briefing'));
      final message = find.descendant(
        of: card,
        matching: find.textContaining("Couldn't put together"),
      );
      final retry = find.descendant(of: card, matching: find.text('Try again'));
      expect(message, findsOneWidget);
      expect(retry, findsOneWidget);
      // One row: the message beside the button, not a tall block.
      expect(
        (tester.getCenter(message).dy - tester.getCenter(retry).dy).abs(),
        lessThan(12),
      );
      expect(tester.getSize(card).height, lessThan(130));
    });

    testWidgets('Try again refreshes the finished-today count too', (
      tester,
    ) async {
      await seed();
      final failing = _FailsOnceTaskRepository(db, ActivityRepository(db));
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        overrides: [
          ...overrides,
          taskRepositoryProvider.overrideWithValue(failing),
        ],
      );
      final card = find.byKey(const Key('overview-briefing'));
      expect(find.byKey(const Key('overview-briefing-text')), findsNothing);
      await tester.tap(
        find.descendant(of: card, matching: find.text('Try again')),
      );
      await settleApp(tester);
      expect(failing.failures, 0);
      expect(briefing(tester), startsWith('You have 2 tasks left today'));
    });

    testWidgets('switching to Work never builds a briefing with Personal '
        'items', (tester) async {
      await seed();
      // Personal and sooner than the Work one: what a stale source shows.
      await ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Water the plants',
        environment: LifeEnvironment.personal,
        remindAt: DateTime(2026, 12, 12, 14),
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, overrides: overrides);
      expect(briefing(tester), contains('Water the plants'));
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('overview-briefing'))),
      );
      final built = <(EnvironmentFilter, String)>[];
      final sub = container.listen(todayBriefingProvider, (_, next) {
        final b = next.value;
        if (b != null) {
          built.add((container.read(environmentFilterProvider), b.spoken));
        }
      });
      addTearDown(sub.close);

      container
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.work);
      await settleApp(tester);

      final work = [
        for (final (env, text) in built)
          if (env == EnvironmentFilter.work) text,
      ];
      expect(work, isNotEmpty);
      for (final text in work) {
        expect(text, isNot(contains('Water the plants')));
        expect(text, isNot(contains('Gym')));
        expect(text, isNot(contains('dentist')));
      }
      expect(briefing(tester), contains('Call the bank'));
    });

    testWidgets('a title with typographic quotes is bold as a whole', (
      tester,
    ) async {
      await repo.create(
        title: 'The “big” launch”',
        environment: LifeEnvironment.work,
        priority: Priority.high,
        dueAt: today,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, overrides: overrides);
      final bold = <String>[];
      tester
          .widget<Text>(find.byKey(const Key('overview-briefing-text')))
          .textSpan!
          .visitChildren((span) {
            if (span is TextSpan &&
                span.style?.fontWeight == FontWeight.w800 &&
                span.text != null) {
              bold.add(span.text!);
            }
            return true;
          });
      expect(bold, contains('“The “big” launch””'));
    });
  });
}

/// A task repository whose finished-today stream fails the first time.
class _FailsOnceTaskRepository extends TaskRepository {
  _FailsOnceTaskRepository(super.db, super.activity);

  var failures = 1;

  @override
  Stream<List<CompletedTask>> watchCompletedBetween(
    DateTime start,
    DateTime end,
  ) {
    if (failures > 0) {
      failures--;
      return Stream.error(StateError('the database is busy'));
    }
    return super.watchCompletedBetween(start, end);
  }
}

/// Opens the app without waiting for it to settle (a spinner never does):
/// real time for drift, then a few frames.
Future<void> pumpUnsettled(
  WidgetTester tester, {
  required AppDatabase db,
  required Directory dataDir,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });
  final bootstrap = await tester.runAsync(() => BootstrapConfig.load(dataDir));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(const AppSettings()),
        bootstrapConfigProvider.overrideWithValue(bootstrap!),
        appDataDirProvider.overrideWithValue(() async => dataDir),
        ...overrides,
      ],
      child: const PersonalOsApp(),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}
