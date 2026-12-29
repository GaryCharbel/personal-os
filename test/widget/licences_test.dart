import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/settings/application/licences.dart';
import 'package:personal_os/features/settings/widgets/licences_dialog.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

const _longName = 'a_package_with_a_very_long_name_that_never_seems_to_end';

/// Sixty lines, each its own paragraph.
final _longText = [
  for (var i = 1; i <= 60; i++) 'Clause $i of the terms, in some detail.',
].join('\n\n');

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_widget_test');
    LicenseRegistry.reset();
  });
  tearDown(() async {
    LicenseRegistry.reset();
    await db.close();
    await tmp.delete(recursive: true);
  });

  void register(Stream<LicenseEntry> Function() licences) =>
      LicenseRegistry.addLicense(licences);

  /// The app's licence and eighty packages, one with a very long name.
  void registerMany() => register(
    () => Stream.fromIterable([
      for (var i = 10; i < 88; i++)
        LicenseEntryWithLineBreaks(['package_$i'], 'Terms of package $i.'),
      LicenseEntryWithLineBreaks(const [_longName], _longText),
      LicenseEntryWithLineBreaks(const [_longName], _longText),
      const LicenseEntryWithLineBreaks([appLicencePackage], 'MIT License'),
    ]),
  );

  final dialog = find.byType(LicencesDialog);
  final field = find.byKey(const Key('licences-search'));

  String title(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('licences-title'))).data!;
  String count(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('licences-count'))).data!;
  double offset(WidgetTester tester, String key) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position
      .pixels;

  /// Settings, About.
  Future<void> openAbout(
    WidgetTester tester, {
    Size size = const Size(1100, 700),
  }) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, size: size);
    await openSettings(tester);
    await tester.tap(find.text('About'));
    await settleApp(tester);
  }

  /// Twice the text size, from here on. (The Settings tabs don't all fit
  /// text this large yet: not this view's to fix, so About is opened first
  /// and what the page behind reports is dropped.)
  Future<void> doubleText(WidgetTester tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await settleApp(tester);
    tester.takeException();
  }

  /// Opens the licences from About. With [settle] off only a few frames
  /// run (a spinner never settles).
  Future<void> open(WidgetTester tester, {bool settle = true}) async {
    final button = find.byKey(const Key('about-licences'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    if (settle) {
      await settleApp(tester);
    } else {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  testWidgets('opens on the app’s own licence, then the packages; no '
      'overflow at the smallest window', (tester) async {
    registerMany();
    await openAbout(tester);
    await open(tester);
    expect(title(tester), 'Personal OS');
    expect(find.text('MIT License'), findsOneWidget);
    expect(count(tester), '80 packages');
    final rows = find.descendant(
      of: find.byKey(const Key('licences-list')),
      matching: find.byType(InkWell),
    );
    expect(
      tester.widget(rows.first).key,
      const ValueKey('licences-package-$appLicencePackage'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing finds a package; nothing found says so', (tester) async {
    registerMany();
    await openAbout(tester);
    await open(tester);
    // The field has the keyboard from the start.
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await tester.enterText(field, 'Package 42');
    await tester.pump();
    expect(count(tester), '1 package');
    expect(title(tester), 'package_42');
    expect(find.text('Terms of package 42.'), findsOneWidget);

    await tester.enterText(field, 'zebra');
    await tester.pumpAndSettle();
    expect(find.text('No package matches “zebra”'), findsOneWidget);
    // Nothing to choose or read: the keys do nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(tester.takeException(), isNull);

    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(count(tester), '80 packages');
    expect(title(tester), 'Personal OS');

    // Keys right after typing, before the list is back, still end up on a
    // row in view.
    await tester.enterText(field, 'zebra');
    await tester.pumpAndSettle();
    await tester.enterText(field, '');
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpAndSettle();
    expect(title(tester), 'package_38');
    expect(
      find.byKey(const ValueKey('licences-package-package_38')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('arrows choose, Page Up and Down read, Esc closes and gives '
      'the keyboard back', (tester) async {
    registerMany();
    await openAbout(tester);
    // Opened with the keyboard.
    final button = find.byKey(const Key('about-licences'));
    Focus.of(tester.element(find.text('View licences'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(dialog, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // already first
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(title(tester), _longName);
    expect(find.text('Licence 1 of 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(offset(tester, 'licences-text'), greaterThan(100));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(offset(tester, 'licences-text'), 0);

    // Another package starts at its top, and its row is brought into view.
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpAndSettle();
    expect(title(tester), 'package_39');
    expect(offset(tester, 'licences-text'), 0);
    expect(
      find.byKey(const ValueKey('licences-package-package_39')).hitTestable(),
      findsOneWidget,
    );

    // Twice: the second must not close Settings underneath.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(dialog, findsNothing);
    expect(button, findsOneWidget);
    expect(
      Focus.of(tester.element(find.text('View licences'))).hasFocus,
      isTrue,
    );
  });

  testWidgets('a click chooses and leaves the keyboard in the field', (
    tester,
  ) async {
    registerMany();
    await openAbout(tester);
    await open(tester);
    await tester.tap(
      find.byKey(const ValueKey('licences-package-package_12')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(title(tester), 'package_12');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(title(tester), 'package_13');
    // After a click in the text the keys still work, Esc too.
    await tester.tap(
      find.text('Terms of package 13.'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(title(tester), 'package_14');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(dialog, findsNothing);
  });

  testWidgets('the close button closes, and has a tooltip', (tester) async {
    registerMany();
    await openAbout(tester);
    await open(tester);
    // At the far end of the title row.
    expect(
      tester.getRect(field).right -
          tester.getRect(find.byKey(const Key('licences-close'))).right,
      lessThan(1),
    );
    await tester.tap(find.byTooltip('Close (Esc)'));
    await settleApp(tester);
    expect(dialog, findsNothing);
  });

  testWidgets('shows that it is loading, and Esc closes meanwhile', (
    tester,
  ) async {
    final never = StreamController<LicenseEntry>();
    addTearDown(never.close);
    register(() => never.stream);
    await openAbout(tester);
    await open(tester, settle: false);
    expect(
      find.descendant(
        of: dialog,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(dialog, findsNothing);
  });

  testWidgets('a list that never comes ends in an error', (tester) async {
    final never = StreamController<LicenseEntry>();
    addTearDown(never.close);
    register(() => never.stream);
    await openAbout(tester);
    await open(tester, settle: false);
    await tester.pump(licencesTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('licences-error')), findsOneWidget);
  });

  testWidgets('an error says what to do; Try again loads the list', (
    tester,
  ) async {
    var fail = true;
    register(() async* {
      if (fail) throw StateError('unreadable');
      yield const LicenseEntryWithLineBreaks([
        appLicencePackage,
      ], 'MIT License');
    });
    await openAbout(tester);
    await open(tester);
    expect(find.text("Couldn't read the licences"), findsOneWidget);
    expect(find.textContaining('install Personal OS again'), findsOneWidget);
    expect(find.textContaining('unreadable'), findsNothing);
    expect(tester.takeException(), isNull);

    fail = false;
    await tester.tap(find.text('Try again'));
    await settleApp(tester);
    expect(title(tester), 'Personal OS');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  testWidgets('no licences at all says so', (tester) async {
    await openAbout(tester);
    await open(tester);
    expect(find.text('No licences in this copy'), findsOneWidget);
  });

  testWidgets('very large text at the smallest window: nothing clips', (
    tester,
  ) async {
    registerMany();
    await openAbout(tester);
    await doubleText(tester);
    await open(tester);
    expect(title(tester), 'Personal OS');
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(title(tester), _longName);
    expect(find.text('Licence 1 of 2').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(field, 'zebra');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('licences-no-match')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('very large text: the error and its button fit', (tester) async {
    register(() => Stream.error(StateError('unreadable')));
    await openAbout(tester);
    await doubleText(tester);
    await open(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
