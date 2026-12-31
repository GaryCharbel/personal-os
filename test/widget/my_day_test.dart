import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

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
    tmp = await Directory.systemTemp.createTemp('pos_my_day_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  String today() => dayKey(DateTime.now());

  Future<Task> byTitle(String title) async =>
      (await db.select(db.tasks).get()).firstWhere((t) => t.title == title);

  testWidgets('an empty day says what to do', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
    expect(find.byKey(const Key('my-day-empty')), findsOneWidget);
    expect(find.byKey(const Key('my-day-date')), findsOneWidget);
  });

  for (final glass in [const AppSettings().glassIntensity, 0.0]) {
    testWidgets('the date in the page header reads straight on the light '
        'page, with no card behind it (glass $glass)', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/my-day',
        settings: AppSettings(
          themeMode: AppThemeMode.light,
          glassIntensity: glass,
        ),
      );
      final pill = find.byKey(const Key('my-day-date'));
      expect(tester.widget<Pill>(pill).onCard, isFalse);
      // Against the page and its tint under every glow at full strength.
      expectReadablePill(tester, tester.widget<Pill>(pill).label, within: pill);
    });
  }

  testWidgets('a task added here goes on today’s list', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
    await tester.enterText(
      find.byKey(const Key('add-task-field')),
      'Plan the week',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(find.text('Plan the week'), findsOneWidget);
    expect((await byTitle('Plan the week')).myDayDate, today());
    expect(find.byKey(const Key('my-day-empty')), findsNothing);
  });

  testWidgets("only today's picks show; yesterday's stay in Tasks", (
    tester,
  ) async {
    final old = await repo.create(
      title: 'Picked yesterday',
      environment: LifeEnvironment.work,
    );
    await repo.setMyDay([
      old,
    ], dayKey(DateTime.now().subtract(const Duration(days: 1))));
    final now = await repo.create(
      title: 'Picked today',
      environment: LifeEnvironment.work,
    );
    await repo.setMyDay([now], today());
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
    expect(find.text('Picked today'), findsOneWidget);
    // Not on today's list; offered to carry over instead.
    final suggestions = find.byKey(const Key('my-day-suggestions'));
    expect(
      find.descendant(of: suggestions, matching: find.text('Picked yesterday')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: suggestions,
        matching: find.text('From an earlier day'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Add to My Day from a task’s menu in Tasks, and remove it', (
    tester,
  ) async {
    await repo.create(
      title: 'Call the bank',
      environment: LifeEnvironment.work,
    );
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');

    Future<void> menu(String item) async {
      await tester.tap(
        find.text('Call the bank'),
        buttons: kSecondaryMouseButton,
      );
      await settleApp(tester);
      await tester.tap(find.text(item).last);
      await settleApp(tester);
    }

    await menu('Add to My Day');
    expect((await byTitle('Call the bank')).myDayDate, today());
    await menu('Remove from My Day');
    expect((await byTitle('Call the bank')).myDayDate, isNull);
  });

  testWidgets('fits the smallest window', (tester) async {
    final id = await repo.create(
      title: 'A rather long task title to check that the row wraps nicely',
      environment: LifeEnvironment.work,
    );
    await repo.setMyDay([id], today());
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      location: '/my-day',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting rows shows the bulk bar; it doesn’t follow you to '
      'Tasks', (tester) async {
    for (final t in ['First', 'Second']) {
      final id = await repo.create(title: t, environment: LifeEnvironment.work);
      await repo.setMyDay([id], today());
    }
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('First'));
    await tester.tap(find.text('Second'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('bulk-bar')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('bulk-bar')), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('First'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('bulk-bar')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3); // Tasks
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('add-task-field')), findsOneWidget);
    expect(find.byKey(const Key('bulk-bar')), findsNothing);
  });

  group('suggestions', () {
    testWidgets('overdue work is suggested; + adds it to today', (
      tester,
    ) async {
      final id = await repo.create(
        title: 'Send the invoice',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now().subtract(const Duration(days: 2)),
      );
      await repo.create(
        title: 'Someday idea',
        environment: LifeEnvironment.work,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      final suggestions = find.byKey(const Key('my-day-suggestions'));
      expect(
        find.descendant(of: suggestions, matching: find.text('Overdue')),
        findsOneWidget,
      );
      expect(find.text('Someday idea'), findsNothing, reason: 'not pressing');

      await tester.tap(find.byKey(ValueKey('suggestion-add-$id')));
      await settleApp(tester);
      expect((await byTitle('Send the invoice')).myDayDate, today());
      expect(find.byKey(const Key('my-day-suggestions')), findsNothing);
      expect(find.text('Send the invoice'), findsOneWidget, reason: 'on list');
    });

    testWidgets('Add all puts every suggestion on today’s list', (
      tester,
    ) async {
      for (final t in ['A', 'B', 'C']) {
        await repo.create(
          title: t,
          environment: LifeEnvironment.work,
          priority: Priority.high,
        );
      }
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      await tester.tap(find.byKey(const Key('my-day-add-all')));
      await settleApp(tester);
      for (final t in ['A', 'B', 'C']) {
        expect((await byTitle(t)).myDayDate, today());
      }
      expect(find.byKey(const Key('my-day-suggestions')), findsNothing);
    });

    testWidgets('fits the smallest window with suggestions', (tester) async {
      await repo.create(
        title: 'A long overdue task title to check the suggestion row fits',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now().subtract(const Duration(days: 1)),
        priority: Priority.critical,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
        location: '/my-day',
      );
      expect(find.byKey(const Key('my-day-suggestions')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('progress', () {
    Future<String> picked(
      String title, {
      int? minutes,
      TaskStatus status = TaskStatus.todo,
    }) async {
      final id = await repo.create(
        title: title,
        environment: LifeEnvironment.work,
        estimatedMinutes: minutes,
        status: status,
      );
      await repo.setMyDay([id], today());
      return id;
    }

    String label(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('my-day-progress-label')))
        .data!;

    testWidgets('nothing on the list: no progress row', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      expect(find.byKey(const Key('my-day-progress')), findsNothing);
    });

    testWidgets('counts done and adds up the time left', (tester) async {
      await picked('Write', minutes: 90);
      await picked('Review', minutes: 30);
      await picked('Done already', minutes: 60, status: TaskStatus.completed);
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      expect(label(tester), '1 of 3 done');
      expect(
        tester.widget<Text>(find.byKey(const Key('my-day-time-left'))).data,
        '≈ 2h left',
      );
    });

    testWidgets('completing the last one says all done', (tester) async {
      final id = await picked('Only task');
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      expect(label(tester), '0 of 1 done');
      await repo.toggleComplete(id);
      await settleApp(tester);
      expect(label(tester), 'All done for today');
      expect(find.byKey(const Key('my-day-time-left')), findsNothing);
    });
  });

  group('progress (review regressions)', () {
    String label(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('my-day-progress-label')))
        .data!;

    testWidgets('follows the Work/Personal view', (tester) async {
      for (final (t, env) in [
        ('Work one', LifeEnvironment.work),
        ('Work two', LifeEnvironment.work),
        ('Home', LifeEnvironment.personal),
      ]) {
        final id = await repo.create(title: t, environment: env);
        await repo.setMyDay([id], today());
      }
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      expect(label(tester), '0 of 3 done');
      await tester.tap(find.text('PERSONAL').first);
      await settleApp(tester);
      expect(label(tester), '0 of 1 done');
    });

    testWidgets("completing a repeating task doesn't add its next copy", (
      tester,
    ) async {
      final id = await repo.create(
        title: 'Daily standup',
        environment: LifeEnvironment.work,
        dueAt: DateTime.now(),
        recurrence: RecurrenceRule.daily,
      );
      await repo.setMyDay([id], today());
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/my-day');
      await repo.toggleComplete(id);
      await settleApp(tester);
      expect(label(tester), 'All done for today');
    });
  });
}
