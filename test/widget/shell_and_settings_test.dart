import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/shell/sidebar.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_widget_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// The app, opened on Settings (it starts on Tasks).
  Future<void> pumpApp(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    Size size = const Size(1440, 900),
  }) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      settings: settings,
      size: size,
    );
    await openSettings(tester);
  }

  testWidgets('shell renders sidebar, settings and profile without overflow', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('You'), findsWidgets); // sidebar profile + name field
    expect(find.text('All systems local'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings changes apply immediately and persist to the database',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(Scaffold).first);
      expect(Theme.of(context).brightness, Brightness.light);
      final saved = await tester.runAsync(() => SettingsRepository(db).load());
      expect(saved!.themeMode, AppThemeMode.light);
    },
  );

  testWidgets('Ctrl+B collapses the sidebar', (tester) async {
    await pumpApp(tester);
    expect(find.text('All systems local'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      find.text('All systems local'),
      findsNothing,
      reason: 'labels hide when collapsed',
    );
  });

  testWidgets('expanding the sidebar animates without overflow', (
    tester,
  ) async {
    await pumpApp(tester, settings: const AppSettings(sidebarCollapsed: true));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    // Step through the width animation frame by frame.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull, reason: 'frame $i');
    }
    await tester.pumpAndSettle();
    expect(find.text('All systems local'), findsOneWidget);
  });

  testWidgets('reduce motion makes layout changes instant', (tester) async {
    await pumpApp(tester, settings: const AppSettings(reduceMotion: true));
    expect(find.text('All systems local'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(); // one frame, no animation time
    await tester.pump();
    expect(find.text('All systems local'), findsNothing);
    // The sidebar is already at its final width: no width animation ran.
    expect(tester.getSize(find.byType(Sidebar)).width, Sidebar.collapsedWidth);
  });

  testWidgets('works at the minimum window size (no overflow)', (tester) async {
    await pumpApp(tester, size: const Size(1100, 700));
    for (final tab in [
      'General',
      'Appearance',
      'Notifications',
      'Startup & system',
      'Data & backups',
      'Keyboard shortcuts',
      'About',
    ]) {
      await tester.tap(find.text(tab));
      // Some tabs show a spinner while reading files; don't wait to settle.
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull, reason: 'tab $tab overflowed');
    }
  });

  testWidgets('switching pages never shows both pages at once', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');

    /// How visible [finder]'s widget is: the product of the fades above it.
    double opacityOf(Finder finder) {
      if (finder.evaluate().isEmpty) return 0;
      var o = 1.0;
      tester.element(finder.first).visitAncestorElements((e) {
        final w = e.widget;
        if (w is FadeTransition) o *= w.opacity.value;
        return true;
      });
      return o;
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    for (var ms = 0; ms <= 280; ms += 20) {
      await tester.pump(const Duration(milliseconds: 20));
      // Something only on each page (the sidebar has both names).
      final tasks = opacityOf(find.byKey(const Key('add-task-field')));
      final general = opacityOf(find.text('General'));
      expect(
        tasks > 0.05 && general > 0.05,
        isFalse,
        reason: 'at ${ms}ms Tasks=$tasks and Settings=$general both visible',
      );
    }
    await settleApp(tester);
    expect(opacityOf(find.text('General')), 1);
  });

  testWidgets('with reduce motion, pages switch at once (no overlap)', (
    tester,
  ) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      settings: const AppSettings(reduceMotion: true),
      location: '/tasks',
    );
    expect(find.byKey(const Key('add-task-field')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const Key('add-task-field')),
      findsNothing,
      reason: 'the Tasks page is gone right away',
    );
    expect(find.text('General'), findsOneWidget);
  });
}
