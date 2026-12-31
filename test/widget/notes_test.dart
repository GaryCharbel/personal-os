import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/notes/application/note_actions.dart';
import 'package:personal_os/features/notes/presentation/notes_screen.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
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

  Future<void> open(
    WidgetTester tester, {
    Size? size,
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/notes',
    size: size ?? const Size(1440, 900),
    settings: settings,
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

  /// From reading a note to writing it.
  Future<void> write(WidgetTester tester) async {
    expect(find.byKey(const Key('note-reading')), findsOneWidget);
    await tester.tap(find.text('WRITE'));
    await settleApp(tester);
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
      'Work · 1/2 done · Edited 4 May 2020',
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

  testWidgets('the section counts read straight on the light page, with no '
      'card behind them (glass 0)', (tester) async {
    await add('Trip');
    await add('Ideas', pinned: true);
    await open(
      tester,
      settings: const AppSettings(
        themeMode: AppThemeMode.light,
        glassIntensity: 0,
      ),
    );
    for (final section in ['pinned', 'others']) {
      final pill = find.byKey(ValueKey('notes-count-$section'));
      expect(tester.widget<Pill>(pill).onCard, isFalse, reason: section);
      // Against the page and its tint under every glow at full strength.
      expectReadablePill(tester, '1', within: pill);
    }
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
    await write(tester);
    expect(find.text('Edit note'), findsOneWidget);
    expect(find.byKey(const Key('note-reading')), findsNothing);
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
    await write(tester);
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

  testWidgets('a note opens for reading, formatted', (tester) async {
    await add(
      'Plan',
      body:
          '## Steps\n\nFirst **this**, then *that*.\n\n'
          '- one\n- two\n\n1. alpha\n2. beta\n\n> quoted\n\n'
          '```\ncode here\n```\n\nSee https://example.com now.',
    );
    await open(tester);
    await tester.tap(find.text('Plan'));
    await settleApp(tester);
    expect(find.text('Note'), findsOneWidget);
    expect(find.byKey(const Key('note-body')), findsNothing);
    final pane = find.byKey(const Key('note-reading'));
    Finder shown(String text) => find.descendant(
      of: pane,
      matching: find.textContaining(text, findRichText: true),
    );
    expect(shown('Steps'), findsOneWidget);
    // (the marks are gone)
    expect(shown('##'), findsNothing);
    expect(shown('**'), findsNothing);
    expect(shown('First this, then that.'), findsOneWidget);
    expect(shown('one'), findsOneWidget);
    expect(shown('2.'), findsOneWidget);
    expect(shown('quoted'), findsOneWidget);
    expect(shown('code here'), findsOneWidget);
    expect(find.byTooltip('https://example.com'), findsOneWidget);
    // Nothing to save: one way out.
    expect(find.byKey(const Key('note-save')), findsNothing);
    await tester.tap(find.byKey(const Key('note-close')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
  });

  testWidgets('ticking a checklist line saves it at once', (tester) async {
    final id = await add(
      'Trip',
      body: '- [ ] Flights\n- [x] Passport\n- [ ] Bag',
    );
    await open(tester);
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-footer-$id'))).data,
      contains('1/3 done'),
    );
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.tap(find.byKey(const ValueKey('note-task-2')));
    await settleApp(tester);
    expect(
      (await all(tester)).single.body,
      '- [ ] Flights\n- [x] Passport\n- [x] Bag',
    );
    // Unticking too.
    await tester.tap(find.byKey(const ValueKey('note-task-1')));
    await settleApp(tester);
    expect(
      (await all(tester)).single.body,
      '- [ ] Flights\n- [ ] Passport\n- [x] Bag',
    );
    // Saved already: nothing to ask on the way out.
    expect(find.byKey(const Key('note-close')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(ValueKey('note-footer-$id'))).data,
      contains('1/3 done'),
    );
  });

  testWidgets('a checklist the text and the view disagree on isn’t tickable', (
    tester,
  ) async {
    await add(
      'Odd',
      body: 'text\n\n    - [ ] indented code\n\n- [ ] real\n- - [ ] doubled',
    );
    await open(tester);
    await tester.tap(find.text('Odd'));
    await settleApp(tester);
    expect(find.byKey(const ValueKey('note-task-0')), findsNothing);
    expect(find.byKey(const ValueKey('note-task-fixed-0')), findsOneWidget);
    expect(
      find.byTooltip(
        'This checklist can’t be ticked here. Switch to Write and change '
        'it in the text.',
      ),
      findsWidgets,
    );
  });

  testWidgets('a tick on a note deleted meanwhile says so and goes back', (
    tester,
  ) async {
    final id = await add('Trip', body: '- [ ] Flights');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.runAsync(() => notes.softDelete(id));
    await tester.tap(find.byKey(const ValueKey('note-task-0')));
    await settleApp(tester);
    expect(find.textContaining('no longer exists'), findsOneWidget);
    expect((await all(tester)).single.body, '- [ ] Flights');
    expect(
      tester
          .widget<AnimatedCheck>(find.byKey(const ValueKey('note-task-0')))
          .checked,
      isFalse,
    );
  });

  testWidgets('the keyboard is where the typing goes', (tester) async {
    bool typingIn(String key) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    await add('Only a title');
    await add('Trip', body: 'Text');
    await open(tester);
    // A new note: the title.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(typingIn('note-title'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    // A note with no text yet: its text.
    await tester.tap(find.text('Only a title'));
    await settleApp(tester);
    expect(typingIn('note-body'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    // Reading: Escape works without a click, and switching to Write puts
    // the keyboard in the text.
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.tap(find.text('WRITE'));
    await settleApp(tester);
    expect(typingIn('note-body'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('note-editor')), findsNothing);
  });

  testWidgets('a picture reads as a link to it', (tester) async {
    await add('Pic', body: 'Look: ![the plan](https://example.com/p.png)');
    await open(tester);
    await tester.tap(find.text('Pic'));
    await settleApp(tester);
    expect(find.byTooltip('https://example.com/p.png'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('note-reading')),
        matching: find.textContaining('the plan', findRichText: true),
      ),
      findsWidgets,
    );
  });

  testWidgets('a tick with other unsaved changes waits for Save', (
    tester,
  ) async {
    await add('Trip', body: '- [ ] Flights');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('note-title')), 'Trip to Rome');
    await tester.tap(find.byKey(const ValueKey('note-task-0')));
    await settleApp(tester);
    var n = (await all(tester)).single;
    expect(n.body, '- [ ] Flights');
    expect(n.title, 'Trip');
    await tester.tap(find.byKey(const Key('note-save')));
    await settleApp(tester);
    n = (await all(tester)).single;
    expect(n.body, '- [x] Flights');
    expect(n.title, 'Trip to Rome');
  });

  testWidgets('Ctrl+E switches between reading and writing', (tester) async {
    await add('Trip', body: 'Some **bold** text');
    await open(tester);
    await tester.tap(find.text('Trip'));
    await settleApp(tester);
    Future<void> ctrlE() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
    }

    await ctrlE();
    expect(find.byKey(const Key('note-body')), findsOneWidget);
    expect(find.text('Some **bold** text'), findsOneWidget);
    await ctrlE();
    expect(find.byKey(const Key('note-reading')), findsOneWidget);
  });

  testWidgets('a link opens web addresses only', (tester) async {
    final opened = <Uri>[];
    await add(
      'Links',
      body: '[site](https://example.com/a) and [file](file:///C:/x.exe)',
    );
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/notes',
      overrides: [
        linkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    await tester.tap(find.text('Links'));
    await settleApp(tester);
    await tester.tap(find.byTooltip('https://example.com/a'));
    await settleApp(tester);
    expect(opened.single.toString(), 'https://example.com/a');
    await tester.tap(find.byTooltip('file:///C:/x.exe'));
    await settleApp(tester);
    expect(opened, hasLength(1));
    expect(find.textContaining('That link wasn’t opened'), findsOneWidget);
  });

  testWidgets('a new note starts in writing; an empty one says so', (
    tester,
  ) async {
    await add('Only a title');
    await open(tester);
    await tester.tap(find.byKey(const Key('notes-new')));
    await settleApp(tester);
    expect(find.byKey(const Key('note-body')), findsOneWidget);
    await tester.tap(find.text('READ'));
    await settleApp(tester);
    expect(find.textContaining('Nothing written yet'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    // (a note with no text opens for writing)
    await tester.tap(find.text('Only a title'));
    await settleApp(tester);
    expect(find.byKey(const Key('note-body')), findsOneWidget);
  });

  group('search and tags', () {
    Future<void> seed() async {
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'Trip to Rome',
        body: 'Book flights',
        tags: ['travel'],
      );
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'Ideas',
        body: 'Cooking school',
        tags: ['someday', 'travel'],
      );
      await notes.create(environment: LifeEnvironment.work, title: 'Budget');
    }

    testWidgets('typing in the search narrows the cards', (tester) async {
      await seed();
      await open(tester);
      await tester.enterText(find.byKey(const Key('notes-search')), 'ROME fli');
      await settleApp(tester);
      expect(find.text('Trip to Rome'), findsOneWidget);
      expect(find.text('Ideas'), findsNothing);
      expect(find.text('Budget'), findsNothing);
      await tester.tap(find.byKey(const Key('notes-search-clear')));
      await settleApp(tester);
      expect(find.text('Budget'), findsOneWidget);
    });

    testWidgets('nothing matches: says so, and one click shows all again', (
      tester,
    ) async {
      await seed();
      await open(tester);
      await tester.enterText(find.byKey(const Key('notes-search')), 'zzz');
      await settleApp(tester);
      expect(find.byKey(const Key('notes-no-match')), findsOneWidget);
      expect(find.textContaining('3 notes are hidden'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notes-clear-filters')));
      await settleApp(tester);
      expect(find.text('Trip to Rome'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('notes-search')))
            .controller!
            .text,
        '',
      );
    });

    testWidgets('a tag narrows to its notes; again shows all', (tester) async {
      await seed();
      await open(tester);
      final someday = (await tester.runAsync(
        () => db.select(db.tags).get(),
      ))!.firstWhere((t) => t.name == 'someday');
      // Cards show their tags; the filter shows how many notes each has.
      expect(find.text('#someday  #travel'), findsOneWidget);
      expect(find.text('#travel  2'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('notes-tag-${someday.id}')));
      await settleApp(tester);
      expect(find.text('Ideas'), findsOneWidget);
      expect(find.text('Trip to Rome'), findsNothing);
      // A picked tag keeps its own fill over the theme's chip colours.
      final chip = find.byKey(ValueKey('notes-tag-${someday.id}'));
      final fill =
          tester
                  .widget<Ink>(
                    find.descendant(of: chip, matching: find.byType(Ink)),
                  )
                  .decoration!
              as ShapeDecoration;
      expect(
        fill.color,
        tester.element(chip).glass.accent.withValues(alpha: 0.35),
      );
      await tester.tap(find.byKey(ValueKey('notes-tag-${someday.id}')));
      await settleApp(tester);
      expect(find.text('Trip to Rome'), findsOneWidget);
    });

    testWidgets('no tags in view: no filter row', (tester) async {
      await add('Plain');
      await open(tester);
      expect(find.byKey(const Key('notes-tags')), findsNothing);
    });

    testWidgets('/ goes to the search; N typed there is a letter', (
      tester,
    ) async {
      await seed();
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await settleApp(tester);
      final field = tester.widget<TextField>(
        find.byKey(const Key('notes-search')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsNothing);
      // Escape clears what's typed, then leaves the field.
      await tester.enterText(find.byKey(const Key('notes-search')), 'rome');
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(field.controller!.text, '');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(field.focusNode!.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsOneWidget);
    });

    testWidgets('tags are added and removed in the editor', (tester) async {
      await seed();
      await open(tester);
      await tester.tap(find.text('Trip to Rome'));
      await settleApp(tester);
      expect(find.byKey(const ValueKey('note-tag-travel')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('note-add-tag')),
        '#Italy, 2027',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(find.byKey(const ValueKey('note-tag-Italy')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-tag-2027')), findsOneWidget);
      await tester.tap(find.byTooltip('Remove #travel'));
      await settleApp(tester);
      // One typed but not yet added is saved too.
      await tester.enterText(find.byKey(const Key('note-add-tag')), 'summer');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsNothing);
      final note = (await all(
        tester,
      )).firstWhere((n) => n.title == 'Trip to Rome');
      final saved = await tester.runAsync(() => notes.getNoteTags(note.id));
      expect(saved!.map((t) => t.name), ['2027', 'Italy', 'summer']);
      expect(find.text('#2027  #Italy  #summer'), findsOneWidget);
    });

    testWidgets('Enter keeps the keyboard in the tag field and the search', (
      tester,
    ) async {
      await seed();
      await open(tester);
      bool typingIn(String key) => tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus;
      await tester.enterText(find.byKey(const Key('notes-search')), 'rome');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settleApp(tester);
      expect(typingIn('notes-search'), isTrue);
      await tester.tap(find.text('Trip to Rome'));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-add-tag')), 'one');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(typingIn('note-add-tag'), isTrue);
      expect(find.byKey(const ValueKey('note-tag-one')), findsOneWidget);
      // So the dialog's shortcuts still work: Ctrl+Enter saves.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsNothing);
      expect(find.text('#one  #travel'), findsOneWidget);
    });

    testWidgets('a second click while a note opens doesn’t open it twice', (
      tester,
    ) async {
      await seed();
      await open(tester);
      await tester.tap(find.text('Trip to Rome'));
      await tester.tap(find.text('Trip to Rome'), warnIfMissed: false);
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsOneWidget);
    });

    testWidgets('a tick keeps the note’s tags', (tester) async {
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'List',
        body: '- [ ] one',
        tags: ['keep'],
      );
      await open(tester);
      await tester.tap(find.text('List'));
      await settleApp(tester);
      await tester.tap(find.byKey(const ValueKey('note-task-0')));
      await settleApp(tester);
      final tags = await tester.runAsync(() => notes.getNoteTags(id));
      expect(tags!.single.name, 'keep');
      expect((await all(tester)).single.body, '- [x] one');
    });

    testWidgets('the same tag name on both sides says which is which', (
      tester,
    ) async {
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'A',
        tags: ['home'],
      );
      await notes.create(
        environment: LifeEnvironment.personal,
        title: 'B',
        tags: ['home', 'garden'],
      );
      await open(tester);
      expect(find.text('#home (Work)  1'), findsOneWidget);
      expect(find.text('#home (Personal)  1'), findsOneWidget);
      expect(find.text('#garden  1'), findsOneWidget);
    });

    testWidgets('a new note takes tags', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('notes-new')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-title')), 'Idea');
      await tester.enterText(find.byKey(const Key('note-add-tag')), 'someday');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect(find.text('#someday'), findsOneWidget);
      expect(find.text('#someday  1'), findsOneWidget);
    });

    testWidgets('a tag typed and left asks before closing', (tester) async {
      await seed();
      await open(tester);
      await tester.tap(find.text('Budget'));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-add-tag')), 'money');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note-cancel')));
      await settleApp(tester);
      expect(find.byKey(const Key('note-discard')), findsOneWidget);
    });

    testWidgets('fits the smallest window with many tags', (tester) async {
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'Tagged',
        body: 'Text',
        tags: [for (var i = 0; i < 18; i++) 'a-rather-long-tag-name-$i'],
      );
      await open(tester, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Tagged'));
      await settleApp(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('a note and its project', () {
    late ProjectRepository projects;
    setUp(() => projects = ProjectRepository(db, ActivityRepository(db)));

    /// Down the dashboard (its cards are built as they come into view).
    Future<void> toEnd(WidgetTester tester) async {
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('project-dashboard')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var i = 0; i < 3; i++) {
        list.position.jumpTo(list.position.maxScrollExtent);
        await settleApp(tester);
      }
    }

    Future<void> pick(WidgetTester tester, String name) async {
      await tester.tap(find.byKey(const Key('note-project')));
      await settleApp(tester);
      await tester.tap(find.text(name).last);
      await settleApp(tester);
    }

    testWidgets('picked in the editor, shown on the card', (tester) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      await projects.create(
        name: 'Garden',
        environment: LifeEnvironment.personal,
      );
      final id = await add('Plan');
      await open(tester);
      await tester.tap(find.text('Plan'));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-project')));
      await settleApp(tester);
      // Only projects on the note's side.
      expect(find.text('Garden'), findsNothing);
      await tester.tap(find.text('Website').last);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect((await all(tester)).single.projectId, site);
      expect(
        tester.widget<Text>(find.byKey(ValueKey('note-footer-$id'))).data,
        allOf(startsWith('Work · Edited '), isNot(contains('Website'))),
      );
      // (the project has a line of its own)
      expect(
        tester.widget<Text>(find.byKey(ValueKey('note-links-$id'))).data,
        'Website',
      );
      // And taken off again.
      await tester.tap(find.text('Plan'));
      await settleApp(tester);
      await pick(tester, 'No project');
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect((await all(tester)).single.projectId, isNull);
    });

    testWidgets('a new note changing side drops its project', (tester) async {
      await projects.create(name: 'Website', environment: LifeEnvironment.work);
      await open(tester);
      await tester.tap(find.byKey(const Key('notes-new')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-title')), 'Idea');
      await pick(tester, 'Website');
      await tester.tap(find.text('PERSONAL').last);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      final n = (await all(tester)).single;
      expect(n.environment, LifeEnvironment.personal);
      expect(n.projectId, isNull);
    });

    testWidgets('a project’s dashboard lists its notes and writes new ones', (
      tester,
    ) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.personal,
      );
      await notes.create(
        environment: LifeEnvironment.personal,
        title: 'Redirects',
        body: '- [x] map\n- [ ] test',
        projectId: site,
      );
      await add('Unrelated');
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$site',
      );
      final card = find.byKey(const Key('project-linked-notes'));
      await toEnd(tester);
      expect(
        find.descendant(of: card, matching: find.text('Redirects')),
        findsOneWidget,
      );
      expect(find.text('Unrelated'), findsNothing);
      expect(
        find.descendant(of: card, matching: find.textContaining('1/2 done')),
        findsOneWidget,
      );
      // A new one from here is on the project's side and linked to it.
      await tester.tap(find.byKey(const Key('project-note-add')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-title')), 'Launch day');
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      final made = (await all(
        tester,
      )).firstWhere((n) => n.title == 'Launch day');
      expect(made.projectId, site);
      expect(made.environment, LifeEnvironment.personal);
      expect(
        find.descendant(of: card, matching: find.text('Launch day')),
        findsOneWidget,
      );
      // Clicking one opens it.
      await tester.tap(
        find.descendant(of: card, matching: find.text('Redirects')),
      );
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsOneWidget);
    });

    testWidgets('a project deleted meanwhile: saving says what to change', (
      tester,
    ) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      await add('Plan');
      await open(tester);
      await tester.tap(find.text('Plan'));
      await settleApp(tester);
      await pick(tester, 'Website');
      await tester.runAsync(() => projects.softDelete(site));
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect(
        find.text(
          'Couldn’t save the note: that project no longer exists. Pick '
          'another project, or No project. Nothing was changed.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('note-editor')), findsOneWidget);
      expect((await all(tester)).single.projectId, isNull);
    });

    testWidgets('a note of a deleted project shows it, and keeps it', (
      tester,
    ) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Plan',
        body: 'Text',
        projectId: site,
      );
      await projects.softDelete(site);
      await open(tester);
      // (its card doesn't name a project that isn't there)
      expect(find.byKey(ValueKey('note-links-$id')), findsNothing);
      await tester.tap(find.text('Plan'));
      await settleApp(tester);
      expect(find.text('A deleted project'), findsOneWidget);
      // Nothing to save, so the link stays for when it's restored.
      expect(find.byKey(const Key('note-close')), findsOneWidget);
      // Taking it off is a visible change.
      await pick(tester, 'No project');
      expect(find.byKey(const Key('note-save')), findsOneWidget);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect((await all(tester)).single.projectId, isNull);
    });

    testWidgets('a note written for a project stays on its side', (
      tester,
    ) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$site',
      );
      await toEnd(tester);
      await tester.tap(find.byKey(const Key('project-note-add')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('note-title')), 'Launch');
      await tester.tap(find.text('PERSONAL').last, warnIfMissed: false);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      final n = (await all(tester)).single;
      expect(n.environment, LifeEnvironment.work);
      expect(n.projectId, site);
    });

    testWidgets('many linked notes: the first ones, and how many more', (
      tester,
    ) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      for (var i = 0; i < 11; i++) {
        await notes.create(
          environment: LifeEnvironment.work,
          title: 'A note with quite a long title to see it shorten, no. $i',
          projectId: site,
        );
      }
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$site',
        size: const Size(1100, 700),
      );
      await toEnd(tester);
      expect(find.text('3 more in Notes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no notes linked: says how to write one', (tester) async {
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$site',
        size: const Size(1100, 700),
      );
      await toEnd(tester);
      expect(find.text('No notes linked'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('a note and its task', () {
    late TaskRepository tasks;
    setUp(() => tasks = TaskRepository(db, ActivityRepository(db)));

    testWidgets('written from the task’s details, listed there, named on '
        'its card', (tester) async {
      final site = await ProjectRepository(
        db,
        ActivityRepository(db),
      ).create(name: 'Launch', environment: LifeEnvironment.personal);
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.personal,
        projectId: site,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await tester.tap(find.text('Book venue'));
      await settleApp(tester);
      final add = find.byKey(const Key('task-add-note'));
      await tester.ensureVisible(add);
      await settleApp(tester);
      await tester.tap(add);
      await settleApp(tester);
      // The task is shown, and the note is on its side.
      expect(
        find.descendant(
          of: find.byKey(const Key('note-task')),
          matching: find.text('Book venue'),
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('note-title')),
        'Venue options',
      );
      await tester.tap(find.text('WORK').last, warnIfMissed: false);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      final n = (await all(tester)).single;
      expect(n.taskId, task);
      expect(n.projectId, site);
      expect(n.environment, LifeEnvironment.personal);
      // Listed in the task's details; clicking it opens it.
      final row = find.byKey(ValueKey('task-note-${n.id}'));
      expect(row, findsOneWidget);
      await tester.tap(row);
      await settleApp(tester);
      expect(find.byKey(const Key('note-editor')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      // Its card names the task.
      GoRouter.of(tester.element(find.byType(AppShell))).go('/notes');
      await settleApp(tester);
      expect(
        tester.widget<Text>(find.byKey(ValueKey('note-links-${n.id}'))).data,
        'Task: Book venue · Launch',
      );
    });

    testWidgets('a task of a deleted project: its new note has no project', (
      tester,
    ) async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final site = await projects.create(
        name: 'Launch',
        environment: LifeEnvironment.work,
      );
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
        projectId: site,
      );
      await projects.softDelete(site);
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await tester.tap(find.text('Book venue'));
      await settleApp(tester);
      // (nothing linked yet: it says so once it knows)
      expect(
        tester.widget<Text>(find.byKey(const Key('task-notes-state'))).data,
        'None linked',
      );
      final add = find.byKey(const Key('task-add-note'));
      await tester.ensureVisible(add);
      await settleApp(tester);
      await tester.tap(add);
      await settleApp(tester);
      expect(find.text('A deleted project'), findsNothing);
      await tester.enterText(find.byKey(const Key('note-title')), 'Options');
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      final n = (await all(tester)).single;
      expect(n.taskId, task);
      expect(n.projectId, isNull);
    });

    testWidgets('the link is taken off in the note', (tester) async {
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
      );
      await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
      );
      await open(tester);
      await tester.tap(find.text('Venue options'));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('note-task-remove')));
      await settleApp(tester);
      expect(find.byKey(const Key('note-task')), findsNothing);
      await tester.tap(find.byKey(const Key('note-save')));
      await settleApp(tester);
      expect((await all(tester)).single.taskId, isNull);
    });

    group('its row in the task’s details', () {
      /// Opens the details of a task with one linked note, edited at
      /// [editedAt] (by default last year: the longest "Edited …" label),
      /// at [scale] times the text size, in the smallest window.
      Future<String> openRow(
        WidgetTester tester, {
        required double scale,
        DateTime? editedAt,
      }) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final task = await tasks.create(
          title: 'Book venue',
          environment: LifeEnvironment.work,
        );
        final id = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Venue options for the website relaunch party',
          taskId: task,
        );
        await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
          NotesCompanion(
            updatedAt: Value(editedAt ?? DateTime(2025, 11, 30, 9)),
          ),
        );
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          location: '/tasks',
          size: const Size(1100, 700),
          overrides: [todayProvider.overrideWithValue(DateTime(2026, 3, 9))],
        );
        await tester.tap(find.text('Book venue'));
        await settleApp(tester);
        // The details are a lazy list: scroll down to the row (holding on
        // to the list itself, as its top scrolls out of the tree).
        final details = tester.widget(
          find
              .ancestor(
                of: find.byKey(const Key('detail-title')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('task-note-$id')),
          200,
          scrollable: find.byWidget(details),
        );
        await settleApp(tester);
        return id;
      }

      RenderParagraph paragraph(WidgetTester tester, String id, Pattern text) =>
          tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byKey(ValueKey('task-note-$id')),
              matching: find.textContaining(text),
            ),
          );

      testWidgets('at double text size: nothing overflows, the title '
          'keeps room', (tester) async {
        final id = await openRow(tester, scale: 2);
        expect(tester.takeException(), isNull);
        final title = tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey('task-note-$id')),
            matching: find.textContaining('Venue options'),
          ),
        );
        final row = tester.getRect(find.byKey(ValueKey('task-note-$id')));
        // The label takes at most half the row; the title keeps the rest.
        expect(title.width, greaterThan(row.width / 3));
        expect(
          paragraph(tester, id, 'Edited').didExceedMaxLines,
          isTrue,
          reason: 'the label shrinks to one line, with an ellipsis',
        );
      });

      testWidgets('at normal text size: fits the smallest window', (
        tester,
      ) async {
        final id = await openRow(tester, scale: 1);
        expect(tester.takeException(), isNull);
        final title = tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey('task-note-$id')),
            matching: find.textContaining('Venue options'),
          ),
        );
        final row = tester.getRect(find.byKey(ValueKey('task-note-$id')));
        expect(title.width, greaterThan(row.width / 3));
      });

      testWidgets('with room for it: the label is shown in full', (
        tester,
      ) async {
        // (A short label: the test font draws every letter as wide as it
        // is tall, so last year's date takes over half the row here, which
        // it doesn't with the app's font.)
        final id = await openRow(
          tester,
          scale: 1,
          editedAt: DateTime(2026, 3, 3, 9),
        );
        expect(find.text('Edited 3 Mar'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(paragraph(tester, id, 'Edited').didExceedMaxLines, isFalse);
      });
    });

    testWidgets('a note of a deleted task says so, and keeps the link', (
      tester,
    ) async {
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
      );
      await tasks.softDelete([task]);
      await open(tester);
      expect(find.byKey(ValueKey('note-links-$id')), findsNothing);
      await tester.tap(find.text('Venue options'));
      await settleApp(tester);
      expect(find.text('A deleted task'), findsOneWidget);
      await tester.tap(find.byKey(const Key('note-close')));
      await settleApp(tester);
      expect((await all(tester)).single.taskId, task);
    });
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
    await write(tester);
    await tester.runAsync(() => notes.softDelete(id));
    await tester.enterText(find.byKey(const Key('note-body')), 'New text');
    await tester.pump();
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

  testWidgets(
    'fits the smallest window with a long task, project and tags on a card',
    (tester) async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final tasks = TaskRepository(db, ActivityRepository(db));
      const projectName =
          'Website relaunch for the whole product line, phase two and three';
      const taskTitle =
          'Book a venue for the launch party with room for everyone invited';
      final site = await projects.create(
        name: projectName,
        environment: LifeEnvironment.work,
      );
      final task = await tasks.create(
        title: taskTitle,
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title:
            'A very long title that goes on and on well past what a card can '
            'show',
        body: 'One\nTwo\nThree\nFour\nFive',
        taskId: task,
        projectId: site,
        tags: ['launch', 'venues'],
      );
      await open(tester, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
      final links = tester.widget<Text>(find.byKey(ValueKey('note-links-$id')));
      expect(links.data, 'Task: $taskTitle · $projectName');
      // (tags and links each take a line from the text)
      expect(
        tester.widget<Text>(find.byKey(ValueKey('note-preview-$id'))).maxLines,
        3,
      );
      expect(find.byKey(ValueKey('note-tags-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('note-footer-$id')), findsOneWidget);
    },
  );

  testWidgets('a link to one note opens it to read; a link to a note that '
      'is gone says so', (tester) async {
    final id = await add(
      'Relaunch retro',
      body: 'What went well: the new menu.',
    );
    final gone = await add('Old plan', body: 'Out of date.');
    await notes.softDelete(gone);
    await open(tester);
    void go(String location) =>
        GoRouter.of(tester.element(find.byType(AppShell))).go(location);
    String location() => GoRouter.of(
      tester.element(find.byType(AppShell)),
    ).routerDelegate.currentConfiguration.uri.toString();

    go('/notes?id=$id');
    await settleApp(tester);
    expect(find.byKey(const Key('note-reading')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('note-reading')),
        matching: find.textContaining('the new menu'),
      ),
      findsOneWidget,
    );
    // The link is used up: the page's address is plain Notes again, so the
    // same note can be opened again later.
    expect(location(), '/notes');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('note-reading')), findsNothing);
    go('/notes?id=$id');
    await settleApp(tester);
    expect(find.byKey(const Key('note-reading')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);

    go('/notes?id=$gone');
    await settleApp(tester);
    expect(find.byKey(const Key('note-reading')), findsNothing);
    expect(
      find.text(
        'That note no longer exists, so there’s nothing to open. Write it '
        'again if you still need it.',
      ),
      findsOneWidget,
    );
    expect(location(), '/notes');
  });
}
