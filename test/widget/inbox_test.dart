import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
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
    tmp = await Directory.systemTemp.createTemp('pos_inbox_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    AppSettings settings = const AppSettings(),
    String location = '/inbox',
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: location,
    size: size,
    settings: settings,
    overrides: [
      nowProvider.overrideWithValue(now),
      todayProvider.overrideWithValue(DateTime(2026, 3, 18)),
    ],
  );

  /// Keeps [content], captured [ago] before the test's now.
  Future<String> add(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
    Duration ago = const Duration(hours: 1),
  }) async {
    final id = await inbox.add(content, kind: kind, env: env);
    await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(createdAt: Value(now.subtract(ago))),
    );
    return id;
  }

  Future<List<InboxItem>> waiting(WidgetTester tester) async =>
      (await tester.runAsync(() => inbox.watchOpen().first))!;

  Finder row(String id) => find.byKey(ValueKey('inbox-item-$id'));

  FocusNode? focused() => FocusManager.instance.primaryFocus;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settleApp(tester);
  }

  testWidgets('nothing waiting: says how to capture', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('inbox-empty')), findsOneWidget);
    expect(find.text('Nothing waiting.'), findsOneWidget);
    expect(
      find.text('Ctrl+Space captures; Alt+Enter keeps it here.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('nav-count-inbox')), findsNothing);
  });

  testWidgets('lists what is waiting, newest first, with its kind, side '
      'and when it was captured', (tester) async {
    final old = await add(
      'Book the dentist',
      kind: InboxKind.reminder,
      env: LifeEnvironment.personal,
      ago: const Duration(days: 2),
    );
    final fresh = await add(
      'Idea for the launch video',
      kind: InboxKind.idea,
      ago: const Duration(hours: 3),
    );
    await open(tester);
    final list = find.byKey(const Key('inbox-list'));
    expect(list, findsOneWidget);
    expect(
      tester.getTopLeft(row(fresh)).dy,
      lessThan(tester.getTopLeft(row(old)).dy),
    );
    expect(
      find.descendant(of: row(fresh), matching: find.text('Idea')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row(fresh),
        matching: find.text('Captured 3 hours ago'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('inbox-side-$fresh')), findsNothing);
    expect(
      find.descendant(of: row(old), matching: find.text('Personal')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row(old), matching: find.text('Captured 2 days ago')),
      findsOneWidget,
    );
    // The sidebar counts them.
    expect(
      find.descendant(
        of: find.byKey(const Key('nav-count-inbox')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the count in the page header reads straight on the light '
      'page, with no card behind it (glass 0)', (tester) async {
    await add('Book the dentist');
    await add('Idea for the launch video');
    await open(
      tester,
      settings: const AppSettings(
        themeMode: AppThemeMode.light,
        glassIntensity: 0,
      ),
    );
    final pill = find.byKey(const Key('inbox-count'));
    expect(tester.widget<Pill>(pill).onCard, isFalse);
    // Against the page and its tint under every glow at full strength.
    expectReadablePill(tester, '2', within: pill);
  });

  testWidgets('follows the Work/Personal view; items without a side show in '
      'both', (tester) async {
    final work = await add('Send the invoice', env: LifeEnvironment.work);
    final home = await add('Water plants', env: LifeEnvironment.personal);
    final either = await add('Read about habits');
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(row(work), findsOneWidget);
    expect(row(either), findsOneWidget);
    expect(row(home), findsNothing);
  });

  testWidgets('N adds an item; the page has the keyboard again after', (
    tester,
  ) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
    // Typing N in the field is a letter, not a second editor.
    await tester.enterText(find.byKey(const Key('inbox-text')), 'Ask Nina');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pump();
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
    await tester.tap(find.text('IDEA'));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(find.byKey(const Key('inbox-editor')), findsNothing);
    expect(find.text('Kept in your Inbox.'), findsOneWidget);
    final items = await waiting(tester);
    expect(items.single.content, 'Ask Nina');
    expect(items.single.kind, InboxKind.idea);
    expect(items.single.environment, isNull, reason: 'viewing both sides');
    expect(find.text('Ask Nina'), findsOneWidget);
    // N again opens another.
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
  });

  testWidgets('leaving the editor with text typed asks first', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('inbox-new')));
    await settleApp(tester);
    await tester.enterText(
      find.byKey(const Key('inbox-text')),
      'Half a thought',
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
    // Keep editing is the primary choice: Enter picks it, and the text
    // field has the keyboard again.
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const Key('discard-prompt')), findsNothing);
    expect(find.text('Half a thought'), findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('inbox-text')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.focusNode.hasFocus, isTrue);
    await tester.tap(find.byKey(const Key('inbox-cancel')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settleApp(tester);
    expect(find.byKey(const Key('inbox-editor')), findsNothing);
    expect(await waiting(tester), isEmpty);
  });

  testWidgets('Delete on the focused row deletes it, with Undo; the next '
      'row gets the keyboard', (tester) async {
    final first = await add('First', ago: const Duration(minutes: 5));
    final second = await add('Second', ago: const Duration(minutes: 10));
    await open(tester);
    await tester.tap(find.text('First'));
    await settleApp(tester);
    await press(tester, LogicalKeyboardKey.delete);
    expect(row(first), findsNothing);
    expect(find.text('Deleted “First”.'), findsOneWidget);
    expect(focused()?.debugLabel, 'inbox $second');

    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(row(first), findsOneWidget);
    expect((await waiting(tester)).map((i) => i.content), ['First', 'Second']);

    // The bin button does the same.
    await tester.tap(find.byKey(ValueKey('inbox-delete-$second')));
    await settleApp(tester);
    expect(row(second), findsNothing);
  });

  testWidgets('a click on an unpicked row’s bin: the next row is not given '
      'the keyboard (so it isn’t outlined)', (tester) async {
    final first = await add('First', ago: const Duration(minutes: 5));
    final second = await add('Second', ago: const Duration(minutes: 10));
    await open(tester);
    final before = focused();
    await tester.tap(find.byKey(ValueKey('inbox-delete-$first')));
    await settleApp(tester);
    expect(row(first), findsNothing);
    expect(row(second), findsOneWidget);
    expect(focused()?.debugLabel, isNot('inbox $second'));
    expect(focused(), before);
  });

  testWidgets('Tab reaches the rows; the focused one is outlined', (
    tester,
  ) async {
    final id = await add('Only one');
    await open(tester);
    var reached = false;
    for (var i = 0; i < 40 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      reached = focused()?.debugLabel == 'inbox $id';
    }
    expect(reached, isTrue);
    await settleApp(tester);
    final ring = tester.widget<Container>(
      find.byKey(ValueKey('inbox-focus-ring-$id')),
    );
    final border =
        (ring.foregroundDecoration! as BoxDecoration).border! as Border;
    expect(border.top.width, 2, reason: 'a 2 px outline, drawn over the card');
    await press(tester, LogicalKeyboardKey.delete);
    expect(await waiting(tester), isEmpty);
    expect(find.byKey(const Key('inbox-empty')), findsOneWidget);
  });

  testWidgets('the Inbox comes after the existing pages, which keep their '
      'Ctrl+numbers; its own opens it', (tester) async {
    final main = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList();
    expect(main.take(7).map((s) => s.id), [
      'overview',
      'my-day',
      'tasks',
      'calendar',
      'reminders',
      'projects',
      'notes',
    ]);
    expect(main.indexWhere((s) => s.id == 'inbox'), greaterThan(6));

    /// The section's Ctrl+number, from its place; null past 9.
    int? digitOf(String id) {
      final n = main.indexWhere((s) => s.id == id) + 1;
      return n >= 1 && n <= 9 ? n : null;
    }

    Future<void> go(String id) async {
      final n = digitOf(id);
      if (n == null) {
        // (no number: the sidebar still reaches it)
        await tester.tap(
          find.text(main.firstWhere((s) => s.id == id).label).first,
        );
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(
          LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + n - 1),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await settleApp(tester);
    }

    await open(tester, location: '/overview');
    await go('inbox');
    expect(find.byKey(const Key('inbox-empty')), findsOneWidget);
    await go('notes');
    expect(find.byKey(const Key('notes-empty')), findsOneWidget);
  });

  testWidgets('the sidebar count follows the view, like the page', (
    tester,
  ) async {
    await add('Send the invoice', env: LifeEnvironment.work);
    await add('Water plants', env: LifeEnvironment.personal);
    await add('Read about habits');
    await open(tester);
    String count() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('nav-count-inbox')),
            matching: find.byType(Text),
          ),
        )
        .data!;
    expect(count(), '3');
    await tester.tap(find.text('WORK').first);
    await settleApp(tester);
    expect(count(), '2');
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('inbox-item-'),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('Shift+Enter adds a new line; Enter adds the item', (
    tester,
  ) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.keyN);
    final field = find.byKey(const Key('inbox-text'));
    await tester.enterText(field, 'Groceries');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
    expect(
      find.text('Enter adds · Shift+Enter for a new line'),
      findsOneWidget,
    );
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    editable.controller.value = TextEditingValue(
      text: '${editable.controller.text}milk',
      selection: TextSelection.collapsed(
        offset: editable.controller.text.length + 4,
      ),
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect((await waiting(tester)).single.content, 'Groceries\nmilk');
  });

  testWidgets('pasting past the limit cuts nothing: the counter shows, and '
      'adding says what to do and keeps the text', (tester) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.keyN);
    final field = find.byKey(const Key('inbox-text'));
    final pasted = '👍' * 2001; // 4002 as the database counts
    await tester.enterText(field, pasted);
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, pasted, reason: 'nothing cut');
    expect(find.text('4002 / 4000: too long'), findsOneWidget);
    await tester.tap(find.byKey(const Key('inbox-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
    expect(editable.controller.text, pasted);
    expect(
      find.descendant(
        of: find.byKey(const Key('inbox-problem')),
        matching: find.textContaining('That’s 4002 characters'),
      ),
      findsOneWidget,
      reason: 'said under the field, not behind the backdrop',
    );
    expect(await waiting(tester), isEmpty);

    // Under the limit but close: the counter shows the room left.
    await tester.enterText(field, 'a' * 3700);
    await tester.pump();
    expect(find.text('3700 / 4000'), findsOneWidget);
    await tester.enterText(field, 'short');
    await tester.pump();
    expect(find.byKey(const Key('inbox-counter')), findsNothing);
  });

  testWidgets('fits the smallest window with long items and many of them', (
    tester,
  ) async {
    final long =
        'A very long captured thought that goes on and on about the website '
            'relaunch, the press kit, the status page, the analytics, the '
            'redirect map and everything else that still needs a decision ' *
        3;
    for (var i = 0; i < 30; i++) {
      await add(
        i.isEven ? long : 'Item $i',
        kind: InboxKind.values[i % InboxKind.values.length],
        env: i % 3 == 0 ? null : LifeEnvironment.values[i % 2],
        ago: Duration(hours: i),
      );
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byKey(const Key('nav-count-inbox')),
        matching: find.text('30'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('inbox-new')));
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('inbox-text')), long);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a box opening keeps a toast with Undo: delete, N, Esc, and '
      'the Undo is still there', (tester) async {
    final id = await add('Only one');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('inbox-delete-$id')));
    await settleApp(tester);
    expect(find.text('Undo'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.byKey(const Key('inbox-editor')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('inbox-editor')), findsNothing);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(row(id), findsOneWidget);
  });
}
