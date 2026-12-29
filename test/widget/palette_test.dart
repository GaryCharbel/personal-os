import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/palette/application/palette.dart';
import 'package:personal_os/features/palette/presentation/command_palette.dart';
import 'package:personal_os/features/settings/sections/shortcuts_section.dart';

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

  /// Types [text] and waits until the search of records has come back.
  Future<void> typeAndWait(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
    await tester.pump(CommandPalette.searchDelay);
    await settleApp(tester);
  }

  String location(WidgetTester tester) => GoRouter.of(
    tester.element(find.byType(AppShell)),
  ).routerDelegate.currentConfiguration.uri.toString();

  Finder row(String id) => find.byKey(ValueKey('palette-item-$id'));

  /// The ids of the result rows built now, top to bottom. The list is lazy:
  /// rows below the fold exist only once scrolled to.
  List<String> builtRows(WidgetTester tester) => [
    for (final c in tester.widgetList<Container>(
      find.descendant(
        of: find.byKey(const Key('palette-results')),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('palette-item-'),
        ),
      ),
    ))
      (c.key! as ValueKey<String>).value.substring('palette-item-'.length),
  ];

  /// Scrolls the results to [offset] (clamped), without the keyboard.
  Future<void> scrollResults(WidgetTester tester, double offset) async {
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const Key('palette-results')),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    position.jumpTo(offset.clamp(0, position.maxScrollExtent));
    await tester.pump();
  }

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
    // Every page, in sidebar order: the top of the list, then the rest once
    // scrolled to the end (the list is taller than its box).
    final listed = builtRows(tester);
    await scrollResults(tester, double.infinity);
    for (final id in builtRows(tester)) {
      if (!listed.contains(id)) listed.add(id);
    }
    expect(listed, [for (final s in appSections) 'section:${s.id}']);
    expect(row('section:settings').hitTestable(), findsOneWidget);
    await scrollResults(tester, 0);
    expect(isSelected('section:overview'), isTrue);

    await tester.enterText(field, 'r');
    await tester.pump();
    expect(builtRows(tester).first, 'section:reminders');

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
    await typeAndWait(tester, 'zebra crossing');
    expect(find.byKey(const Key('palette-empty')), findsOneWidget);
    expect(find.text('Nothing matches “zebra crossing”'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(field, findsOneWidget);
    expect(location(tester), '/tasks');
  });

  testWidgets('the top bar button opens it; a click on a row goes there', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    // Wide enough: the key shows beside the magnifier.
    expect(find.byKey(const Key('open-palette-keys')), findsOneWidget);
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
    await typeAndWait(tester, 'nothing like this at all, at all');
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('palette-empty')), findsOneWidget);
  });

  testWidgets('at the smallest window the top bar button is just the '
      'magnifier', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      size: const Size(1100, 700),
    );
    expect(find.byKey(const Key('open-palette')), findsOneWidget);
    expect(find.byKey(const Key('open-palette-keys')), findsNothing);
  });

  testWidgets('a screen reader hears the number of results and the row the '
      'arrows reach', (tester) async {
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map<Object?, Object?>;
        if (m['type'] == 'announce') {
          heard.add(
            (m['data']! as Map<Object?, Object?>)['message']! as String,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    // The count once on opening.
    expect(heard, ['${appSections.length} pages']);
    // Typing "calendar" letter by letter: only changes of the count are
    // said, so "1 page" once, not once per letter.
    const word = 'calendar';
    for (var i = 1; i <= word.length; i++) {
      await tester.enterText(field, word.substring(0, i));
      await tester.pump();
    }
    expect(heard.where((m) => m == '1 page'), hasLength(1));
    expect(heard.last, '1 page');
    for (var i = 1; i < heard.length; i++) {
      expect(heard[i], isNot(heard[i - 1]), reason: 'said twice in a row');
    }
    expect(heard.length, lessThan(word.length));
    await tester.enterText(field, 'zebra');
    await tester.pump();
    // ("nothing" only once tasks and the rest have been searched too)
    expect(heard.last, isNot(contains('zebra')));
    await tester.pump(CommandPalette.searchDelay);
    await settleApp(tester);
    expect(heard.last, 'Nothing matches “zebra”');
    await tester.enterText(field, '');
    await tester.pump();
    expect(heard.last, '${appSections.length} pages');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(heard.last, 'My Day, Page, 2 of ${appSections.length}');
    // Each row says its shortcut too.
    expect(find.bySemanticsLabel('Tasks, Page, Ctrl + 3'), findsOneWidget);
  });

  testWidgets('a row the mouse left by being filtered away keeps no hover '
      'fill', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(row('section:reminders')),
    );
    addTearDown(mouse.removePointer);
    await tester.pump();
    Color? fill(String id) =>
        ((tester.widget<Container>(row(id))).decoration! as BoxDecoration)
            .color;
    expect(fill('section:reminders'), isNot(Colors.transparent));
    // Filtering the row away removes it without telling it the mouse left.
    await tester.enterText(field, 'cal');
    await tester.pump();
    await mouse.moveTo(const Offset(5, 5));
    await tester.pump();
    await tester.enterText(field, '');
    await tester.pump();
    // Every row but the selected first, including those below the fold.
    final checked = <String>{};
    for (final offset in [0.0, double.infinity]) {
      await scrollResults(tester, offset);
      for (final id in builtRows(tester).where((id) => !checked.contains(id))) {
        checked.add(id);
        if (id == 'section:${appSections.first.id}') continue;
        expect(fill(id), Colors.transparent, reason: id);
      }
    }
    expect(checked, {for (final s in appSections) 'section:${s.id}'});
  });

  testWidgets('on macOS it is Cmd+K, and Ctrl+K is left to text editing', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settleApp(tester);
    expect(field, findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    await settleApp(tester);
    GoRouter.of(
      tester.element(find.byType(AppShell)),
    ).go('/settings?tab=shortcuts');
    await settleApp(tester);
    expect(
      find.descendant(
        of: find.byType(ShortcutsSection),
        matching: find.byWidgetPredicate(
          (w) => w is KeyCaps && w.keys == '⌘ + K',
        ),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('on Windows it is Ctrl+K; Win+K stays with the system', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settleApp(tester);
    expect(field, findsNothing);
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the Settings shortcuts list shows Ctrl + K', (tester) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/settings?tab=shortcuts',
    );
    expect(
      find.text('Find a page, task, project, note or habit'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ShortcutsSection),
        matching: find.byWidgetPredicate(
          (w) => w is KeyCaps && w.keys == 'Ctrl + K',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a click outside closes it and gives the keyboard back', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/notes');
    final search = find.byKey(const Key('notes-search'));
    await tester.tap(search);
    await tester.pump();
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
    await tester.tapAt(const Offset(20, 880));
    await settleApp(tester);
    expect(field, findsNothing);
    expect(location(tester), '/notes');
    expect(fieldHasFocus(tester, search), isTrue);
  });

  testWidgets('a still mouse pointer never takes the keyboard\'s choice', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await ctrl(tester, LogicalKeyboardKey.keyK);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(row('section:tasks')));
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(isSelected('section:overview'), isTrue, reason: 'hover only');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(isSelected('section:my-day'), isTrue);
    expect(isSelected('section:tasks'), isFalse);
    // Enter opens the keyboard's choice, not the row under the mouse.
    await press(tester, LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(location(tester), '/my-day');
  });

  testWidgets('very large text at the smallest window still fits and '
      'scrolls', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      size: const Size(1100, 700),
    );
    // The Tasks page itself doesn't fit text this large yet (its header and
    // empty state): not the palette's to fix. Only the palette is checked.
    tester.takeException();
    await ctrl(tester, LogicalKeyboardKey.keyK);
    expect(field, findsOneWidget);
    expect(tester.takeException(), isNull);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isSelected('section:settings'), isTrue);
    expect(row('section:settings').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await typeAndWait(tester, 'zebra');
    expect(find.byKey(const Key('palette-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
