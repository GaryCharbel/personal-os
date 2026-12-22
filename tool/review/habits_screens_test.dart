// Renders the Habits page and a habit's details from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/habits_screens_test.dart
// Output: build/review_frames/habits_*.png
//
// Uses an in-memory database with made-up habits: no
// personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/habits/application/habits.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames';

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

/// A believable set of habits, added half a year ago, with the days since
/// filled in.
Future<void> _seed(AppDatabase db) async {
  final habits = HabitRepository(db);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  Future<String> habit(
    String name, {
    LifeEnvironment env = LifeEnvironment.personal,
    HabitSchedule schedule = HabitSchedule.daily,
    int times = 3,
    List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
    int? color,
    // Which of the last days it was done on (0 = today).
    required bool Function(int daysAgo, DateTime day) done,
  }) async {
    final id = await habits.create(
      name: name,
      environment: env,
      schedule: schedule,
      timesPerWeek: times,
      weekdayMask: maskOf(weekdays),
      color: color,
    );
    await habits.update(
      id,
      HabitsCompanion(
        createdAt: Value(DateTime(today.year, today.month, today.day - 200)),
      ),
    );
    for (var i = 0; i < 190; i++) {
      final day = DateTime(today.year, today.month, today.day - i);
      if (done(i, day)) await habits.setDone(id, day, true);
    }
    return id;
  }

  /// Archives [id], [daysAgo] days ago.
  Future<void> archive(String id, int daysAgo) => habits.update(
    id,
    HabitsCompanion(
      archivedAt: Value(DateTime(today.year, today.month, today.day - daysAgo)),
    ),
  );

  await habit(
    'Daily planning',
    env: LifeEnvironment.work,
    done: (i, d) => i >= 1 && i <= 23,
  );
  // (a run going now, and a patchy half year behind it)
  await habit(
    'Reading',
    color: 0xFF14B8A6,
    done: (i, d) => i <= 8 || (i > 12 && i % 9 != 4 && (i * 7) % 23 > 3),
  );
  await habit(
    'Gym',
    schedule: HabitSchedule.weekly,
    times: 3,
    color: 0xFFF59E0B,
    done: (i, d) => const {1, 3, 6}.contains(d.weekday) && i >= 1,
  );
  await habit(
    'Boxing',
    schedule: HabitSchedule.custom,
    weekdays: [2, 4],
    color: 0xFFF43F5E,
    done: (i, d) => (d.weekday == 2 || d.weekday == 4) && i >= 1 && i < 30,
  );
  await habit(
    'Sleep by 11',
    color: 0xFF8B5CF6,
    done: (i, d) => i == 2 || i == 3,
  );
  await habit(
    'Inbox to zero',
    env: LifeEnvironment.work,
    schedule: HabitSchedule.custom,
    weekdays: [1, 2, 3, 4, 5],
    color: 0xFF22D3EE,
    done: (i, d) => false,
  );
  // Two that were stopped: off the list, their history kept.
  await archive(
    await habit(
      'Language class',
      schedule: HabitSchedule.custom,
      weekdays: [2, 4],
      color: 0xFF10B981,
      done: (i, d) => (d.weekday == 2 || d.weekday == 4) && i > 40 && i < 150,
    ),
    40,
  );
  await archive(
    await habit(
      'Journaling before bed, a page a night',
      color: 0xFFEC4899,
      done: (i, d) => i > 90 && i % 5 != 0,
    ),
    90,
  );
}

