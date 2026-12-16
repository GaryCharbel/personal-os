import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/features/notes/presentation/notes_screen.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late NoteRepository notes;

  setUp(() async {
    db = newTestDatabase();
    notes = NoteRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_notes_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/notes',
    size: size ?? const Size(1440, 900),
  );

  Future<String> add(
    String title, {
    String body = '',
    LifeEnvironment env = LifeEnvironment.work,
    bool pinned = false,
    DateTime? editedAt,
  }) async {
    final id = await notes.create(
      environment: env,
      title: title,
      body: body,
      pinned: pinned,
    );
    if (editedAt != null) {
      await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
        NotesCompanion(updatedAt: Value(editedAt)),
      );
    }
    return id;
  }

  Future<List<Note>> all(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.notes).get()))!;

  Finder within(String section, String text) =>
      find.descendant(of: find.byKey(Key(section)), matching: find.text(text));

  testWidgets('nothing yet: says how to write one', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('notes-empty')), findsOneWidget);
    expect(find.text('No notes yet'), findsOneWidget);
  });

  testWidgets('cards: pinned first, with heading, preview and when edited', (
    tester,
  ) async {
    final trip = await add(
      'Trip',
      body: '- [ ] Book flights\n- [x] Passport',
      editedAt: DateTime(2020, 5, 4),
    );
    await add('Ideas', pinned: true);
    final untitled = await add('', body: '# Shopping\nMilk');
    await open(tester);
    expect(within('notes-pinned', 'Ideas'), findsOneWidget);
    expect(within('notes-others', 'Trip'), findsOneWidget);
    expect(find.text('Pinned'), findsOneWidget);
    expect(find.text('Others'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-preview-$trip'))).data,
      'Book flights\nPassport',
    );
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-footer-$trip'))).data,
      'Work · Edited 4 May 2020',
    );
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-heading-$untitled'))).data,
      'Shopping',
    );
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-preview-$untitled'))).data,
      'Milk',
    );
  });

  testWidgets('nothing pinned: no section titles', (tester) async {
    await add('Trip');
    await open(tester);
    expect(find.text('Pinned'), findsNothing);
    expect(find.text('Others'), findsNothing);
    expect(within('notes-others', 'Trip'), findsOneWidget);
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await add('Budget');
    final mine = await add('Recipes', env: LifeEnvironment.personal);
    await open(tester);
    expect(find.text('Budget'), findsOneWidget);
    expect(find.text('Recipes'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NotesScreen)),
    );
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(find.text('Budget'), findsNothing);
    expect(find.text('Recipes'), findsOneWidget);
    // (one side showing: the card doesn't repeat which)
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-footer-$mine'))).data,
      // ("today", or "yesterday" when the test runs across midnight)
      startsWith('Edited '),
    );
  });

  testWidgets('N writes a note, on the side being viewed', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.text('New note'), findsWidgets);
    await tester.enterText(find.byKey(const Key('note-title')), 'Trip');
    await tester.enterText(
      find.byKey(const Key('note-body')),
      'Book flights\nPack',
    );
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(find.text('Note added.'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    final n = (await all(tester)).single;
    expect(n.title, 'Trip');
    expect(n.body, 'Book flights\nPack');
    expect(n.environment, LifeEnvironment.work);
  });

  testWidgets('nothing written: says why it can’t be added', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('notes-new')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-problem')), findsOneWidget);
    expect(find.textContaining('Write something first'), findsOneWidget);
    // Fixing it clears the message.
    await tester.enterText(find.byKey(const Key('note-body')), 'Idea');
    await settleApp(tester);
    expect(find.byKey(const Key('note-problem')), findsNothing);
    expect(await all(tester), isEmpty);
  });

  testWidgets('clicking a card edits it; Ctrl+Enter saves', (tester) async {
    final id = await add('Trip', body: 'Book flights');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    expect(find.text('Edit note'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('note-body')), 'All booked');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(find.text('Note saved.'), findsOneWidget);
    expect((await all(tester)).single.body, 'All booked');
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-preview-$id'))).data,
      'All booked',
    );
  });

  testWidgets('leaving with something typed asks first', (tester) async {
    await add('Trip', body: 'Book flights');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('note-body')), 'Changed');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsOneWidget);
    expect(find.text('Changed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('note-cancel')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('note-discard-confirm')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect((await all(tester)).single.body, 'Book flights');
  });

  testWidgets('leaving with nothing changed just closes', (tester) async {
    await add('Trip');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(find.byKey(const Key('note-discard')), findsNothing);
  });

  testWidgets('pinning moves it to the top section, and back', (tester) async {
    final id = await add('Trip');
    await add('Ideas');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('note-pin-$id')));
    await settleApp(tester);
    expect(within('notes-pinned', 'Trip'), findsOneWidget);
    expect(within('notes-others', 'Ideas'), findsOneWidget);
    expect(find.byTooltip('Unpin'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('note-pin-$id')));
    await settleApp(tester);
    expect(find.text('Pinned'), findsNothing);
    expect(within('notes-others', 'Trip'), findsOneWidget);
  });

  testWidgets('deleting takes it away; Undo brings it back', (tester) async {
    final id = await add('Trip');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('note-delete-$id')));
    await settleApp(tester);
    expect(find.text('Deleted “Trip”.'), findsOneWidget);
    expect(find.byKey(const Key('notes-empty')), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.byKey(ValueKey('note-heading-$id')), findsOneWidget);
    expect((await all(tester)).single.deletedAt, isNull);
  });

  testWidgets('a second click on Delete keeps the first one’s Undo', (
    tester,
  ) async {
    final id = await add('Trip');
    await open(tester);
    final button = find.byKey(ValueKey('note-delete-$id'));
    final onPressed = tester.widget<IconButton>(button).onPressed!;
    onPressed();
    onPressed();
    await settleApp(tester);
    expect(find.text('Deleted “Trip”.'), findsOneWidget);
    expect(find.textContaining('no longer exists'), findsNothing);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.byKey(ValueKey('note-heading-$id')), findsOneWidget);
  });

  testWidgets('a note deleted meanwhile: saving says so and keeps the text', (
    tester,
  ) async {
    final id = await add('Trip', body: 'Book flights');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.runAsync(() => notes.softDelete(id));
    await tester.enterText(find.byKey(const Key('note-body')), 'New text');
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(find.textContaining('no longer exists'), findsOneWidget);
    expect(find.byKey(const Key('note-editor')), findsOneWidget);
    expect(find.text('New text'), findsOneWidget);
  });

  testWidgets('fits the smallest window, long text included', (tester) async {
    await add(
      'A very long title that goes on and on well past what a card can show',
      body: List.filled(
        30,
        'A long line of text that wraps and wraps.',
      ).join('\n'),
      pinned: true,
    );
    for (var i = 0; i < 9; i++) {
      await add('Note $i', body: 'Text $i');
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('notes-new')));
    await settleApp(tester);
    await tester.enterText(
      find.byKey(const Key('note-body')),
      List.filled(40, 'line').join('\n'),
    );
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
  });
}
