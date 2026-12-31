import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/capture/application/capture.dart';
import 'package:personal_os/services/desktop/hotkey_service.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_capture_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> openWithShortcut(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
  }

  Future<List<Task>> tasks() => db.select(db.tasks).get();

  testWidgets('Ctrl+Space opens it; the preview shows what was understood, '
      'and nothing is saved before confirming', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await openWithShortcut(tester);
    expect(find.byKey(const Key('capture-field')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'Finish landing page tomorrow at 3 PM #design !!',
    );
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('capture-title'))).data,
      'Finish landing page',
    );
    final preview = find.byKey(const Key('capture-preview'));
    expect(
      find.descendant(of: preview, matching: find.text('#design')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: preview, matching: find.text('When')),
      findsOneWidget,
    );
    expect(await tasks(), isEmpty, reason: 'nothing saved while typing');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(find.byKey(const Key('capture-field')), findsNothing);
    final saved = await tasks();
    expect(saved, hasLength(1));
    final t = saved.single;
    expect(t.title, 'Finish landing page');
    expect(t.priority, Priority.high);
    expect(t.hasDueTime, isTrue);
    final due = t.dueAt!.toLocal();
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    expect(
      (due.year, due.month, due.day, due.hour, due.minute),
      (tomorrow.year, tomorrow.month, tomorrow.day, 15, 0),
    );
    final tags = await db.select(db.tags).get();
    expect(tags.map((t) => t.name), contains('design'));
  });

  testWidgets('Esc cancels without saving; Add is off until there is a title', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await tester.tap(find.byKey(const Key('open-quick-capture')));
    await settleApp(tester);

    FilledButton add() =>
        tester.widget<FilledButton>(find.byKey(const Key('capture-add')));
    expect(add().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('capture-field')), 'tomorrow');
    await tester.pump();
    expect(add().onPressed, isNull, reason: 'a date alone is not a task');

    await tester.enterText(find.byKey(const Key('capture-field')), 'Call mum');
    await tester.pump();
    expect(add().onPressed, isNotNull);
    // With text typed, Esc asks first.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settleApp(tester);
    expect(find.byKey(const Key('capture-field')), findsNothing);
    expect(await tasks(), isEmpty);
  });

  group('typed text is never thrown away without asking', () {
    final field = find.byKey(const Key('capture-field'));

    String typed(WidgetTester tester) => tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .controller
        .text;

    testWidgets('Esc asks; Keep editing goes back to the text, with the '
        'keyboard', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(field, 'Call mum');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
      // Keep editing is the primary choice: Enter picks it.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byKey(const Key('discard-prompt')), findsNothing);
      expect(typed(tester), 'Call mum');
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    });

    testWidgets('a click outside asks too; Cancel as well', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(field, 'Call mum');
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await settleApp(tester);
      expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await settleApp(tester);
      expect(typed(tester), 'Call mum');

      await tester.tap(find.byKey(const Key('capture-cancel')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await settleApp(tester);
      expect(field, findsNothing);
    });

    testWidgets('with nothing typed, Esc just closes', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(field, findsNothing);
      expect(find.byKey(const Key('discard-prompt')), findsNothing);
    });

    testWidgets('it can’t be closed while saving', (tester) async {
      final gate = _SlowTasks(db);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [taskRepositoryProvider.overrideWithValue(gate)],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Call mum');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      expect(field, findsOneWidget, reason: 'still saving');
      expect(find.byKey(const Key('discard-prompt')), findsNothing);
      gate.release();
      await settleApp(tester);
      expect(field, findsNothing, reason: 'closed once saved');
      expect((await tasks()).single.title, 'Call mum');
    });
  });

  testWidgets('a title naming a project can be added, linked to it', (
    tester,
  ) async {
    final projectId = await ProjectRepository(
      db,
      ActivityRepository(db),
    ).create(name: 'Acme', environment: LifeEnvironment.work);
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await openWithShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'Finish Acme landing page',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('capture-add')));
    await settleApp(tester);
    final t = (await tasks()).single;
    expect(t.title, 'Finish Acme landing page');
    expect(t.projectId, projectId);
  });

  testWidgets('Enter when it can’t add yet keeps typing in the box', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await openWithShortcut(tester);
    final field = find.byKey(const Key('capture-field'));
    await tester.enterText(field, 'tomorrow');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);
    expect(await tasks(), isEmpty);
  });

  testWidgets('a task for the other environment says where it went', (
    tester,
  ) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    await openWithShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'Buy flowers #personal',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('capture-add')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('to Personal'), findsOneWidget);
    expect((await tasks()).single.environment, LifeEnvironment.personal);
    await settleApp(tester);
  });

  testWidgets('fits the smallest window', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      size: const Size(1100, 700),
    );
    expect(find.byKey(const Key('open-quick-capture')), findsOneWidget);
    await openWithShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'A rather long task title to check wrapping tomorrow at 9am '
      'every weekday #one #two #three for 2h !!!',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('category', () {
    Future<void> seed() async {
      final repo = TaskRepository(db, ActivityRepository(db));
      for (var i = 0; i < 2; i++) {
        await repo.create(
          title: 'Old bill $i',
          environment: LifeEnvironment.work,
          category: 'Bills',
        );
      }
      await repo.create(
        title: 'Old errand',
        environment: LifeEnvironment.work,
        category: 'Errands',
      );
    }

    Future<Task> newest() async =>
        (await tasks()).firstWhere((t) => !t.title.startsWith('Old'));

    testWidgets('one of your categories named in the text is suggested and '
        'saved', (tester) async {
      await seed();
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'Pay water bill friday',
      );
      await settleApp(tester);
      final chip = find.byKey(const Key('capture-category'));
      expect(
        find.descendant(of: chip, matching: find.text('Bills')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip, matching: find.text('suggested')),
        findsOneWidget,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect((await newest()).category, 'Bills');
    });

    testWidgets('the suggestion can be changed or cleared before adding', (
      tester,
    ) async {
      await seed();
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'Pay water bill',
      );
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('capture-category')));
      await settleApp(tester);
      await tester.tap(find.text('No category').last);
      await settleApp(tester);
      final chip = find.byKey(const Key('capture-category'));
      expect(
        find.descendant(of: chip, matching: find.text('None')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      expect((await newest()).category, isNull);
    });
  });

  group('category review regressions', () {
    testWidgets('a pick made in one environment is dropped when the text '
        'moves the task to the other', (tester) async {
      final repo = TaskRepository(db, ActivityRepository(db));
      await repo.create(
        title: 'Old',
        environment: LifeEnvironment.work,
        category: 'Errands',
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final field = find.byKey(const Key('capture-field'));
      await tester.enterText(field, 'Water plants');
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('capture-category')));
      await settleApp(tester);
      await tester.tap(find.text('Errands').last);
      await settleApp(tester);

      // Focus is back in the box after picking.
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);

      await tester.enterText(field, 'Water plants #personal');
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      final t = (await tasks()).firstWhere((t) => t.title == 'Water plants');
      expect(t.environment, LifeEnvironment.personal);
      expect(
        t.category,
        isNull,
        reason: 'a work category never lands in personal',
      );
    });
  });

  group('reminders', () {
    testWidgets('"remind me to … tomorrow at 10 AM" adds the task and a '
        'reminder that will notify', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'Remind me to call the client tomorrow at 10 AM',
      );
      await settleApp(tester);
      expect(find.byKey(const Key('capture-reminder')), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);

      final t = (await tasks()).single;
      expect(t.title, 'Call the client');
      final reminders = await db.select(db.reminders).get();
      expect(reminders, hasLength(1));
      final r = reminders.single;
      expect(r.taskId, t.id);
      final at = r.remindAt.toLocal();
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      expect((at.day, at.hour, at.minute), (tomorrow.day, 10, 0));
      expect(
        await db.select(db.notificationQueue).get(),
        hasLength(1),
        reason: 'queued for delivery',
      );
      expect(find.textContaining('Reminder set for'), findsOneWidget);
    });

    testWidgets('without a time it says so, and adds just the task', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'remind me to buy milk',
      );
      await settleApp(tester);
      expect(find.byKey(const Key('capture-reminder-problem')), findsOneWidget);
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      expect((await tasks()).single.title, 'Buy milk');
      expect(await db.select(db.reminders).get(), isEmpty);
    });

    // The default glass and none at all.
    for (final glass in [const AppSettings().glassIntensity, 0.0]) {
      testWidgets('its warning reads in the light theme (glass $glass)', (
        tester,
      ) async {
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          location: '/tasks',
          settings: AppSettings(
            themeMode: AppThemeMode.light,
            glassIntensity: glass,
          ),
        );
        await openWithShortcut(tester);
        await tester.enterText(
          find.byKey(const Key('capture-field')),
          'remind me to buy milk',
        );
        await settleApp(tester);
        final problem = find.byKey(const Key('capture-reminder-problem'));
        expect(problem, findsOneWidget);
        // On the dialog's solid panel and the preview's fill.
        expect(contrastOnPanel(tester, problem), greaterThanOrEqualTo(4.5));
      });
    }
  });

  group('keeping it in the Inbox', () {
    Future<List<InboxItem>> kept() =>
        (db.select(db.inboxItems)..where((i) => i.deletedAt.isNull())).get();
    final field = find.byKey(const Key('capture-field'));

    Future<void> altEnter(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settleApp(tester);
    }

    testWidgets('Alt+Enter keeps the text as typed, not as a task; Undo '
        'takes it out', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      expect(
        find.text('Alt+Enter keeps it in Inbox'),
        findsOneWidget,
        reason: 'the hint line says how, on one line',
      );
      const typed = 'Remind me to call Sam tomorrow at 3 PM #personal !!';
      await tester.enterText(field, typed);
      await tester.pump();
      await altEnter(tester);
      expect(field, findsNothing, reason: 'the box closed');
      expect(await tasks(), isEmpty, reason: 'not interpreted');
      final item = (await kept()).single;
      expect(item.content, typed);
      expect(item.kind, InboxKind.reminder);
      expect(
        item.environment,
        LifeEnvironment.personal,
        reason: 'the text names its side',
      );
      expect(find.text('Kept in your Inbox.'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await kept(), isEmpty);
    });

    testWidgets('text that can’t be a task yet can still be kept, with the '
        'button', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'tomorrow');
      await tester.pump();
      await tester.tap(find.byKey(const Key('capture-keep')));
      await settleApp(tester);
      final item = (await kept()).single;
      expect(item.content, 'tomorrow');
      expect(item.environment, LifeEnvironment.work, reason: 'the view');
    });

    testWidgets('without a side tag, it is kept for both sides when viewing '
        'both', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(field, 'Prepare the client meeting agenda');
      await tester.pump();
      await altEnter(tester);
      expect((await kept()).single.environment, isNull);
    });

    testWidgets('kept on the side the view hides: the toast names the side, '
        'and its action is still Undo', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Buy flowers #personal');
      await tester.pump();
      await altEnter(tester);
      expect((await kept()).single.environment, LifeEnvironment.personal);
      expect(
        find.text('Kept in your Inbox, on the Personal side.'),
        findsOneWidget,
      );
      expect(find.text('Open'), findsNothing);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await kept(), isEmpty);
    });

    testWidgets('a task title too long is never cut: Add is off, and Alt+Enter '
        'keeps all of it', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final long = 'Draft the press release ${'and more words ' * 50}'.trim();
      expect(long.length, greaterThan(500));
      await tester.enterText(field, long);
      await tester.pump();
      FilledButton add() =>
          tester.widget<FilledButton>(find.byKey(const Key('capture-add')));
      expect(add().onPressed, isNull);
      expect(find.byKey(const Key('capture-too-long')), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(field, findsOneWidget, reason: 'Enter can’t add it');
      expect(await tasks(), isEmpty);
      await altEnter(tester);
      expect(field, findsNothing);
      expect((await kept()).single.content, long);
      expect(tester.takeException(), isNull);
    });

    testWidgets('past the Inbox limit too: it says so, and the box keeps the '
        'text', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final huge = 'x' * 4100;
      await tester.enterText(field, huge);
      await tester.pump();
      expect(find.textContaining('4100 characters'), findsOneWidget);
      await altEnter(tester);
      expect(field, findsOneWidget);
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.controller.text, huge, reason: 'nothing cut or lost');
      expect(find.textContaining('That’s 4100 characters'), findsOneWidget);
      expect(await kept(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('when adding the task fails, the text goes to the Inbox '
        'instead', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [
          taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
        ],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Buy milk tomorrow');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(field, findsNothing);
      expect(await tasks(), isEmpty);
      expect((await kept()).single.content, 'Buy milk tomorrow');
      expect(
        find.text('Couldn’t add it as a task; it is kept in your Inbox.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open'));
      await settleApp(tester);
      expect(find.text('Buy milk tomorrow'), findsOneWidget);
    });

    testWidgets('Alt+Enter on a "note:" line keeps the raw text, not a note', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      const typed = 'note: Parking is behind the venue #travel';
      await tester.enterText(field, typed);
      await tester.pump();
      expect(find.text('Add note'), findsOneWidget);
      await altEnter(tester);
      expect(field, findsNothing);
      expect(await db.select(db.notes).get(), isEmpty, reason: 'not a note');
      final item = (await kept()).single;
      expect(item.content, typed, reason: 'as typed, prefix and tag kept');
      expect(item.kind, InboxKind.note);
      expect(find.text('Kept in your Inbox.'), findsOneWidget);
    });

    testWidgets('when adding a note fails, the text goes to the Inbox '
        'instead', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [
          noteRepositoryProvider.overrideWithValue(_FailingNotes(db)),
        ],
      );
      await openWithShortcut(tester);
      const typed = 'n: Door code is on the fridge #home';
      await tester.enterText(field, typed);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(field, findsNothing);
      expect(await db.select(db.notes).get(), isEmpty);
      final item = (await kept()).single;
      expect(item.content, typed);
      expect(item.kind, InboxKind.note);
      expect(
        find.text('Couldn’t add it as a note; it is kept in your Inbox.'),
        findsOneWidget,
      );
    });

    testWidgets('the fallback on the side the view hides: Open switches to '
        'it, so it is never invisible', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        settings: const AppSettings(
          defaultEnvironment: EnvironmentFilter.personal,
        ),
        overrides: [
          taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
        ],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Send the report #work');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect((await kept()).single.environment, LifeEnvironment.work);
      await tester.tap(find.text('Open'));
      await settleApp(tester);
      expect(find.text('Send the report #work'), findsOneWidget);
    });

    testWidgets('when even the Inbox fails, the box stays open with the '
        'text, and says what to do', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [
          taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
          inboxRepositoryProvider.overrideWithValue(_FailingInbox(db)),
        ],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Buy milk');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(field, findsOneWidget, reason: 'still open');
      expect(
        find.descendant(
          of: find.byKey(const Key('capture-problem')),
          matching: find.textContaining('nor keep it in your Inbox'),
        ),
        findsOneWidget,
        reason: 'said inside the box, not behind its backdrop',
      );
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.controller.text, 'Buy milk');
      expect(editable.focusNode.hasFocus, isTrue, reason: 'ready to retry');
      expect(
        find.textContaining(
          'Couldn’t add it as a task, nor keep it in your '
          'Inbox',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Your text is still in the box'),
        findsOneWidget,
      );

      // Alt+Enter failing the same way also keeps the box and its text.
      await altEnter(tester);
      expect(field, findsOneWidget);
      expect(editable.controller.text, 'Buy milk');
    });
  });

  group('quitting', () {
    final field = find.byKey(const Key('capture-field'));
    Future<List<InboxItem>> kept() =>
        (db.select(db.inboxItems)..where((i) => i.deletedAt.isNull())).get();
    ProviderContainer app(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AppShell)));

    testWidgets('quitting while the box saves keeps nothing extra: the task '
        'only', (tester) async {
      final gate = _SlowTasks(db);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [taskRepositoryProvider.overrideWithValue(gate)],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Call mum');
      await tester.pump();
      final c = app(tester);
      expect(c.read(unsavedCaptureProvider), 'Call mum');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(c.read(unsavedCaptureProvider), isNull, reason: 'saving');
      expect(await tester.runAsync(() => keepUnsavedCapture(c)), isFalse);
      gate.release();
      await settleApp(tester);
      expect((await tasks()).single.title, 'Call mum');
      expect(await kept(), isEmpty);
    });

    testWidgets('when the save fails and the box stays open, quitting keeps '
        'the text again', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/tasks',
        overrides: [
          taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
          inboxRepositoryProvider.overrideWithValue(_FailingInbox(db)),
        ],
      );
      await openWithShortcut(tester);
      await tester.enterText(field, 'Buy milk');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(field, findsOneWidget);
      expect(app(tester).read(unsavedCaptureProvider), 'Buy milk');
    });

    testWidgets('quitting with text typed in the box keeps it in the Inbox', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(field, 'Half a thought tomorrow');
      await tester.pump();
      final c = app(tester);
      expect(c.read(unsavedCaptureProvider), 'Half a thought tomorrow');
      expect(await tester.runAsync(() => keepUnsavedCapture(c)), isTrue);
      final item = (await kept()).single;
      expect(item.content, 'Half a thought tomorrow');
      expect(item.environment, isNull);
    });

    testWidgets('nothing is kept once the text was added or discarded', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(field, 'Call mum');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await settleApp(tester);
      final c = app(tester);
      expect(c.read(unsavedCaptureProvider), isNull);

      await openWithShortcut(tester);
      await tester.enterText(field, 'Water plants');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(c.read(unsavedCaptureProvider), isNull);
      expect(await tester.runAsync(() => keepUnsavedCapture(c)), isFalse);
      expect(await kept(), isEmpty);
    });
  });

  group('global shortcut', () {
    test('the unavailable message names the cause per platform', () {
      expect(
        GlobalHotkeys.unavailableMessage(linux: false),
        contains('another app'),
      );
      expect(
        GlobalHotkeys.unavailableMessage(linux: true),
        allOf(contains('desktop'), isNot(contains('another app'))),
      );
    });

    testWidgets('pressing it opens the box once; the setting releases it', (
      tester,
    ) async {
      final hotkeys = _FakeHotkeys();
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        overrides: [globalHotkeysProvider.overrideWithValue(hotkeys)],
      );
      expect(hotkeys.registered, isTrue);

      hotkeys.press();
      await settleApp(tester);
      expect(find.byKey(const Key('capture-field')), findsOneWidget);
      hotkeys.press(); // already open: no second box
      await settleApp(tester);
      expect(find.byKey(const Key('capture-field')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);

      await openSettings(tester);
      await tester.tap(find.text('Keyboard shortcuts').first);
      await settleApp(tester);
      expect(find.text('Quick capture from any app'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('global-hotkey-switch')),
          matching: find.byType(Switch),
        ),
      );
      await settleApp(tester);
      expect(hotkeys.registered, isFalse);
    });

    testWidgets('a shortcut taken by another app says what to do', (
      tester,
    ) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        overrides: [
          globalHotkeysProvider.overrideWithValue(_FakeHotkeys(taken: true)),
        ],
      );
      await openSettings(tester);
      await tester.tap(find.text('Keyboard shortcuts').first);
      await settleApp(tester);
      expect(
        find.text(GlobalHotkeys.unavailableMessage()),
        findsOneWidget,
        reason: 'says why and what to do',
      );
      expect(find.text('Quick capture from any app'), findsNothing);
    });
  });

  group('a note', () {
    Future<List<Note>> notes() => db.select(db.notes).get();

    testWidgets('"note:" is previewed and saved as a note, not a task', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'note: Groceries tomorrow #shopping',
      );
      await tester.pump();
      final preview = find.byKey(const Key('capture-preview'));
      expect(
        find.descendant(of: preview, matching: find.text('Note')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('capture-title'))).data,
        'Groceries tomorrow',
      );
      // (no date, category or "added as a task" for a note)
      expect(
        find.descendant(of: preview, matching: find.text('When')),
        findsNothing,
      );
      expect(find.textContaining('added as a task'), findsNothing);
      expect(find.text('Add note'), findsOneWidget);
      expect(await tester.runAsync(notes), isEmpty);

      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      expect(find.byKey(const Key('capture-field')), findsNothing);
      expect(await tester.runAsync(tasks), isEmpty);
      final n = (await tester.runAsync(notes))!.single;
      expect(n.title, 'Groceries tomorrow');
      expect(n.body, '');
      final tags = await tester.runAsync(() => db.select(db.tags).get());
      expect(tags!.single.name, 'shopping');
      expect(find.text('Note added: “Groceries tomorrow”.'), findsOneWidget);
    });

    testWidgets('captured from the Notes page with a search typed: Open '
        'clears the search, field included', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/notes');
      await tester.enterText(find.byKey(const Key('notes-search')), 'zzz');
      await settleApp(tester);
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'N: Parking is behind the venue',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      await tester.tap(find.text('Open'));
      await settleApp(tester);
      expect(find.text('Parking is behind the venue'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('notes-search')))
            .controller!
            .text,
        '',
      );
    });

    testWidgets('nothing but the prefix or tags: nothing to add yet', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      for (final text in ['note:', 'note: #idea']) {
        await tester.enterText(find.byKey(const Key('capture-field')), text);
        await tester.pump();
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('capture-add')))
              .onPressed,
          isNull,
          reason: text,
        );
      }
    });

    testWidgets('a note longer than a task title (500 to 600) is saved whole', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final words = ('word ' * 110).trim();
      final typed = 'note: $words';
      expect(typed.length, inInclusiveRange(501, 600));
      await tester.enterText(find.byKey(const Key('capture-field')), typed);
      await tester.pump();
      expect(find.byKey(const Key('capture-too-long')), findsNothing);
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      expect(find.byKey(const Key('capture-field')), findsNothing);
      final n = (await tester.runAsync(notes))!.single;
      expect(n.title, '', reason: 'one line too long for a title');
      expect(n.body, words, reason: 'nothing cut');
    });

    testWidgets('a note past 600 characters: Add note is off, the warning '
        'says why, and Enter does nothing', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final typed = 'note: ${('word ' * 130).trim()}';
      expect(typed.length, greaterThan(capturePreviewMax));
      await tester.enterText(find.byKey(const Key('capture-field')), typed);
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('capture-add')))
            .onPressed,
        isNull,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('capture-too-long'))).data,
        contains('a note added here holds up to 600'),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(find.byKey(const Key('capture-field')), findsOneWidget);
      expect(await tester.runAsync(notes), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a note that can’t be saved as written (21 tags) says why '
        'inside the box, and keeps the text', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openWithShortcut(tester);
      final typed =
          'note: Ideas for the launch ${[for (var i = 1; i <= 21; i++) '#t$i'].join(' ')}';
      await tester.enterText(find.byKey(const Key('capture-field')), typed);
      await tester.pump();
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      final field = find.byKey(const Key('capture-field'));
      expect(field, findsOneWidget, reason: 'still open');
      expect(
        find.descendant(
          of: find.byKey(const Key('capture-problem')),
          matching: find.textContaining('That’s 21 tags'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .controller
            .text,
        typed,
      );
      expect(await tester.runAsync(notes), isEmpty);
      expect(
        await tester.runAsync(() => db.select(db.inboxItems).get()),
        isEmpty,
        reason: 'fixable in the box: not sent to the Inbox',
      );
    });

    testWidgets('Open goes to it on the Notes page, clearing what hid it', (
      tester,
    ) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/notes');
      await tester.enterText(find.byKey(const Key('notes-search')), 'zzz');
      await settleApp(tester);
      GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
      await settleApp(tester);
      await openWithShortcut(tester);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'n: Door code is on the fridge',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('capture-add')));
      await settleApp(tester);
      await tester.tap(find.text('Open'));
      await settleApp(tester);
      expect(find.byKey(const Key('notes-list')), findsOneWidget);
      expect(find.text('Door code is on the fridge'), findsOneWidget);
    });
  });
}

