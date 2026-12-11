import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/data/db/app_database.dart';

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
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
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
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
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

  testWidgets('a repeat with no date starts today', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp);
    await openWithShortcut(tester);
    await tester.enterText(
      find.byKey(const Key('capture-field')),
      'Water plants every week',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('capture-add')));
    await settleApp(tester);
    final t = (await tasks()).single;
    expect(t.recurrence, isNotNull);
    final due = t.dueAt!.toLocal();
    final now = DateTime.now();
    expect((due.year, due.month, due.day), (now.year, now.month, now.day));
  });

  testWidgets('fits the smallest window', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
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
}
