// Renders the Notes page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/notes_screens_test.dart
// Output: build/review_frames/notes_*.png
//
// Uses an in-memory database with made-up notes: no
// personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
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
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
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

/// A line break (kept out of the strings below).
final _nl = String.fromCharCode(10);

/// A believable set of notes.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final notes = NoteRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final site = await projects.create(
    name: 'Website relaunch',
    environment: LifeEnvironment.work,
  );
  final launch = await TaskRepository(db, activity).create(
    title: 'Prepare the launch',
    environment: LifeEnvironment.work,
    projectId: site,
    priority: Priority.high,
  );
  await projects.create(
    name: 'Mobile app 2.0',
    environment: LifeEnvironment.work,
    color: 0xFF8B5CF6,
  );
  final now = DateTime.now();
  Future<void> note(
    String title,
    String body, {
    LifeEnvironment env = LifeEnvironment.work,
    bool pinned = false,
    int daysAgo = 0,
    List<String> tags = const [],
    String? projectId,
    String? taskId,
  }) async {
    final id = await notes.create(
      environment: env,
      title: title,
      body: body,
      pinned: pinned,
      tags: tags,
      projectId: projectId,
      taskId: taskId,
    );
    await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
      NotesCompanion(
        updatedAt: Value(now.subtract(Duration(days: daysAgo, minutes: 7))),
      ),
    );
  }

  await note(
    'Launch checklist',
    [
      '- [x] Redirect map',
      '- [x] Analytics',
      '- [ ] Press kit',
      '- [ ] Status page',
      '- [ ] Announce',
    ].join(_nl),
    pinned: true,
    tags: ['launch', 'website'],
    projectId: site,
    taskId: launch,
  );
  await note(
    'Wi-Fi and door codes',
    [
      'Guest network: Harbour-Guest',
      'Door: ask Sam for this month’s code',
      'Printer: 3rd floor, by the kitchen',
    ].join(_nl),
    env: LifeEnvironment.personal,
    pinned: true,
    daysAgo: 3,
    tags: ['home'],
  );
  await note(
    'Meeting with Maya',
    [
      '## Decisions',
      '- Ship the **beta** on the 14th.',
      '- Keep the old URLs working for a year.',
      '',
      '## Open',
      '1. Who owns the status page?',
      '2. Budget for the launch video',
      '',
      '> Maya: "No launch on a Friday."',
      '',
      'Plan: https://example.com/launch-plan',
    ].join(_nl),
    tags: ['launch', 'meetings'],
    projectId: site,
  );
  await note(
    '',
    [
      'Ideas for the conference talk',
      'Start with the outage story',
      'One slide per lesson',
      'Live demo only if the Wi-Fi holds',
    ].join(_nl),
    daysAgo: 1,
  );
  await note(
    'Books to read',
    [
      '- The Pragmatic Programmer',
      '- Thinking in Systems',
      '- A Philosophy of Software Design',
    ].join(_nl),
    env: LifeEnvironment.personal,
    daysAgo: 1,
    tags: ['someday'],
  );
  await note(
    'Kitchen measurements',
    [
      'Wall A: 3.42 m',
      'Wall B: 2.80 m',
      'Ceiling: 2.55 m',
      'Window sill at 0.95 m',
    ].join(_nl),
    env: LifeEnvironment.personal,
    daysAgo: 4,
    tags: ['home', 'renovation'],
  );
  await note(
    'Quarterly goals',
    [
      '1. Relaunch the website',
      '2. Mobile app 2.0 in beta',
      '3. Onboarding kit for new clients',
    ].join(_nl),
    daysAgo: 9,
  );
  await note(
    'Gift ideas',
    ['Mum: the blue teapot', 'Alex: climbing chalk bag'].join(_nl),
    env: LifeEnvironment.personal,
    daysAgo: 20,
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
  ]) {
    testWidgets('notes $name', (tester) async {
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
                const AppSettings(userName: 'Alex Doe'),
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
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'notes_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/notes');
      await shot('page');
      // Writing a new one.
      await tester.tap(find.byKey(const Key('notes-new')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('note-title')),
        'Retro notes',
      );
      await tester.enterText(
        find.byKey(const Key('note-body')),
        [
          'Went well: the release checklist.',
          'To change: test at odd hours too.',
        ].join(_nl),
      );
      await shot('editor_new');
      // Leaving with something typed asks first.
      await tester.tap(find.byKey(const Key('note-cancel')));
      await shot('discard');
      await tester.tap(find.byKey(const Key('note-discard-confirm')));
      await settle();
      // Reading one: formatted, with a checklist that can be ticked.
      await tester.tap(find.text('Launch checklist'));
      await shot('reading_checklist');
      await tester.tap(find.byKey(const ValueKey('note-task-2')));
      await shot('checklist_ticked');
      await tester.tap(find.byKey(const Key('note-close')));
      await settle();
      await tester.tap(find.text('Meeting with Maya'));
      await shot('reading');
      // Changing its text.
      await tester.tap(find.text('WRITE'));
      await shot('editor_edit');
      await tester.tap(find.byKey(const Key('note-close')));
      await settle();
      // Its tags, and adding one.
      await tester.tap(find.text('Meeting with Maya'));
      await settle();
      await tester.enterText(find.byKey(const Key('note-add-tag')), 'beta');
      await shot('editor_tags');
      await tester.tap(find.byKey(const Key('note-cancel')));
      await settle();
      await tester.tap(find.byKey(const Key('note-discard-confirm')));
      await settle();
      // Searching, then narrowing to a tag.
      await tester.enterText(find.byKey(const Key('notes-search')), 'status');
      await shot('search');
      await tester.enterText(find.byKey(const Key('notes-search')), 'zebra');
      await shot('no_match');
      await tester.tap(find.byKey(const Key('notes-clear-filters')));
      await settle();
      await tester.tap(find.text('#launch  2'));
      await shot('tag_filter');
      await tester.tap(find.text('#launch  2'));
      await settle();
      // Picking a note's project.
      await tester.tap(find.text('Meeting with Maya'));
      await settle();
      await tester.tap(find.byKey(const Key('note-project')));
      await shot('editor_project');
      await tester.tap(find.text('Website relaunch').last);
      await settle();
      await tester.tap(find.byKey(const Key('note-close')));
      await settle();
      // Deleting one, with Undo.
      await tester.tap(find.byTooltip('Delete').last);
      await shot('deleted_undo');
      ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      ).clearSnackBars();
      await settle();
      // The project's dashboard lists its notes.
      GoRouter.of(tester.element(find.byType(AppShell))).go('/projects');
      await settle();
      await tester.tap(find.text('Website relaunch'));
      await settle();
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('project-dashboard')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var i = 0; i < 3; i++) {
        list.position.jumpTo(list.position.maxScrollExtent);
        await settle();
      }
      await shot('project_linked');
      // A task's details list its notes.
      GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
      await settle();
      await tester.tap(find.text('Prepare the launch'));
      await settle();
      await tester.ensureVisible(find.byKey(const Key('task-add-note')));
      await shot('task_linked');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      // A note from quick capture.
      GoRouter.of(tester.element(find.byType(AppShell))).go('/notes');
      await settle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle();
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'note: Call the venue about parking #launch',
      );
      await shot('capture_note');
      await tester.tap(find.byKey(const Key('capture-add')));
      await shot('capture_added');
    });
  }
}
