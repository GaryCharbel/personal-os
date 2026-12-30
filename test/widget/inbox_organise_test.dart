import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/features/capture/presentation/quick_capture_dialog.dart';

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
    // Untouched since it was made: gone for good, not left in the Archive.
    expect(await query(tester, () => db.select(db.tasks).get()), isEmpty);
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

  testWidgets('organised from an unpicked row’s menu with the mouse: no row '
      'is given the keyboard, cancelled or made', (tester) async {
    final first = await add('First', ago: const Duration(minutes: 5));
    final second = await add('Second', ago: const Duration(minutes: 10));
    await open(tester);
    final before = focused();

    // Cancelled: the row isn't outlined.
    await tester.tap(find.byKey(ValueKey('inbox-organise-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('inbox-organise-note-$first')));
    await settleApp(tester);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(focused()?.debugLabel, isNot('inbox $first'));
    expect(focused(), before);

    // Made: the next row isn't outlined either.
    await tester.tap(find.byKey(ValueKey('inbox-organise-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('inbox-organise-note-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(row(first), findsNothing);
    expect(focused()?.debugLabel, isNot('inbox $second'));
    expect(focused(), before);
  });

  testWidgets('organised from the picked row’s menu with the mouse: the '
      'next row takes the keyboard', (tester) async {
    final first = await add('First', ago: const Duration(minutes: 5));
    final second = await add('Second', ago: const Duration(minutes: 10));
    await open(tester);
    await pick(tester, 'First');
    await tester.tap(find.byKey(ValueKey('inbox-organise-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('inbox-organise-note-$first')));
    await settleApp(tester);
    await press(tester, LogicalKeyboardKey.escape);
    expect(focused()?.debugLabel, 'inbox $first');

    await tester.tap(find.byKey(ValueKey('inbox-organise-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('inbox-organise-note-$first')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(row(first), findsNothing);
    expect(focused()?.debugLabel, 'inbox $second');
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
    expect(
      find.textContaining('Made “Call Alex Doe” a reminder. It goes off'),
      findsOneWidget,
    );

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

  testWidgets('on the item’s own side, viewing both: nothing to add', (
    tester,
  ) async {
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
    expect(find.text('Made “Book the dentist” a task.'), findsOneWidget);
  });

  testWidgets('made on the side the view hides: the toast names it, and '
      'keeps Undo', (tester) async {
    await add('Gym after work #personal');
    await open(tester);
    await tester.tap(find.text('WORK').first);
    await settleApp(tester);
    await pick(tester, 'Gym after work #personal');
    await press(tester, LogicalKeyboardKey.keyT);
    await tester.tap(find.byKey(const Key('capture-add')));
    await settleApp(tester);
    expect(
      (await liveTasks(tester)).single.environment,
      LifeEnvironment.personal,
    );
    expect(
      find.text(
        'Made “Gym after work” a task, on the Personal side (you’re '
        'viewing Work).',
      ),
      findsOneWidget,
    );
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('a reminder’s toast says when it goes off', (tester) async {
    await add('Call Alex Doe');
    await open(tester);
    await pick(tester, 'Call Alex Doe');
    await press(tester, LogicalKeyboardKey.keyR);
    await tester.tap(find.byKey(const Key('reminder-save')));
    await settleApp(tester);
    expect(
      find.textContaining(
        RegExp(r'^Made “Call Alex Doe” a reminder\. It goes off '),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a focused row and the Organise button say the keys', (
    tester,
  ) async {
    final id = await add('Plan the offsite');
    await open(tester);
    expect(find.byKey(ValueKey('inbox-keys-$id')), findsNothing);
    await pick(tester, 'Plan the offsite');
    expect(find.byKey(ValueKey('inbox-keys-$id')), findsOneWidget);
    expect(
      find.byTooltip('Organise (T task, N note, R reminder, E event)'),
      findsOneWidget,
    );
  });

  testWidgets('while making a task, quick capture (global shortcut, tray) '
      'opens no '
      'second box on top', (tester) async {
    await add('Plan the offsite');
    await open(tester);
    await pick(tester, 'Plan the offsite');
    await press(tester, LogicalKeyboardKey.keyT);
    // (what the global shortcut and the tray call)
    var second = true;
    unawaited(
      showQuickCapture(
        tester.element(find.byKey(const Key('inbox-list'))),
      ).then((v) => second = v),
    );
    await settleApp(tester);
    expect(second, isFalse);
    expect(find.byKey(const Key('capture-field')), findsOneWidget);
    expect(find.byKey(const Key('organise-task')), findsOneWidget);
  });

  testWidgets('the editors say where their text came from', (tester) async {
    await add('Plan the offsite');
    await open(tester);
    for (final key in [
      LogicalKeyboardKey.keyN,
      LogicalKeyboardKey.keyR,
      LogicalKeyboardKey.keyE,
    ]) {
      await pick(tester, 'Plan the offsite');
      await press(tester, key);
      expect(
        find.byTooltip(
          'From your Inbox; it stays there until you save. Undo afterwards '
          'puts it back.',
        ),
        findsOneWidget,
        reason: '$key',
      );
      await press(tester, LogicalKeyboardKey.escape);
    }
  });

  testWidgets('a long item made a reminder keeps all its text in the notes', (
    tester,
  ) async {
    final long =
        'Call Alex Doe about the venue. ${'Bring up the chairs, the '
                'projector and the guest list at the door. ' * 22}Last line.';
    final id = await add(long);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('inbox-content-$id')));
    await settleApp(tester);
    await press(tester, LogicalKeyboardKey.keyR);
    await tester.tap(find.byKey(const Key('reminder-save')));
    await settleApp(tester);
    final r = (await query(
      tester,
      () => (db.select(db.reminders)..where((r) => r.deletedAt.isNull())).get(),
    )).single;
    expect(r.notes, long.trim());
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

  testWidgets('a long item as a task: says to shorten it or make it a '
      'note, not Alt+Enter (off here)', (tester) async {
    final long = 'Plan the offsite ${'with every detail of the venue ' * 50}';
    final id = await add(long);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('inbox-content-$id')));
    await settleApp(tester);
    await press(tester, LogicalKeyboardKey.keyT);
    final tooLong = tester.widget<Text>(
      find.byKey(const Key('capture-too-long')),
    );
    expect(
      tooLong.data,
      endsWith('Shorten it here, or press Esc and make it a note (N).'),
    );
    expect(tooLong.data, isNot(contains('Alt+Enter')));
  });

  for (final (kind, editor, title, cancel) in [
    (
      LogicalKeyboardKey.keyR,
      'reminder-editor',
      'reminder-title',
      'reminder-cancel',
    ),
    (LogicalKeyboardKey.keyE, 'event-editor', 'event-title', 'event-cancel'),
  ]) {
    testWidgets('$editor from the Inbox: a click outside keeps it open, and '
        'leaving with a change asks first', (tester) async {
      final id = await add('Plan the offsite');
      await open(tester);
      await pick(tester, 'Plan the offsite');
      await press(tester, kind);
      // Unchanged: Esc leaves without asking.
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(Key(editor)), findsNothing);
      expect(find.byKey(const Key('discard-confirm')), findsNothing);

      await pick(tester, 'Plan the offsite');
      await press(tester, kind);
      await tester.enterText(find.byKey(Key(title)), 'Plan the offsite now');
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await settleApp(tester);
      expect(find.byKey(Key(editor)), findsOneWidget);
      await tester.tap(find.byKey(Key(cancel)));
      await settleApp(tester);
      expect(find.byKey(const Key('discard-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await settleApp(tester);
      expect(find.byKey(Key(editor)), findsNothing);
      expect(row(id), findsOneWidget);
    });
  }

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