class _FakeHotkeys implements GlobalHotkeys {
  _FakeHotkeys({this.taken = false});
  final bool taken;
  void Function()? _onPressed;
  bool get registered => _onPressed != null;

  void press() => _onPressed?.call();

  @override
  Future<HotkeyStatus> enable(void Function() onPressed) async {
    if (taken) return HotkeyStatus.unavailable;
    _onPressed = onPressed;
    return HotkeyStatus.active;
  }

  @override
  Future<void> disable() async => _onPressed = null;
}

/// Adding a task always fails (a full disk, a locked database).
class _FailingTasks extends TaskRepository {
  _FailingTasks(AppDatabase db) : super(db, ActivityRepository(db));

  @override
  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    String description = '',
    String? category,
    String? projectId,
    Priority priority = Priority.none,
    TaskStatus status = TaskStatus.todo,
    DateTime? startDate,
    DateTime? dueAt,
    bool hasDueTime = false,
    int? estimatedMinutes,
    String? notes,
    RecurrenceRule? recurrence,
    DateTime? seriesStart,
    String? myDayDate,
    List<String> tagIds = const [],
  }) async => throw StateError('database is locked');
}

/// Adding a note always fails (a full disk, a locked database).
class _FailingNotes extends NoteRepository {
  _FailingNotes(AppDatabase db) : super(db, ActivityRepository(db));