Future<void> main() async {
  var root = Directory(p.dirname(p.dirname(Platform.resolvedExecutable)));
  while (!Directory(
        p.join(root.path, 'bin', 'cache', 'artifacts'),
      ).existsSync() &&
      root.parent.path != root.path) {
    root = root.parent;
  }

  setUpAll(() async {
    await _loadFont('Inter', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
        'assets/fonts/Inter-$w.ttf',
    ]);
    await _loadFont('MaterialIcons', [
      p.join(
        root.path,
        'bin',
        'cache',
        'artifacts',
        'material_fonts',
        'materialicons-regular.otf',
      ),
    ]);
    Directory(outDir).createSync(recursive: true);
  });

  for (final (name, size) in [
    ('dark_1600', const Size(1600, 1000)),
    ('dark_min_1100', const Size(1100, 700)),
    // (light: only the archived habits, to check they stay readable)
    ('light_1600', const Size(1600, 1000)),
    ('light_min_1100', const Size(1100, 700)),
  ]) {
    testWidgets('habits $name', (tester) async {
      final light = name.startsWith('light');
      const lightShots = {'archived', 'details_archived'};
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      await tester.runAsync(() => _seed(db));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              initialSettingsProvider.overrideWithValue(
                AppSettings(
                  userName: 'Alex Doe',
                  themeMode: light ? AppThemeMode.light : AppThemeMode.dark,
                ),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
            ],
            child: const PersonalOsApp(),
          ),
        ),
      );

      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      Future<void> shot(String suffix) async {
        await settle();
        if (light && !lightShots.contains(suffix)) return;
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'habits_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/habits');
      await shot('page');
      // A new habit, on chosen days.
      await tester.tap(find.byKey(const Key('habits-new')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('habit-name')),
        'Language class',
      );
      await tester.tap(find.text('CHOSEN DAYS'));
      await shot('editor_new');
      await tester.tap(find.text('TIMES A WEEK'));
      await shot('editor_times');
      await tester.tap(find.text('Cancel'));
      await settle();
      // One habit's history: its figures, calendar and weeks.
      await tester.tap(find.text('Reading'));
      await shot('details');
      // A missed day, ticked from the calendar, with its tooltip.
      final now = DateTime.now();
      final missed = dayKey(DateTime(now.year, now.month, now.day - 10));
      final cell = find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('habit-heat-') &&
            k.value.endsWith(missed);
      });
      await tester.tap(cell);
      await settle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(cell));
      await tester.pump(const Duration(seconds: 2));
      await shot('details_ticked');
      await mouse.moveTo(Offset.zero);
      await settle();
      // A number of times a week: its figures are in weeks.
      await tester.tap(find.byKey(const Key('habit-back')));
      await settle();
      await tester.tap(find.text('Gym'));
      await shot('details_weekly');
      await tester.drag(
        find.byKey(const Key('habit-details')),
        const Offset(0, -600),
      );
      await shot('details_weekly_end');
      await tester.tap(find.byKey(const Key('habit-back')));
      await settle();
      // Chosen days: missed days and days that aren't its days, together.
      await tester.tap(find.text('Boxing'));
      await shot('details_days');
      // The calendar from the keyboard: the cursor's ring, two weeks back.
      Focus.of(
        tester.element(
          find
              .descendant(
                of: find.byKey(const Key('habit-heat-grid')),
                matching: find.byType(Row),
              )
              .first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await shot('details_days_focused');
      await tester.tap(find.byKey(const Key('habit-back')));
      await settle();
      // Archiving one, with Undo: Reading, ticked this week.
      await tester.tap(find.byTooltip('Archive (its history is kept)').at(1));
      await shot('archived_undo');
      await tester.pump(const Duration(seconds: 8));
      await settle();
      // The archived ones shown, below the active ones.
      await tester.tap(find.byKey(const Key('habits-show-archived')));
      await settle();
      await tester.ensureVisible(find.byKey(const Key('habits-archived')));
      await settle();
      await shot('archived');
      // An archived habit's history, archived weeks ago: its figures stop
      // there, and the days since aren't missed. Only to look at.
      await tester.ensureVisible(find.text('Language class'));
      await settle();
      await tester.tap(find.text('Language class'));
      await shot('details_archived');
      await tester.tap(find.byKey(const Key('habit-back')));
      await settle();
      await tester.tap(find.byKey(const Key('habits-show-archived')));
      await settle();
      // Deleting one, with Undo.
      await tester.tap(find.byTooltip('Delete').last);
      await shot('deleted_undo');
      await tester.pump(const Duration(seconds: 8));
      await settle();
      // Everything archived, and the archived ones hidden.
      // (one statement for them all: transactions one after another,
      // inside runAsync while the page's live queries are open, wait on the
      // test's fake clock)
      await tester.runAsync(
        () => (db.update(db.habits)..where((h) => h.archivedAt.isNull())).write(
          HabitsCompanion(archivedAt: Value(DateTime.now())),
        ),
      );
      await shot('only_archived');
      // A new habit a number of times a week, added part-way through this
      // week: the week's figure waits for its first whole week.
      final today = DateTime(now.year, now.month, now.day);
      // (added after the week's first day, whatever day this runs)
      final added = today.weekday == DateTime.monday
          ? DateTime(today.year, today.month, today.day + 1)
          : today;
      // (plain inserts, one statement each: see above)
      await tester.runAsync(
        () => db
            .into(db.habits)
            .insert(
              HabitsCompanion.insert(
                id: const Value('swimming'),
                name: 'Swimming',
                environment: LifeEnvironment.personal,
                schedule: const Value(HabitSchedule.weekly),
                timesPerWeek: const Value(2),
                color: const Value(0xFF0EA5E9),
                sortOrder: const Value(100),
                createdAt: Value(added),
              ),
            ),
      );
      await tester.runAsync(
        () => db
            .into(db.habitLogs)
            .insert(
              HabitLogsCompanion.insert(
                habitId: 'swimming',
                day: dayKey(today),
              ),
            ),
      );
      await shot('week_waiting');
      // Its history: no full week yet.
      await tester.tap(find.text('Swimming'));
      await settle();
      await tester.drag(
        find.byKey(const Key('habit-details')),
        const Offset(0, -600),
      );
      await shot('details_new_weekly');
    });
  }
}
