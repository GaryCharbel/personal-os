import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/widgets/glass.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';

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
    expect(find.byKey(const Key('inbox-discard')), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await settleApp(tester);
    expect(find.text('Half a thought'), findsOneWidget);
    await tester.tap(find.byKey(const Key('inbox-cancel')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('inbox-discard-confirm')));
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
    final card = tester.widget<GlassCard>(
      find.descendant(of: row(id), matching: find.byType(GlassCard)),
    );
    expect(card.selected, isTrue, reason: 'the accent border outlines it');
    await press(tester, LogicalKeyboardKey.delete);
    expect(await waiting(tester), isEmpty);
    expect(find.byKey(const Key('inbox-empty')), findsOneWidget);
  });

  testWidgets('Ctrl+8 opens the Inbox; the pages before keep their '
      'numbers', (tester) async {
    await open(tester, location: '/overview');
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
    }

    await ctrl(LogicalKeyboardKey.digit8);
    expect(find.byKey(const Key('inbox-empty')), findsOneWidget);
    await ctrl(LogicalKeyboardKey.digit7);
    expect(find.byKey(const Key('notes-empty')), findsOneWidget);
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
}
