// Renders the command palette (Ctrl+K) from the REAL widget tree to PNGs for
// visual review (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/palette_screens_test.dart
// Output: build/review_frames/palette_*.png
//
// Uses an in-memory database with made-up records: no personal data.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/search_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/palette/application/palette.dart';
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

/// A few made-up tasks, projects, notes and habits: the page behind the
/// palette isn't empty, and "relaunch" finds some of each.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final project = await ProjectRepository(db, activity).create(
    name: 'Website relaunch',
    environment: LifeEnvironment.work,
    deadline: DateTime(2027, 3, 12),
  );
  await ProjectRepository(db, activity).create(
    name: 'Relaunch the newsletter',
    environment: LifeEnvironment.work,
    status: ProjectStatus.planning,
  );
  final tasks = TaskRepository(db, activity);
  await tasks.create(
    title: 'Relaunch press kit',
    environment: LifeEnvironment.work,
    projectId: project,
    status: TaskStatus.completed,
  );
  await tasks.create(
    title: 'Call the venue about the party',
    environment: LifeEnvironment.personal,
  );
  for (final (title, env, inProject) in [
    ('Website relaunch: final copy review', LifeEnvironment.work, true),
    ('Relaunch day: check the redirects', LifeEnvironment.work, true),
    ('Send the invoice to Alex Doe', LifeEnvironment.work, false),
    ('Book the dentist', LifeEnvironment.personal, false),
    ('Plan the team offsite agenda', LifeEnvironment.work, false),
    ('Renew the gym membership', LifeEnvironment.personal, false),
  ]) {
    await tasks.create(
      title: title,
      environment: env,
      projectId: inProject ? project : null,
      dueAt: inProject ? DateTime(2027, 3, 2) : null,
    );
  }
  final notes = NoteRepository(db, activity);
  await notes.create(
    title: 'Relaunch retro',
    body: 'What went well: the new menu and the faster pages.',
    environment: LifeEnvironment.work,
  );
  await notes.create(
    body: 'Relaunch the reading club\nAsk Sam about the March book.',
    environment: LifeEnvironment.personal,
  );
  final habits = HabitRepository(db);
  await habits.create(
    name: 'Review the relaunch numbers',
    environment: LifeEnvironment.work,
    schedule: HabitSchedule.weekly,
    timesPerWeek: 2,
  );
}

/// The search, held back or failing on demand, for the frames of its
/// states.
class _ReviewSearch extends SearchRepository {
  _ReviewSearch(super.db);
  Completer<void>? hold;
  bool fail = false;

  @override
  Future<List<TaskHit>> findTasks(
    String query, {
    LifeEnvironment? environment,
    int limit = SearchRepository.defaultLimit,
  }) async {
    await hold?.future;
    if (fail) throw StateError('the database file is locked');
    return super.findTasks(query, environment: environment, limit: limit);
  }
}

/// The clock the frames are drawn at, so their dates never change.
final _now = DateTime(2026, 12, 22, 10, 30);

