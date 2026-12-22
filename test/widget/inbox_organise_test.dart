import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late InboxRepository inbox;

  /// The test's "now": a fixed afternoon, whatever the real clock says.
  final now = DateTime(2026, 3, 18, 15, 30);

  setUp(() async {
    db = newTestDatabase();
    inbox = InboxRepository(db);
    tmp = await Directory.systemTemp.createTemp('pos_inbox_organise_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(1440, 900)}) =>
      pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/inbox',
        size: size,
        overrides: [
          nowProvider.overrideWithValue(now),
          todayProvider.overrideWithValue(DateTime(2026, 3, 18)),
        ],
      );

  /// Keeps [content], captured [ago] before the test's now (before the app
  /// starts: seeding while its live queries run can hang).
  Future<String> add(
    String content, {
    LifeEnvironment? env,
    Duration ago = const Duration(hours: 1),
  }) async {
    final id = await inbox.add(content, env: env);
    await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(createdAt: Value(now.subtract(ago))),
    );
    return id;
  }

  Future<T> query<T>(WidgetTester tester, Future<T> Function() q) async =>
      (await tester.runAsync(q)) as T;

  Future<List<String>> waiting(WidgetTester tester) async => [
    for (final i in await query(tester, () => inbox.watchOpen().first))
      i.content,
  ];

  Future<List<Task>> liveTasks(WidgetTester tester) => query(
    tester,
    () => (db.select(db.tasks)..where((t) => t.deletedAt.isNull())).get(),
  );

  Future<List<Note>> liveNotes(WidgetTester tester) => query(
    tester,
    () => (db.select(db.notes)..where((n) => n.deletedAt.isNull())).get(),
  );

  Finder row(String id) => find.byKey(ValueKey('inbox-item-$id'));

  FocusNode? focused() => FocusManager.instance.primaryFocus;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settleApp(tester);
  }

  /// Gives [id]'s row the keyboard (a click picks it).
  Future<void> pick(WidgetTester tester, String content) async {
    await tester.tap(find.text(content));
    await settleApp(tester);
  }

  testWidgets('the Organise menu offers the four kinds, each with its key', (
    tester,
  ) async {
    final id = await add('Plan the offsite');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('inbox-organise-$id')));
    await settleApp(tester);
    for (final kind in ['task', 'note', 'reminder', 'event']) {
      expect(find.byKey(ValueKey('inbox-organise-$kind-$id')), findsOneWidget);
    }
    await tester.tap(find.byKey(ValueKey('inbox-organise-note-$id')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsOneWidget);
    expect(find.text('Make it a note'), findsOneWidget);
  });

  testWidgets('as a task: read like quick capture; Enter adds it and the '
      'item leaves; Undo puts it back and removes the task', (tester) async {
    final first = await add(
      'Send the Acme quote #sales !!',
      ago: const Duration(minutes: 5),
    );
    final second = await add('Second', ago: const Duration(minutes: 10));
    await open(tester);
    await pick(tester, 'Send the Acme quote #sales !!');
    await press(tester, LogicalKeyboardKey.keyT);
    expect(find.byKey(const Key('organise-task')), findsOneWidget);
    expect(find.text('Make it a task'), findsOneWidget);
    // No keeping it in the Inbox: it already is.
    expect(find.byKey(const Key('capture-keep')), findsNothing);
    expect(find.text('Send the Acme quote'), findsWidgets);

    await tester.tap(find.byKey(const Key('capture-add')));
    await settleApp(tester);
    expect(find.byKey(const Key('organise-task')), findsNothing);
    expect(row(first), findsNothing);
    expect(find.text('Made “Send the Acme quote” a task.'), findsOneWidget);
    final tasks = await liveTasks(tester);
    expect(tasks.single.title, 'Send the Acme quote');
    expect(tasks.single.priority, isNot(Priority.none));
    expect(await waiting(tester), ['Second']);
    expect(focused()?.debugLabel, 'inbox $second');

    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(row(first), findsOneWidget);
    expect(await liveTasks(tester), isEmpty);
    expect(await waiting(tester), ['Send the Acme quote #sales !!', 'Second']);
  });

  testWidgets('as a note with N on the focused row: title, text and tags '
      'filled in; adding it takes the item out', (tester) async {
    final id = await add('Ideas for the launch #marketing\nA short video');
    await open(tester);
    await pick(tester, 'Ideas for the launch #marketing\nA short video');
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.byKey(const Key('note-editor')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('note-title')))
          .controller!
          .text,
      'Ideas for the launch',
    );
    expect(find.byKey(const Key('note-tag-marketing')), findsOneWidget);
    // Nothing typed yet: Esc leaves without asking, the item stays.
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(row(id), findsOneWidget);
    expect(focused()?.debugLabel, 'inbox $id');

    await press(tester, LogicalKeyboardKey.keyN);
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    final note = (await liveNotes(tester)).single;
    expect(note.title, 'Ideas for the launch');
    expect(note.body, 'A short video');
    expect(await waiting(tester), isEmpty);
    final item = (await query(tester, () => inbox.getItem(id)))!;
    expect(item.resultType, EntityType.note);
    expect(item.resultId, note.id);
    expect(find.text('Made “Ideas for the launch” a note.'), findsOneWidget);
    // The last one gone: the page has the keyboard, so N adds again.
    expect(focused()?.debugLabel, isNot(startsWith('inbox ')));
  });

  testWidgets('as a reminder with R, and as an event with E', (tester) async {
    await add('Call Alex Doe', ago: const Duration(minutes: 5));
    await add('Lunch with Alex Doe', ago: const Duration(minutes: 10));
    await open(tester);

    await pick(tester, 'Call Alex Doe');
    await press(tester, LogicalKeyboardKey.keyR);
    expect(find.byKey(const Key('reminder-editor')), findsOneWidget);
    expect(find.text('Make it a reminder'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('reminder-title')))
          .controller!
          .text,
      'Call Alex Doe',
    );
    await tester.tap(find.byKey(const Key('reminder-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    final reminders = await query(
      tester,
      () => (db.select(db.reminders)..where((r) => r.deletedAt.isNull())).get(),
    );
    expect(reminders.single.title, 'Call Alex Doe');
    expect(find.text('Made “Call Alex Doe” a reminder.'), findsOneWidget);

    // The next row has the keyboard: E makes it an event.
    await press(tester, LogicalKeyboardKey.keyE);
    expect(find.byKey(const Key('event-editor')), findsOneWidget);
    expect(find.text('Make it an event'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('event-editor')), findsNothing);
    final events = await query(
      tester,
      () => (db.select(db.events)..where((e) => e.deletedAt.isNull())).get(),
    );
    expect(events.single.title, 'Lunch with Alex Doe');
    expect(await waiting(tester), isEmpty);
  });

  testWidgets('on the item’s own side; the toast says so when the view '
      'hides it', (tester) async {
    await add('Book the dentist', env: LifeEnvironment.personal);
    await open(tester);
    await pick(tester, 'Book the dentist');
    await press(tester, LogicalKeyboardKey.keyT);
    await tester.tap(find.byKey(const Key('capture-add')));
    await settleApp(tester);
    expect(
      (await liveTasks(tester)).single.environment,
      LifeEnvironment.personal,
    );
    // Viewing both sides: nothing to add.
    expect(find.text('Made “Book the dentist” a task.'), findsOneWidget);
  });

  testWidgets('changing the text and leaving asks first; the item stays', (
    tester,
  ) async {
    final id = await add('Plan the offsite');
    await open(tester);
    await pick(tester, 'Plan the offsite');
    await press(tester, LogicalKeyboardKey.keyT);
    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'Plan the offsite tomorrow',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('capture-cancel')));
    await settleApp(tester);
    expect(find.byKey(const Key('discard-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settleApp(tester);
    expect(find.byKey(const Key('organise-task')), findsNothing);
    expect(row(id), findsOneWidget);
    expect(await liveTasks(tester), isEmpty);
  });

  testWidgets('a letter with Ctrl is not an organise key', (tester) async {
    await add('Plan the offsite');
    await open(tester);
    await pick(tester, 'Plan the offsite');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('event-editor')), findsNothing);
  });

  testWidgets('fits the smallest window: the menu and each editor, with '
      'long text', (tester) async {
    final long =
        'A very long captured thought about the website relaunch, the press '
            'kit, the status page, the analytics and the redirect map ' *
        3;
    final id = await add(long, env: LifeEnvironment.work);
    for (var i = 0; i < 12; i++) {
      await add('Item $i', ago: Duration(hours: i + 2));
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(ValueKey('inbox-organise-$id')));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    await press(tester, LogicalKeyboardKey.escape);
    for (final (key, editor) in [
      (LogicalKeyboardKey.keyT, 'organise-task'),
      (LogicalKeyboardKey.keyN, 'note-editor'),
      (LogicalKeyboardKey.keyR, 'reminder-editor'),
      (LogicalKeyboardKey.keyE, 'event-editor'),
    ]) {
      await tester.tap(find.byKey(ValueKey('inbox-content-$id')));
      await settleApp(tester);
      await press(tester, key);
      expect(find.byKey(Key(editor)), findsOneWidget, reason: editor);
      expect(tester.takeException(), isNull, reason: editor);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(Key(editor)), findsNothing, reason: editor);
    }
  });
}
