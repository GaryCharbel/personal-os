import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/sidebar.dart';
import 'package:personal_os/app/shell/top_bar.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/settings/sections/about_section.dart';
import 'package:personal_os/features/settings/sections/ai_section.dart';
import 'package:personal_os/features/settings/sections/appearance_section.dart';
import 'package:personal_os/features/settings/sections/data_section.dart';
import 'package:personal_os/features/settings/sections/general_section.dart';
import 'package:personal_os/features/settings/sections/notifications_section.dart';
import 'package:personal_os/features/settings/sections/shortcuts_section.dart';
import 'package:personal_os/features/settings/sections/system_section.dart';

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

  test('a settings change applies at once and is written as before; the '
      'stored copy follows only writes that succeed', () async {
    final repo = _FailingSettingsRepository(db);
    final c = ProviderContainer(
      overrides: [
        initialSettingsProvider.overrideWithValue(
          const AppSettings(userName: 'Alex Doe'),
        ),
        settingsRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(c.dispose);
    final settings = c.read(settingsProvider.notifier);

    await settings.update((s) => s.copyWith(use24h: true));
    expect(c.read(settingsProvider).use24h, isTrue);
    expect((await SettingsRepository(db).load()).use24h, isTrue);
    expect(c.read(storedSettingsProvider).use24h, isTrue);

    // A failed write still shows the change and reports the failure, as
    // other settings screens expect; the stored copy stays.
    repo.failing = true;
    await expectLater(
      settings.update((s) => s.copyWith(userName: 'Sam Roe')),
      throwsA(isA<FileSystemException>()),
    );
    expect(c.read(settingsProvider).userName, 'Sam Roe');
    expect(c.read(storedSettingsProvider).userName, 'Alex Doe');

    // A value put in force without a write is written by the next update.
    repo.failing = false;
    settings.setUnsaved(c.read(settingsProvider).copyWith(dayFirst: false));
    expect((await SettingsRepository(db).load()).dayFirst, isTrue);
    await settings.update((s) => s.copyWith(use24h: false));
    final loaded = await SettingsRepository(db).load();
    expect((loaded.dayFirst, loaded.userName), (false, 'Sam Roe'));
    expect(c.read(storedSettingsProvider), loaded);
  });

  test('settings saved before there was a currency still load', () async {
    // As an older version stored them: no `currency` field.
    final old = const AppSettings(userName: 'Alex Doe').toJson()
      ..remove('currency');
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'app', value: jsonEncode(old)));
    final loaded = await SettingsRepository(db).load();
    expect(loaded.userName, 'Alex Doe');
    expect(loaded.currency, 'USD');
  });

  testWidgets('the default currency is saved once it is a code', (
    tester,
  ) async {
    await pumpApp(tester);
    final field = find.byKey(const Key('settings-currency'));
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'e');
    await tester.pump();
    expect(find.text('Three letters'), findsOneWidget);
    var saved = await tester.runAsync(() => SettingsRepository(db).load());
    expect(saved!.currency, 'USD');
    await tester.enterText(field, 'eur');
    await settleApp(tester);
    expect(find.text('Three letters'), findsNothing);
    saved = await tester.runAsync(() => SettingsRepository(db).load());
    expect(saved!.currency, 'EUR');
  });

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

  testWidgets('at double text size the top bar and sidebar show whole text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      location: '/tasks',
    );
    await settleApp(tester);
    expect(tester.takeException(), isNull);

    /// Fails when [text] is squeezed shorter than its own lines (clipped
    /// mid-letter) or, with [noEllipsis], cut short with an ellipsis. (Long
    /// sidebar labels may end in "…" in the wide test font; their tooltips
    /// name them.)
    void expectWhole(Finder text, String what, {bool noEllipsis = false}) {
      final p = tester.renderObject<RenderParagraph>(text);
      final needed = p.getMaxIntrinsicHeight(p.size.width);
      expect(
        p.size.height,
        greaterThanOrEqualTo(needed),
        reason: '$what is ${p.size.height}px tall but its text needs $needed',
      );
      if (noEllipsis) {
        expect(p.didExceedMaxLines, isFalse, reason: '$what is cut short');
      }
    }

    for (final label in ['ALL', 'WORK', 'PERSONAL']) {
      expectWhole(
        find.descendant(of: find.byType(TopBar), matching: find.text(label)),
        'the $label toggle',
        noEllipsis: true,
      );
    }
    expectWhole(
      find.textContaining('Personal OS', findRichText: true),
      'the sidebar name',
      noEllipsis: true,
    );
    for (final label in ['Overview', 'Tasks', 'Archive', 'Settings']) {
      final item = find.descendant(
        of: find.byType(Sidebar),
        matching: find.text(label),
      );
      // The list of pages scrolls: one below the fold isn't built yet.
      if (item.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          item,
          100,
          scrollable: find
              .descendant(
                of: find.byType(Sidebar),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expectWhole(item, 'the $label sidebar item');
    }
    expectWhole(
      find.descendant(of: find.byType(Sidebar), matching: find.text('You')),
      'the profile name',
    );
    // The status line may take two lines, and its tooltip names it in full
    // in case it is still cut.
    final status = find.text('All systems local');
    expect(tester.widget<Text>(status).maxLines, 2);
    expectWhole(status, 'the profile status');
    final tip = tester.widget<Tooltip>(
      find.ancestor(of: status, matching: find.byType(Tooltip)).first,
    );
    expect(tip.message, contains('All systems local'));
  });

  testWidgets(
    'at double text size the top bar keeps one height on every page',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 700),
        location: '/tasks',
      );
      await settleApp(tester);
      final onTasks = tester.getSize(find.byType(TopBar)).height;
      await openSettings(tester);
      // Settings has no Work / Personal toggle: the page must not jump up.
      expect(tester.getSize(find.byType(TopBar)).height, onTasks);
      expect(
        find
            .descendant(of: find.byType(TopBar), matching: find.text('WORK'))
            .hitTestable(),
        findsNothing,
        reason: 'the reserved space cannot be clicked',
      );
      expect(
        find.bySemanticsLabel(RegExp('WORK')),
        findsNothing,
        reason: 'screen readers do not hear the reserved space',
      );
      expect(tester.takeException(), isNull);
    },
  );

  // In a wide window the tabs' column grows to fit the large text; in the
  // smallest one the tabs go above the settings.
  for (final (scale, window, layout) in [
    (1.5, const Size(1600, 1000), 'beside'),
    (1.5, const Size(1100, 700), 'above'),
    (2.0, const Size(1100, 700), 'above'),
  ]) {
    testWidgets('at text size x$scale in ${window.width.round()}x'
        '${window.height.round()} every Settings tab is whole and opens', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, size: window);
      expect(tester.takeException(), isNull);
      // (the test font is wide: these layouts are what it takes here)
      expect(
        tester.widget(find.byKey(const Key('settings-tabs'))) is ListView,
        layout == 'beside',
        reason: 'the tabs go $layout the settings',
      );

      final tabs = find.byKey(const Key('settings-tabs'));
      for (final (label, section) in [
        ('General', GeneralSection),
        ('Appearance', AppearanceSection),
        ('Notifications', NotificationsSection),
        ('Startup & system', SystemSection),
        ('AI', AiSection),
        ('Data & backups', DataSection),
        ('Keyboard shortcuts', ShortcutsSection),
        ('About', AboutSection),
      ]) {
        // (the tabs may show their labels in capitals)
        final text = find.descendant(
          of: tabs,
          matching: find.byWidgetPredicate(
            (w) => w is Text && w.data?.toLowerCase() == label.toLowerCase(),
          ),
        );
        expect(text, findsOneWidget, reason: 'the $label tab');
        await tester.ensureVisible(text);
        await tester.pump();
        final p = tester.renderObject<RenderParagraph>(text);
        expect(p.didExceedMaxLines, isFalse, reason: '$label is cut short');
        expect(
          p.size.height,
          greaterThanOrEqualTo(p.getMaxIntrinsicHeight(p.size.width)),
          reason: '$label is squeezed',
        );
        expect(
          p.size.width,
          greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity)),
          reason: '$label breaks in the middle of a word',
        );
        await tester.tap(text);
        // Some tabs show a spinner while reading files; don't wait to settle.
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: 'the $label tab');

        // Its settings can be reached and start inside the window.
        final content = find.byType(section);
        expect(content, findsOneWidget, reason: 'the $label settings');
        await tester.ensureVisible(content);
        await tester.pump();
        final top = tester.getRect(content).topLeft;
        expect(
          (Offset.zero & window).contains(top + const Offset(1, 1)),
          isTrue,
          reason: 'the $label settings start at $top, outside the window',
        );
        expect(tester.takeException(), isNull, reason: 'the $label tab');
      }
    });
  }

  // At normal text size the tabs are always the 220 px list beside the
  // settings, also when the docked side panel leaves them little room (a
  // maximised 1366 px laptop).
  for (final window in const [
    Size(1100, 700),
    Size(1366, 768),
    Size(1600, 1000),
  ]) {
    testWidgets('at normal text size in ${window.width.round()}x'
        '${window.height.round()} the tabs are the list beside the settings', (
      tester,
    ) async {
      await pumpApp(
        tester,
        size: window,
        settings: const AppSettings(rightPanelOpen: true),
      );
      final tabs = find.byKey(const Key('settings-tabs'));
      expect(tester.widget(tabs), isA<ListView>());
      expect(tester.getSize(tabs).width, 220);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('at double text size the tabs work from the keyboard', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(1100, 700));
    final tabs = find.byKey(const Key('settings-tabs'));
    expect(tester.widget(tabs), isNot(isA<ListView>()), reason: 'above');

    /// Whether the keyboard focus is on the Appearance tab.
    bool onAppearance() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      // The focus holds exactly one tab's label (not the whole row), and
      // it is Appearance's.
      final labels = find
          .descendant(
            of: find.byElementPredicate((e) => identical(e, focused)),
            matching: find.descendant(of: tabs, matching: find.byType(Text)),
          )
          .evaluate()
          .toList();
      return labels.length == 1 &&
          (labels.single.widget as Text).data == 'Appearance';
    }

    var presses = 0;
    while (!onAppearance() && presses < 60) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      presses++;
    }
    expect(onAppearance(), isTrue, reason: 'Tab reaches the Appearance tab');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AppearanceSection), findsOneWidget);
    expect(find.byType(GeneralSection), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opened on a tab below the fold, that tab is scrolled to', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1600, 500),
      location: '/settings?tab=about',
    );
    final tabs = find.byKey(const Key('settings-tabs'));
    expect(tester.widget(tabs), isA<ListView>(), reason: 'beside');
    final list = tester.state<ScrollableState>(
      find.descendant(of: tabs, matching: find.byType(Scrollable)),
    );
    expect(list.position.maxScrollExtent, greaterThan(100), reason: 'scrolls');
    final about = tester.getRect(
      find.descendant(of: tabs, matching: find.text('About')),
    );
    final view = tester.getRect(tabs);
    expect(
      view.top <= about.top && about.bottom <= view.bottom,
      isTrue,
      reason: 'the About tab $about is inside the list $view',
    );
    expect(find.byType(AboutSection), findsOneWidget);
  });

  testWidgets('at normal text size the top bar is 44 tall on every page', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await settleApp(tester);
    expect(tester.getSize(find.byType(TopBar)).height, 44);
    await openSettings(tester);
    expect(tester.getSize(find.byType(TopBar)).height, 44);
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

/// Writes settings, or fails each write while [failing], as a full disk
/// would.
class _FailingSettingsRepository extends SettingsRepository {
  _FailingSettingsRepository(super.db);

  bool failing = false;

  @override
  Future<void> save(AppSettings settings) async {
    if (failing) throw const FileSystemException('disk full (made up)');
    await super.save(settings);
  }
}