/// Made-up entries with long names, for the overflow check: more than the
/// 50 the palette shows.
final _longItems = [
  for (var i = 1; i <= 60; i++)
    PaletteItem(
      id: 'long$i',
      kind: PaletteKind.section,
      label:
          'Phase $i: website relaunch planning board for the spring '
          'campaign, with a name far longer than the palette',
      detail:
          'A second line that is just as long, to show it shortens with '
          'an ellipsis',
      icon: Icons.folder_special_rounded,
      shortcut: i <= 9 ? 'Ctrl + $i' : null,
      run: (_) {},
    ),
];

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

  for (final (sizeName, size) in [
    ('1600', const Size(1600, 1000)),
    ('min_1100', const Size(1100, 700)),
  ]) {
    for (final (variant, theme) in [
      ('dark', AppThemeMode.dark),
      ('light', AppThemeMode.light),
      ('long', AppThemeMode.dark),
      ('large', AppThemeMode.dark),
      ('states', AppThemeMode.dark),
    ]) {
      final name = '${variant}_$sizeName';
      testWidgets('palette $name', (tester) async {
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
        if (variant == 'large') {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final bootstrap = await tester.runAsync(
          () => BootstrapConfig.load(tmp),
        );
        final search = _ReviewSearch(db);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ProviderScope(
              overrides: <Override>[
                databaseProvider.overrideWithValue(db),
                initialSettingsProvider.overrideWithValue(
                  AppSettings(userName: 'Alex Doe', themeMode: theme),
                ),
                bootstrapConfigProvider.overrideWithValue(bootstrap!),
                appDataDirProvider.overrideWithValue(() async => tmp),
                nowProvider.overrideWithValue(_now),
                searchRepositoryProvider.overrideWithValue(search),
                if (variant == 'long')
                  paletteItemsProvider.overrideWithValue(_longItems),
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
          expect(tester.takeException(), isNull, reason: suffix);
          await tester.runAsync(() async {
            final ro =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await ro.toImage(pixelRatio: 1);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File(
              p.join(outDir, 'palette_${name}_$suffix.png'),
            ).writeAsBytesSync(png!.buffer.asUint8List());
            image.dispose();
          });
        }

        Future<void> openPalette() async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await settle();
        }

        Future<void> closePalette() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle();
        }

        void go(String location) =>
            GoRouter.of(tester.element(find.byType(AppShell))).go(location);

        final field = find.byKey(const Key('palette-field'));
        await settle();
        go('/tasks');
        await settle();

        switch (variant) {
          case 'long':
            await openPalette();
            await shot('long_names');
            // Up wraps to the 50th and last result, scrolled into view.
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
            await shot('fifty_end');
          case 'large':
            // The Tasks page behind doesn't fit text this large yet (its
            // header and empty state); only the palette is checked here.
            await settle();
            tester.takeException();
            await openPalette();
            await shot('large_open');
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
            await shot('large_end');
            await tester.enterText(field, 'relaunch');
            await shot('large_grouped');
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
            await shot('large_grouped_end');
            await tester.enterText(field, 'zebra');
            await shot('large_no_match');
          case 'light':
            await openPalette();
            await shot('open');
            await tester.enterText(field, 'cal');
            await shot('typed');
            await tester.enterText(field, 'relaunch');
            await shot('grouped');
            // The keyboard on the project, below the tasks' group.
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            }
            await shot('item_selected');
            await tester.enterText(field, 'zebra');
            await shot('no_match');
            await closePalette();
            go('/settings?tab=shortcuts');
            await shot('settings_shortcuts');
          case 'states':
            await openPalette();
            // Only tasks and a habit match; no page.
            await tester.enterText(field, 'review');
            await shot('items_only');
            // A finished task says so.
            await tester.enterText(field, 'press kit');
            await shot('done');
            // The search held back: pages at once, the rest on its way.
            // (Typed into an empty box: once something was found, the
            // last finds stand in while the next search runs.)
            await tester.enterText(field, '');
            search.hold = Completer<void>();
            await tester.enterText(field, 'cal');
            await shot('searching');
            search.hold!.complete();
            search.hold = null;
            await settle();
            // The search failing: pages still listed, and what to do.
            search.fail = true;
            await tester.enterText(field, 'tasks');
            await shot('search_failed');
            search.fail = false;
          default:
            await shot('top_bar');
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(
              location: tester.getCenter(find.byKey(const Key('open-palette'))),
            );
            // Past the app's tooltip delay (450 ms) and its fade.
            await tester.pump(const Duration(milliseconds: 800));
            await shot('top_bar_tooltip');
            await mouse.moveTo(Offset.zero);
            await settle();
            await openPalette();
            await shot('open');
            // The mouse over Calendar while the keyboard's choice is My Day.
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await mouse.moveTo(
              tester.getCenter(
                find.byKey(const ValueKey('palette-item-section:calendar')),
              ),
            );
            await shot('hover');
            await mouse.removePointer();
            await tester.enterText(field, 'cal');
            await shot('typed');
            await tester.enterText(field, '');
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await shot('moved');
            // Tasks, projects, notes and habits, grouped after the pages.
            await tester.enterText(field, 'relaunch');
            await shot('grouped');
            // The keyboard on the project, below the tasks' group.
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            }
            await shot('item_selected');
            await tester.enterText(field, 'zebra');
            await shot('no_match');
            await closePalette();
            // Opened while a page's search field has the keyboard.
            await tester.tap(find.byKey(const Key('task-search')));
            await tester.enterText(find.byKey(const Key('task-search')), 'inv');
            await settle();
            await openPalette();
            await shot('from_field');
            await closePalette();
            go('/settings?tab=shortcuts');
            await shot('settings_shortcuts');
        }
      });
    }
  }
}
