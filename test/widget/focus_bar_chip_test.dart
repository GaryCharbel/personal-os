import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/top_bar.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/focus/application/focus.dart';
import 'package:personal_os/features/focus/presentation/focus_bar_chip.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  late TaskRepository tasks;
  // The injected clock: the tests move it; real time never matters.
  late DateTime clock;
  final day = DateTime(2026, 5, 4);

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => clock);
    tasks = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_focus_chip_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const chip = Key('focus-bar-chip');
  const time = Key('focus-bar-chip-time');
  const taskTitle = Key('focus-bar-chip-task');

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    String location = '/tasks',
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: location,
    settings: settings,
    overrides: [
      focusClockProvider.overrideWithValue(() => clock),
      todayProvider.overrideWithValue(day),
    ],
  );

  /// A write while the app runs: started here, like the app's own, and
  /// pumped until done (inside runAsync it would wait for a query the fake
  /// clock holds while live streams are open).
  Future<T> write<T>(WidgetTester tester, Future<T> Function() op) async {
    var done = false;
    final f = op().whenComplete(() => done = true);
    for (var i = 0; i < 100 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    final result = await f;
    await settleApp(tester);
    return result;
  }

  /// Starts a session on the injected clock, as the app would.
  Future<String> start(
    WidgetTester tester, {
    FocusMode mode = FocusMode.pomodoro,
    int? minutes = 25,
    String? title = 'Website relaunch',
  }) async {
    return write(tester, () async {
      final taskId = title == null
          ? null
          : await tasks.create(title: title, environment: LifeEnvironment.work);
      return focus.start(
        mode: mode,
        plannedMinutes: minutes,
        taskId: taskId,
        env: LifeEnvironment.work,
      );
    });
  }

  /// Moves the clock on by [d] and lets the chip tick.
  Future<void> wait(WidgetTester tester, Duration d) async {
    clock = clock.add(d);
    await tester.pump(const Duration(seconds: 1));
  }

  String shown(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(time)).data!;

  Color? timeColour(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(time)).style?.color;

  bool isDark(WidgetTester tester) =>
      tester.element(find.byKey(chip)).glass.isDark;

  /// The lowest contrast of [target]'s colour ([colour]) against the chip's
  /// tint over what is painted behind the chip (the page at its darkest or
  /// lightest, every glow at full strength), at its corners and centre.
  double onChip(WidgetTester tester, Finder target, Color colour) {
    final tint = tester.widget<Material>(find.byKey(chip)).color!;
    final r = tester.getRect(target);
    return [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight, r.center]
        .map(
          (p) => contrastRatio(
            colour,
            Color.alphaBlend(tint, paintedAt(tester, target, p, Glows.peak)),
          ),
        )
        .reduce(math.min);
  }

  testWidgets('hidden with no session, shown when one starts, and the time '
      'follows the clock', (tester) async {
    await open(tester);
    expect(find.byKey(chip), findsNothing);

    await start(tester);
    expect(find.byKey(chip), findsOneWidget);
    expect(shown(tester), '25:00');
    expect(find.byKey(taskTitle), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(taskTitle)).data, 'Website relaunch');
    // Running: the figure is bold, in the primary text colour.
    final style = tester.widget<Text>(find.byKey(time)).style!;
    expect(style.fontWeight!.value, greaterThanOrEqualTo(700));
    expect(style.color, tester.element(find.byKey(chip)).glass.textPrimary);

    await wait(tester, const Duration(minutes: 1, seconds: 5));
    expect(shown(tester), '23:55');
    await wait(tester, const Duration(seconds: 1));
    expect(shown(tester), '23:54');

    // Stopped: gone again.
    await write(tester, () async {
      final open = await focus.running();
      await focus.stop(open!.session.id);
    });
    expect(find.byKey(chip), findsNothing);
  });

  testWidgets('a click opens Focus', (tester) async {
    await open(tester);
    await start(tester);
    await tester.tap(find.byKey(chip));
    await settleApp(tester);
    expect(find.byKey(const Key('focus-page')), findsOneWidget);
  });

  testWidgets('Tab reaches it after the Work/Personal toggle, Enter opens '
      'Focus, and the toggle keeps its arrow keys', (tester) async {
    await open(tester);
    await start(tester);

    // The toggle's picked segment has the keyboard.
    final all = find.descendant(
      of: find.byType(TopBar),
      matching: find.text('ALL'),
    );
    Focus.of(tester.element(all)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settleApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TopBar)),
    );
    expect(container.read(environmentFilterProvider), EnvironmentFilter.work);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find
          .descendant(
            of: find.byKey(chip),
            matching: find.byWidget(focused.widget),
          )
          .evaluate()
          .isNotEmpty,
      isTrue,
      reason: 'Tab from the toggle lands on the focus chip',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(find.byKey(const Key('focus-page')), findsOneWidget);
  });

  testWidgets('Space opens Focus too', (tester) async {
    await open(tester);
    await start(tester);
    final ring = find.descendant(
      of: find.byKey(chip),
      matching: find.byKey(const Key('focus-bar-chip-face')),
    );
    Focus.of(tester.element(ring)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    expect(find.byKey(const Key('focus-page')), findsOneWidget);
  });

  testWidgets('paused: the focused time stands still, in the warning colour, '
      'with the pause icon', (tester) async {
    await open(tester);
    final id = await start(tester);
    await wait(tester, const Duration(minutes: 7, seconds: 12));
    expect(
      timeColour(tester),
      tester.element(find.byKey(chip)).glass.textPrimary,
    );
    await write(tester, () => focus.pause(id));
    expect(shown(tester), '07:12');
    expect(timeColour(tester), AppPalette.warningText(isDark: isDark(tester)));
    expect(
      find.descendant(
        of: find.byKey(chip),
        matching: find.byIcon(Icons.pause_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(chip), matching: find.text('Paused')),
      findsOneWidget,
    );
    await wait(tester, const Duration(minutes: 10));
    expect(shown(tester), '07:12');
  });

  for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
    testWidgets('past the end of a block (${mode.name}): it keeps counting '
        'with a plus, done as on the Focus page (green and a check, not '
        'amber), and reads', (tester) async {
      await open(tester, settings: AppSettings(themeMode: mode));
      await start(tester);
      await wait(tester, const Duration(minutes: 28, seconds: 10));
      expect(shown(tester), '+03:10');
      final dark = isDark(tester);
      final g = tester.element(find.byKey(chip)).glass;
      // The success green where it reads as text (dark); on the light
      // theme the green is too pale for text, so the figure is in the
      // secondary text colour and the green stays on the icon and tint.
      expect(timeColour(tester), dark ? AppPalette.success : g.textSecondary);
      expect(timeColour(tester), isNot(AppPalette.warningText(isDark: dark)));
      final check = find.descendant(
        of: find.byKey(chip),
        matching: find.byIcon(Icons.check_circle_rounded),
      );
      expect(check, findsOneWidget, reason: 'not by colour alone');
      expect(tester.widget<Icon>(check).color, AppPalette.success);
      final ratio = onChip(tester, find.byKey(time), timeColour(tester)!);
      // (Measured: 5.2:1 on light, 5.4:1 on dark.)
      expect(ratio, greaterThanOrEqualTo(4.5), reason: 'the figure reads');

      final tip = tester.widget<Tooltip>(
        find.ancestor(of: find.byKey(chip), matching: find.byType(Tooltip)),
      );
      expect(tip.message, startsWith('Focus block done on Website relaunch'));
      await wait(tester, const Duration(seconds: 1));
      expect(shown(tester), '+03:11');
    });
  }

  testWidgets('a stopwatch counts up', (tester) async {
    await open(tester);
    await start(tester, mode: FocusMode.stopwatch, minutes: null, title: null);
    await wait(tester, const Duration(minutes: 62, seconds: 3));
    expect(shown(tester), '1:02:03');
    // No task: nothing named.
    expect(find.byKey(taskTitle), findsNothing);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('at 1100x700 and ${scale}x text it fits, and nothing else in '
        'the top bar moves when it appears', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: const Size(1100, 700));
      final bar = find.byType(TopBar);
      final palette = find.byKey(const Key('open-palette'));
      final toggle = find.descendant(of: bar, matching: find.text('PERSONAL'));
      final before = (
        tester.getSize(bar),
        tester.getRect(palette),
        tester.getRect(toggle),
      );

      await start(
        tester,
        title:
            'Write the long overdue quarterly report on the website relaunch '
            'for the whole team, with every appendix and all the figures',
      );
      await wait(tester, const Duration(minutes: 72, seconds: 9));
      expect(tester.takeException(), isNull);
      expect(find.byKey(chip), findsOneWidget);
      expect(shown(tester), '+47:09');
      // The title where it has room; at double text size the bar is too
      // short for more than a few letters of it, so just the time.
      expect(find.byKey(taskTitle), scale == 1 ? findsOneWidget : findsNothing);
      expect(tester.getSize(bar), before.$1, reason: 'the bar keeps its size');
      expect(tester.getRect(palette), before.$2);
      expect(tester.getRect(toggle), before.$3);

      // The figure is whole, never clipped or cut short.
      final p = tester.renderObject<RenderParagraph>(find.byKey(time));
      expect(p.didExceedMaxLines, isFalse);
      expect(
        p.size.height,
        greaterThanOrEqualTo(p.getMaxIntrinsicHeight(p.size.width)),
      );
      // It sits inside the bar, clear of the toggle and the palette button.
      final c = tester.getRect(find.byKey(chip));
      expect(c.left, greaterThan(tester.getRect(toggle).right));
      expect(c.right, lessThanOrEqualTo(tester.getRect(palette).left));
      expect(c.top, greaterThanOrEqualTo(tester.getRect(bar).top));
      expect(c.bottom, lessThanOrEqualTo(tester.getRect(bar).bottom));

      // On a page without the toggle too.
      await openSettings(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(bar), before.$1);
      expect(find.byKey(chip), findsOneWidget);
    });
  }

  for (final width in [120.0, 200.0]) {
    testWidgets('in a ${width.round()}px space at 2x text it shrinks to the '
        'icon and the time, and its tooltip names the task', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final start = DateTime.utc(2026, 5, 4, 9);
      final entry = FocusEntry(
        session: FocusSession(
          id: 's1',
          createdAt: start,
          updatedAt: start,
          environment: LifeEnvironment.work,
          taskId: 't1',
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          startedAt: start,
          pausedSeconds: 0,
          interruptions: 0,
          notes: '',
        ),
        taskTitle: 'Website relaunch',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            focusRunningProvider.overrideWith((ref) => Stream.value(entry)),
            focusClockProvider.overrideWithValue(() => start),
          ],
          child: MaterialApp(
            theme: AppTheme.build(
              dark: true,
              accent: AppPalette.blue,
              glassIntensity: 1,
              blurIntensity: 1,
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: const Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FocusBarChip(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(chip), findsOneWidget);
      expect(find.byKey(taskTitle), findsNothing);
      expect(shown(tester), '25:00');
      expect(tester.getSize(find.byKey(chip)).width, lessThanOrEqualTo(width));
      final tip = tester.widget<Tooltip>(
        find.ancestor(of: find.byKey(chip), matching: find.byType(Tooltip)),
      );
      expect(tip.message, contains('Website relaunch'));
      expect(tip.message, contains('open Focus'));
      // Unmounted, so its one-second timer is gone.
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('with Reduce motion on nothing moves while it ticks', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    await start(tester);
    // Crossing the end of the block: the colour changes at once.
    await wait(tester, const Duration(minutes: 30));
    expect(shown(tester), '+05:00');
    expect(tester.hasRunningAnimations, isFalse);
    await wait(tester, const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a screen reader hears what it is, in minutes, not the digits '
      'every second', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await start(tester);
    await wait(tester, const Duration(minutes: 12, seconds: 30));
    expect(
      find.bySemanticsLabel(
        'Focus session, 12 minutes left, on Website relaunch',
      ),
      findsOneWidget,
    );
    final node = tester.getSemantics(find.byKey(chip));
    expect(node.label, isNot(contains(':')));
    // What it does is said as a hint (the tooltip is only for the eye), and
    // a screen reader can press it.
    expect(node.hint, 'Opens Focus, to pause or stop it');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.flagsCollection.isLiveRegion, isFalse);
    // A Tab stop: it says it can take the keyboard, and (below) that it has.
    expect(node.flagsCollection.isFocused, Tristate.isFalse);
    // A few seconds on, the same words (nothing new to announce).
    await wait(tester, const Duration(seconds: 1));
    await wait(tester, const Duration(seconds: 1));
    expect(
      find.bySemanticsLabel(
        'Focus session, 12 minutes left, on Website relaunch',
      ),
      findsOneWidget,
    );

    // Tab to it from the Work/Personal toggle just before it: the same one
    // node, now focused, with the same one label.
    final all = find.descendant(
      of: find.byType(TopBar),
      matching: find.text('ALL'),
    );
    Focus.of(tester.element(all)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = tester.getSemantics(find.byKey(chip));
    expect(focused.id, node.id);
    expect(focused.flagsCollection.isFocused, Tristate.isTrue);
    expect(
      focused.label,
      'Focus session, 12 minutes left, on Website relaunch',
    );
    expect(focused.tooltip, isEmpty, reason: 'one label, not two');
    expect(focused.flagsCollection.isLiveRegion, isFalse);
    semantics.dispose();
  });

  testWidgets('past the end a screen reader hears that the block is done', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await start(tester);
    await wait(tester, const Duration(minutes: 28, seconds: 10));
    expect(
      tester.getSemantics(find.byKey(chip)).label,
      'Focus block done, 3 minutes over, on Website relaunch',
    );
    semantics.dispose();
  });

  testWidgets('it turns over on the whole second of the app clock, not a '
      'second after it appeared', (tester) async {
    final start = DateTime.utc(2026, 5, 4, 9);
    // It appears 0.4 s into a second.
    var now = start.add(const Duration(milliseconds: 400));
    final entry = FocusEntry(
      session: FocusSession(
        id: 's1',
        createdAt: start,
        updatedAt: start,
        environment: LifeEnvironment.work,
        mode: FocusMode.pomodoro,
        plannedMinutes: 25,
        startedAt: start,
        pausedSeconds: 0,
        interruptions: 0,
        notes: '',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          focusRunningProvider.overrideWith((ref) => Stream.value(entry)),
          focusClockProvider.overrideWithValue(() => now),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            dark: true,
            accent: AppPalette.blue,
            glassIntensity: 1,
            blurIntensity: 1,
          ),
          home: const Scaffold(body: Center(child: FocusBarChip())),
        ),
      ),
    );
    await tester.pump();
    // (24:59.6 left, shown in whole seconds.)
    expect(shown(tester), '24:59');
    // The clock reaches the next whole second 0.6 s later: so does the chip.
    now = start.add(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 590));
    expect(shown(tester), '24:59');
    await tester.pump(const Duration(milliseconds: 10));
    expect(shown(tester), '24:58');
    // Then every whole second.
    now = start.add(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 990));
    expect(shown(tester), '24:58');
    await tester.pump(const Duration(milliseconds: 10));
    expect(shown(tester), '24:57');
    await tester.pumpWidget(const SizedBox());
  });
}