  @override
  Future<String> create({
    required LifeEnvironment environment,
    String title = '',
    String body = '',
    bool pinned = false,
    String? taskId,
    String? projectId,
    List<String> tags = const [],
  }) async => throw StateError('database is locked');
}

/// Adding a task waits until [release] (a slow disk).
class _SlowTasks extends TaskRepository {
  _SlowTasks(AppDatabase db) : super(db, ActivityRepository(db));
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    String description = '',
    String? category,
    String? projectId,
    Priority priority = Priority.none,
    TaskStatus status = TaskStatus.todo,
    DateTime? startDate,
    DateTime? dueAt,
    bool hasDueTime = false,
    int? estimatedMinutes,
    String? notes,
    RecurrenceRule? recurrence,
    DateTime? seriesStart,
    String? myDayDate,
    List<String> tagIds = const [],
  }) async {
    await _gate.future;
    return super.create(
      title: title,
      environment: environment,
      priority: priority,
      dueAt: dueAt,
      hasDueTime: hasDueTime,
      estimatedMinutes: estimatedMinutes,
      recurrence: recurrence,
      category: category,
      projectId: projectId,
      tagIds: tagIds,
    );
  }
}

/// Keeping in the Inbox always fails too.
class _FailingInbox extends InboxRepository {
  _FailingInbox(super.db);

  @override
  Future<String> add(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async => throw StateError('disk is full');
}
