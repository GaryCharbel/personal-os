import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/focus/application/focus.dart';
import 'package:personal_os/features/settings/settings_screen.dart'
    show settingsTabs;

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  // The injected clock: the tests move it; real time never matters.
  late DateTime clock;
  final day = DateTime(2026, 5, 4);

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => clock);
    tmp = await Directory.systemTemp.createTemp('pos_pomodoro_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    Size size = const Size(1440, 900),
    String location = '/focus',
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings,
    size: size,
    location: location,
    overrides: [
      focusClockProvider.overrideWithValue(() => clock),
      todayProvider.overrideWithValue(day),
    ],
  );

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));

  Future<void> go(WidgetTester tester, String location) async {
    GoRouter.of(tester.element(find.byType(AppShell))).go(location);
    await settleApp(tester);
  }

  String face(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('focus-clock'))).data!;

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await settleApp(tester);
  }

  /// Whether a tooltip on screen says [text].
  bool hasTooltip(String text) => find
      .byWidgetPredicate(
        (w) => w is Tooltip && (w.message?.contains(text) ?? false),
      )
      .evaluate()
      .isNotEmpty;

  final field = find.byKey(const Key('settings-pomodoro-minutes'));
  const message = 'Whole minutes, 5 to 120';

  Future<void> showField(WidgetTester tester) async {
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
  }

  test(
    'settings saved before there was a Pomodoro length load as 25',
    () async {
      final old = const AppSettings(userName: 'Alex Doe').toJson()
        ..remove('pomodoroMinutes');
      await db
          .into(db.settings)
          .insert(SettingsCompanion.insert(key: 'app', value: jsonEncode(old)));
      final loaded = await SettingsRepository(db).load();
      expect(loaded.userName, 'Alex Doe');
      expect(loaded.pomodoroMinutes, 25);
    },
  );

  test('a length stored as text keeps every other setting', () async {
    final json = const AppSettings(
      userName: 'Alex Doe',
      currency: 'EUR',
    ).toJson()..['pomodoroMinutes'] = 'thirty';
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'app', value: jsonEncode(json)));
    final loaded = await SettingsRepository(db).load();
    expect(loaded.userName, 'Alex Doe');
    expect(loaded.currency, 'EUR');
    expect(loaded.pomodoroMinutes, 25);
  });

  testWidgets('the Settings field refuses what is not a length and says '
      'what to type; a length is saved', (tester) async {
    await open(tester, location: '/settings');
    await showField(tester);
    expect(find.text('Focus'), findsWidgets);
    expect(tester.widget<TextField>(field).controller!.text, '25');

    for (final bad in ['4', '121', '0', 'abc', '25.5', '']) {
      await tester.enterText(field, bad);
      await tester.pump();
      expect(find.text(message), findsOneWidget, reason: '"$bad"');
      expect(container(tester).read(settingsProvider).pomodoroMinutes, 25);
    }
    final kept = await tester.runAsync(() => SettingsRepository(db).load());
    expect(kept!.pomodoroMinutes, 25);

    await tester.enterText(field, '45');
    await settleApp(tester);
    expect(find.text(message), findsNothing);
    final saved = await tester.runAsync(() => SettingsRepository(db).load());
    expect(saved!.pomodoroMinutes, 45);
  });

  testWidgets('screen readers hear the length field by name, with its value', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, location: '/settings');
    await showField(tester);
    final node = tester.getSemantics(
      find.byKey(const Key('settings-pomodoro-minutes')),
    );
    final data = node.getSemanticsData();
    expect(data.label, contains('Pomodoro length'));
    expect(data.flagsCollection.isTextField, isTrue);
    expect(data.value, '25');
    semantics.dispose();
  });

  testWidgets('the Focus page shows and starts the chosen length', (
    tester,
  ) async {
    await open(tester, settings: const AppSettings(pomodoroMinutes: 45));
    expect(face(tester), '45:00');
    expect(find.text('POMODORO 45'), findsOneWidget);
    expect(find.text('POMODORO 25'), findsNothing);
    expect(hasTooltip('A 45-minute block'), isTrue);
    expect(hasTooltip('choose a 45-minute Pomodoro'), isTrue);
    expect(hasTooltip('25-minute'), isFalse);

    await tap(tester, 'focus-start');
    expect(find.textContaining('Focus started: Pomodoro, 45m'), findsOneWidget);
    final r = await tester.runAsync(focus.running);
    expect(r!.session.plannedMinutes, 45);
    expect(face(tester), '45:00');
  });

  testWidgets('a length changed in Settings reaches the Focus page and keeps '
      'the chosen task', (tester) async {
    final taskId = await TaskRepository(
      db,
      ActivityRepository(db),
    ).create(title: 'Website relaunch', environment: LifeEnvironment.work);
    await open(tester);
    final task = await tester.runAsync(
      () =>
          (db.select(db.tasks)..where((t) => t.id.equals(taskId))).getSingle(),
    );
    container(tester)
        .read(focusSetupProvider.notifier)
        .set((s) => s.copyWith(task: () => task));
    await settleApp(tester);

    await go(tester, '/settings');
    await showField(tester);
    await tester.enterText(field, '30');
    await settleApp(tester);
    await go(tester, '/focus');

    expect(face(tester), '30:00');
    expect(find.text('POMODORO 30'), findsOneWidget);
    expect(container(tester).read(focusSetupProvider).task?.id, taskId);
    expect(find.text('Website relaunch'), findsWidgets);
  });

  testWidgets('a running session keeps the length it started with', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    clock = clock.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(face(tester), '24:00');

    await container(tester)
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(pomodoroMinutes: 50));
    await settleApp(tester);
    clock = clock.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(face(tester), '23:00');
    final r = await tester.runAsync(focus.running);
    expect(r!.session.plannedMinutes, 25);

    // The next one takes the new length.
    await tap(tester, 'focus-stop');
    expect(face(tester), '50:00');
    expect(find.text('POMODORO 50'), findsOneWidget);
  });

  testWidgets('a stored length outside the range is shown and used as 25', (
    tester,
  ) async {
    await open(tester, settings: const AppSettings(pomodoroMinutes: 900));
    expect(face(tester), '25:00');
    expect(find.text('POMODORO 25'), findsOneWidget);
    await go(tester, '/settings');
    await showField(tester);
    expect(tester.widget<TextField>(field).controller!.text, '25');
  });

  group('fits the smallest window', () {
    /// Fails when [text] is squeezed shorter than its own lines.
    void expectWhole(WidgetTester tester, Finder text, String what) {
      final p = tester.renderObject<RenderParagraph>(text);
      final needed = p.getMaxIntrinsicHeight(p.size.width);
      expect(
        p.size.height,
        greaterThanOrEqualTo(needed),
        reason: '$what is ${p.size.height}px tall but its text needs $needed',
      );
      expect(p.didExceedMaxLines, isFalse, reason: '$what is cut short');
    }

    /// Passes when [error] is null, or is the overflow of Settings' tab
    /// list: a bottom overflow by as much as that column's tabs need
    /// beyond its height.
    void expectOnlyTabListOverflow(WidgetTester tester, Object? error) {
      if (error == null) return;
      final match = RegExp(
        r'A RenderFlex overflowed by ([0-9.]+) pixels on the bottom',
      ).firstMatch('$error');
      expect(match, isNotNull, reason: 'not a column overflow: $error');
      final rail = find.ancestor(
        of: find.text(settingsTabs.last.label),
        matching: find.byWidgetPredicate(
          (w) => w is Column && w.children.length == settingsTabs.length,
        ),
      );
      expect(rail, findsOneWidget, reason: 'the tab list');
      final flex = tester.renderObject<RenderFlex>(rail);
      var needed = 0.0;
      for (var c = flex.firstChild; c != null; c = flex.childAfter(c)) {
        needed += c.size.height;
      }
      final over = needed - flex.size.height;
      expect(
        double.parse(match!.group(1)!),
        moreOrLessEquals(over, epsilon: 0.5),
        reason: 'the overflow reported is not the tab list ($over px over)',
      );
    }

    testWidgets('at 1100x700 the Focus group and its message fit', (
      tester,
    ) async {
      await open(tester, size: const Size(1100, 700), location: '/settings');
      await showField(tester);
      expect(tester.takeException(), isNull);
      await tester.enterText(field, '4');
      await tester.pump();
      await showField(tester);
      expect(tester.takeException(), isNull);
      expectWhole(tester, find.text(message), 'the message');
      expectWhole(tester, find.text('Pomodoro length'), 'the label');
      expect(tester.getSize(field).width, lessThanOrEqualTo(1100));
    });

    testWidgets('at double text size the Focus group and its message fit', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: const Size(1100, 700), location: '/settings');
      // Settings' own tab list (a fixed column beside the scrolling
      // sections) is known to overflow at double size; that report comes
      // as the page opens. It is let through only when it is exactly that
      // column's overflow (a second overflow would fail the test anyway).
      expectOnlyTabListOverflow(tester, tester.takeException());
      await showField(tester);
      await tester.enterText(field, '4');
      await tester.pump();
      await showField(tester);
      expect(tester.takeException(), isNull);
      expectWhole(tester, find.text(message), 'the message');
      expectWhole(tester, find.text('Pomodoro length'), 'the label');
      for (final part in [field, find.text(message)]) {
        expect(tester.getRect(part).right, lessThanOrEqualTo(1100));
      }
    });

    testWidgets('at 1100x700 and double text the Focus page shows a long '
        'length', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(
        tester,
        size: const Size(1100, 700),
        settings: const AppSettings(pomodoroMinutes: 120),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('POMODORO 120'), findsOneWidget);
      expect(face(tester), '2:00:00');
    });
  });
}
