import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/desktop/hotkey_service.dart';

import '../helpers/app_harness.dart';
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
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('capture-field')), findsNothing);
    expect(await tasks(), isEmpty);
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
