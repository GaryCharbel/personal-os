import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/palette/application/palette.dart';
import 'package:personal_os/features/palette/presentation/command_palette.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_palette_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final field = find.byKey(const Key('palette-field'));

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  String location(WidgetTester tester) => GoRouter.of(
    tester.element(find.byType(AppShell)),
  ).routerDelegate.currentConfiguration.uri.toString();

  Finder row(String id) => find.byKey(ValueKey('palette-item-$id'));

  bool isSelected(String id) => find
      .descendant(
        of: row(id),
        matching: find.byKey(const Key('palette-selected-mark')),
      )
      .evaluate()
      .isNotEmpty;

  bool fieldHasFocus(WidgetTester tester, Finder textField) => tester
      .widget<EditableText>(
        find.descendant(of: textField, matching: find.byType(EditableText)),
      )
      .focusNode
      .hasFocus;

  testWidgets('Ctrl+K opens it with every page; typing filters, the arrows '
      'move and Enter goes there', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
    expect(fieldHasFocus(tester, field), isTrue);
    for (final id in ['overview', 'tasks', 'notes', 'settings']) {
      expect(row('section:$id'), findsOneWidget);
    }
    expect(isSelected('section:overview'), isTrue);

    await tester.enterText(field, 'r');
    await tester.pump();
    final first = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byKey(const Key('palette-results')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'palette-item-',
                  ),
            ),
          ),
        )
        .first;
    expect(first.key, const ValueKey('palette-item-section:reminders'));

    await tester.enterText(field, 'cal');
    await tester.pump();
    expect(row('section:calendar'), findsOneWidget);
    expect(row('section:tasks'), findsNothing);
    expect(isSelected('section:calendar'), isTrue);

    // A keyword finds a page too.
    await tester.enterText(field, 'today');
    await tester.pump();
    expect(isSelected('section:my-day'), isTrue);

    await tester.enterText(field, '');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(isSelected('section:tasks'), isTrue);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(isSelected('section:my-day'), isTrue);
    expect(fieldHasFocus(tester, field), isTrue, reason: 'still typing');

    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(field, findsNothing);
    expect(location(tester), '/my-day');

    // The keyboard is still in the app: Ctrl+K works again.
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
  });

  testWidgets('quick presses between frames all count', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    await tester.enterText(field, 'cal');
    await tester.pump();
    await tester.enterText(field, '');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(isSelected('section:calendar'), isTrue);
  });

  testWidgets('Up from the first row wraps to the last, which scrolls into '
      'view', (tester) async {
    final many = [
      for (var i = 0; i < 40; i++)
        PaletteItem(
          id: 'p$i',
          kind: PaletteKind.section,
          label: 'Page $i',
          icon: Icons.circle,
          run: (ctx) => ctx.router.go('/notes'),
        ),
    ];
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      overrides: [paletteItemsProvider.overrideWithValue(many)],
    );
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(row('p39').hitTestable(), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isSelected('p39'), isTrue);
    expect(row('p39').hitTestable(), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(isSelected('p0'), isTrue);
    expect(row('p0').hitTestable(), findsOneWidget);
  });

  testWidgets('Esc closes it and gives the keyboard back to the field that '
      'had it', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/notes');
    final search = find.byKey(const Key('notes-search'));
    await tester.tap(search);
    await tester.pump();
    expect(fieldHasFocus(tester, search), isTrue);

    // Ctrl+K works from a text field too.
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
    await tester.enterText(field, 'set');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(field, findsNothing);
    expect(location(tester), '/notes', reason: 'nothing ran');
    expect(fieldHasFocus(tester, search), isTrue);
  });

  testWidgets('Enter or Esc pressed again while it closes leaves the page '
      'alone', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    await tester.enterText(field, 'notes');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(field, findsNothing);
    expect(find.byType(AppShell), findsOneWidget);
    expect(location(tester), '/notes');
  });

  testWidgets('no match says so; Enter then does nothing', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    await tester.enterText(field, 'zebra crossing');
    await tester.pump();
    expect(find.byKey(const Key('palette-empty')), findsOneWidget);
    expect(find.text('No page matches “zebra crossing”'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(field, findsOneWidget);
    expect(location(tester), '/tasks');
  });

  testWidgets('the top bar button opens it; a click on a row goes there', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await tester.tap(find.byKey(const Key('open-palette')));
    await settleApp(tester);
    expect(field, findsOneWidget);
    await tester.tap(row('section:projects'));
    await settleApp(tester);
    expect(field, findsNothing);
    expect(location(tester), '/projects');
  });

  testWidgets('opens once, and never over another dialog', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    final shell = tester.element(find.byType(AppShell));

    // Asked twice (the key held down): one palette.
    unawaited(showCommandPalette(shell));
    unawaited(showCommandPalette(shell));
    await settleApp(tester);
    expect(field, findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(field, findsNothing);

    // Quick capture is open: Ctrl+K and a direct request leave it alone.
    await ctrl(tester, LogicalKeyboardKey.space);
    final capture = find.byKey(const Key('capture-field'));
    expect(capture, findsOneWidget);
    await ctrl(tester, LogicalKeyboardKey.keyK);
    unawaited(showCommandPalette(shell));
    await settleApp(tester);
    expect(field, findsNothing);
    expect(capture, findsOneWidget);
    expect(fieldHasFocus(tester, capture), isTrue);
  });

  testWidgets('fits the smallest window with long names and many results', (
    tester,
  ) async {
    final long = [
      for (var i = 0; i < 60; i++)
        PaletteItem(
          id: 'long$i',
          kind: PaletteKind.section,
          label:
              'A very long page name that keeps going well past the edge '
              'of the palette number $i',
          detail:
              'And a second line that is just as long, to see it shorten '
              'with an ellipsis instead of spilling over',
          icon: Icons.folder_special_rounded,
          shortcut: 'Ctrl + Shift + $i',
          run: (_) {},
        ),
    ];
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      overrides: [paletteItemsProvider.overrideWithValue(long)],
    );
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(tester.takeException(), isNull);
    await tester.enterText(field, 'very long');
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.enterText(field, 'nothing like this at all, at all');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('palette-empty')), findsOneWidget);
  });
}
