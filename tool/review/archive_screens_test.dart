// Renders the Archive page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/archive_screens_test.dart
// Output: build/review_frames/archive_*.png
//
// Uses an in-memory database with made-up deleted things: no personal data.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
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
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/purge_impact.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/archive/application/archive.dart';
import 'package:personal_os/features/archive/presentation/archive_row.dart';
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

/// A believable Archive: things deleted over the last weeks, one task whose
/// project is deleted too, and a very long title.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final reminders = ReminderRepository(db, activity);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final events = EventRepository(db, activity, reminders: reminders);
  final notes = NoteRepository(db, activity);
  final now = DateTime.now();
  const work = LifeEnvironment.work, home = LifeEnvironment.personal;

  Future<void> stamp(String table, String id, Duration ago) => db.customUpdate(
    'UPDATE $table SET deleted_at = ? WHERE id = ?',
    variables: [
      Variable.withDateTime(now.subtract(ago)),
      Variable.withString(id),
    ],
  );

  // Everything is made while what it belongs to is still there, then
  // deleted, as in the app (a deleted task or project takes no new note).
  final site = await projects.create(
    name: 'Website relaunch',
    environment: work,
  );
  final podcast = await projects.create(name: 'Podcast', environment: home);

  Future<String> task(
    String title,
    Duration ago, {
    LifeEnvironment env = work,
    String? projectId,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: env,
      projectId: projectId,
    );
    await tasks.softDelete([id]);
    await stamp('tasks', id, ago);
    return id;
  }

  await task(
    'Write the launch announcement',
    const Duration(minutes: 12),
    projectId: site,
  );
  await task('Book the dentist', const Duration(hours: 3), env: home);
  await task(
    'Collect the signed contracts from the three suppliers, check the '
    'delivery terms against the quote and send the summary to finance '
    'before the quarterly review',
    const Duration(days: 1),
  );
  await task('Renew the parking permit', const Duration(days: 9), env: home);
  // A task reminder removed by hand, then its task deleted.
  final invoice = await tasks.create(
    title: 'Send the March invoice',
    environment: work,
  );
  final nudge = await reminders.create(
    title: 'Send the March invoice',
    environment: work,
    remindAt: DateTime(now.year, now.month, now.day + 3, 9),
    taskId: invoice,
  );
  await reminders.softDelete(nudge);
  await stamp('reminders', nudge, const Duration(days: 4));
  await tasks.softDelete([invoice]);
  await stamp('tasks', invoice, const Duration(days: 4));
  // A note on a task, the note deleted and then its task. (A note is
  // always on its task's side: moving a task takes its notes along.)
  final outline = await tasks.create(
    title: 'Draft the episode outline',
    environment: home,
  );
  final episode = await notes.create(
    environment: home,
    title: 'Episode ideas',
    taskId: outline,
  );
  await notes.softDelete(episode);
  await stamp('notes', episode, const Duration(days: 6));
  await tasks.softDelete([outline]);
  await stamp('tasks', outline, const Duration(days: 6));

  final start = DateTime(now.year, now.month, now.day + 2, 10);
  final review = await events.create(
    title: 'Design review',
    environment: work,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
  );
  await events.softDelete(review);
  await stamp('events', review, const Duration(days: 2));

  final call = await reminders.create(
    title: 'Call the bank about the card',
    environment: home,
    remindAt: start,
  );
  await reminders.softDelete(call);
  await stamp('reminders', call, const Duration(days: 5));

  final ideas = await notes.create(
    environment: work,
    title: 'Homepage ideas',
    projectId: site,
  );
  await notes.softDelete(ideas);
  await stamp('notes', ideas, const Duration(days: 3));
  final list = await notes.create(
    environment: home,
    body: 'Packing list\n- passport\n- charger',
  );
  await notes.softDelete(list);
  await stamp('notes', list, const Duration(days: 21));

  await projects.softDelete(site);
  await stamp('projects', site, const Duration(days: 3));
  await projects.softDelete(podcast);
  await stamp('projects', podcast, const Duration(days: 40));
}

/// One task with everything that can go with it, and a project with a live
/// task and a deleted one: what Delete forever asks about.
Future<void> _seedPurge(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final reminders = ReminderRepository(db, activity);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final notes = NoteRepository(db, activity);
  final now = DateTime.now();
  const work = LifeEnvironment.work;

  final site = await projects.create(
    name: 'Website relaunch',
    environment: work,
  );
  await projects.addMilestone(site, 'Beta');
  await tasks.create(
    title: 'Write the launch announcement',
    environment: work,
    projectId: site,
  );
  final font = await tasks.create(
    title: 'Pick a font',
    environment: work,
    projectId: site,
  );
  await tasks.softDelete([font]);

  final invoice = await tasks.create(
    title: 'Send the March invoice to the three suppliers',
    environment: work,
  );
  for (final step in ['Draft', 'Check the totals', 'Get it signed']) {
    await tasks.addSubtask(invoice, step);
  }
  await tasks.addSubtask(invoice, 'Receipt', kind: SubtaskKind.checklist);
  await tasks.addSubtask(invoice, 'PO number', kind: SubtaskKind.checklist);
  await reminders.create(
    title: 'Send the March invoice',
    environment: work,
    remindAt: DateTime(now.year, now.month, now.day + 3, 9),
    taskId: invoice,
  );
  for (final (folder, name) in [
    ('a1', 'invoice-march.pdf'),
    ('a2', 'receipts.zip'),
  ]) {
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            ownerType: EntityType.task,
            ownerId: invoice,
            fileName: name,
            path: '$folder/$name',
          ),
        );
  }
  await notes.create(
    environment: work,
    title: 'Invoice notes',
    taskId: invoice,
  );
  await tasks.softDelete([invoice]);
  await projects.softDelete(site);
}

/// Deleted habits: one archived before it was deleted, different
/// schedules, one on each side, a long name; and a deleted task.
Future<void> _seedHabits(AppDatabase db) async {
  final habits = HabitRepository(db);
  final tasks = TaskRepository(db, ActivityRepository(db));
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  const work = LifeEnvironment.work, home = LifeEnvironment.personal;

  Future<void> habit(
    String name,
    Duration ago, {
    LifeEnvironment env = home,
    HabitSchedule schedule = HabitSchedule.daily,
    int weekdayMask = 127,
    int days = 0,
    bool archived = false,
  }) async {
    final id = await habits.create(
      name: name,
      environment: env,
      schedule: schedule,
      weekdayMask: weekdayMask,
    );
    for (var i = 0; i < days; i++) {
      await habits.setDone(
        id,
        today.subtract(Duration(days: i * 2)),
        true,
        today: today,
      );
    }
    if (archived) await habits.setArchived(id, archived: true);
    await habits.softDelete(id);
    await db.customUpdate(
      'UPDATE habits SET deleted_at = ? WHERE id = ?',
      variables: [
        Variable.withDateTime(now.subtract(ago)),
        Variable.withString(id),
      ],
    );
  }

  await habit('Read 20 pages', const Duration(hours: 2), days: 24);
  await habit(
    'Morning stretch',
    const Duration(days: 1),
    days: 9,
    archived: true,
  );
  await habit(
    'Inbox zero before lunch',
    const Duration(days: 3),
    env: work,
    schedule: HabitSchedule.custom,
    weekdayMask: 31,
    days: 1,
  );
  await habit(
    'Practise the piano scales and arpeggios for half an hour, slowly, '
    'with the metronome on',
    const Duration(days: 12),
    schedule: HabitSchedule.weekly,
  );
  final t = await tasks.create(title: 'Book the dentist', environment: home);
  await tasks.softDelete([t]);
}

/// Archived tasks (put away from various statuses, one whose project is
/// deleted, a long title) beside a few deleted things.
Future<void> _seedArchivedTasks(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final now = DateTime.now();
  const work = LifeEnvironment.work, home = LifeEnvironment.personal;

  Future<void> archived(
    String title,
    Duration ago, {
    TaskStatus from = TaskStatus.todo,
    LifeEnvironment env = work,
    String? projectId,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: env,
      projectId: projectId,
    );
    if (from != TaskStatus.todo) await tasks.setStatus(id, from);
    await tasks.archive([id]);
    await db.customUpdate(
      'UPDATE tasks SET archived_at = ? WHERE id = ?',
      variables: [
        Variable.withDateTime(now.subtract(ago)),
        Variable.withString(id),
      ],
    );
  }

  final site = await projects.create(
    name: 'Website relaunch',
    environment: work,
  );
  await archived(
    'Pick a font',
    const Duration(hours: 5),
    from: TaskStatus.inProgress,
    projectId: site,
  );
  await archived(
    'Ask the printer for a quote',
    const Duration(days: 2),
    from: TaskStatus.waiting,
  );
  await archived(
    'Plan the summer trip',
    const Duration(days: 8),
    from: TaskStatus.completed,
    env: home,
  );
  await archived(
    'Collect the signed contracts from the three suppliers, check the '
    'delivery terms against the quote and send the summary to finance',
    const Duration(days: 30),
  );
  await projects.softDelete(site);
  final gone = await tasks.create(title: 'Book the dentist', environment: home);
  await tasks.softDelete([gone]);
}

/// Deleted Inbox items of each kind, on a side or none, one with several
/// lines and a long one; and a deleted note.
Future<void> _seedInbox(AppDatabase db) async {
  final inbox = InboxRepository(db);
  final notes = NoteRepository(db, ActivityRepository(db));
  final now = DateTime.now();

  Future<void> item(
    String text,
    Duration ago, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async {
    final id = await inbox.add(text, kind: kind, env: env);
    await inbox.softDelete(id);
    await db.customUpdate(
      'UPDATE inbox_items SET deleted_at = ? WHERE id = ?',
      variables: [
        Variable.withDateTime(now.subtract(ago)),
        Variable.withString(id),
      ],
    );
  }

  await item(
    'Call the plumber about the kitchen tap',
    const Duration(minutes: 20),
    env: LifeEnvironment.personal,
  );
  await item(
    'Buy stamps\nand envelopes for the cards',
    const Duration(hours: 4),
    kind: InboxKind.idea,
  );
  await item(
    'Ask the printer whether the new paper stock arrives before the '
    'brochure deadline, and if not which of the two backup papers they '
    'would recommend for the cover',
    const Duration(days: 2),
    kind: InboxKind.reminder,
    env: LifeEnvironment.work,
  );
  await item(
    'Dentist on Thursday',
    const Duration(days: 6),
    kind: InboxKind.event,
  );
  final n = await notes.create(
    environment: LifeEnvironment.work,
    title: 'Homepage ideas',
  );
  await notes.softDelete(n);
}

/// Deleted Finance entries on both sides, in three currencies, an income
/// among them, one with a long category and note; and a deleted note.
Future<void> _seedFinance(AppDatabase db) async {
  final finance = FinanceRepository(db);
  final notes = NoteRepository(db, ActivityRepository(db));
  final now = DateTime.now();
  String day(int daysAgo) {
    final d = now.subtract(Duration(days: daysAgo));
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> entry(
    String category,
    int minor,
    Duration ago, {
    String currency = 'USD',
    MoneyDirection direction = MoneyDirection.expense,
    LifeEnvironment env = LifeEnvironment.personal,
    String note = '',
    int daysAgo = 3,
  }) async {
    final id = await finance.create(
      environment: env,
      direction: direction,
      amountMinor: minor,
      currency: currency,
      day: day(daysAgo),
      category: category,
      note: note,
    );
    await finance.softDelete(id);
    await db.customUpdate(
      'UPDATE money_transactions SET deleted_at = ? WHERE id = ?',
      variables: [
        Variable.withDateTime(now.subtract(ago)),
        Variable.withString(id),
      ],
    );
  }

  await entry(
    'Groceries',
    4250,
    const Duration(minutes: 15),
    note: 'Weekly shop',
    daysAgo: 1,
  );
  await entry(
    'Client invoice',
    240000,
    const Duration(hours: 5),
    currency: 'EUR',
    direction: MoneyDirection.income,
    env: LifeEnvironment.work,
    daysAgo: 12,
  );
  await entry(
    'Office chair',
    18999,
    const Duration(days: 2),
    env: LifeEnvironment.work,
    note: 'For the home office',
  );
  await entry(
    'Train tickets',
    15600,
    const Duration(days: 4),
    currency: 'JPY',
    daysAgo: 40,
  );
  await entry(
    'Household and garden supplies for the whole spring season',
    1234567,
    const Duration(days: 8),
    note:
        'Paint, two planters, the new hose reel and the seeds for the '
        'vegetable beds, bought in one go at the garden centre',
    daysAgo: 20,
  );
  final n = await notes.create(
    environment: LifeEnvironment.work,
    title: 'Homepage ideas',
  );
  await notes.softDelete(n);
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

  /// Pumps the app on a fresh database seeded by [seed], runs [body] and
  /// writes frames named archive_<name>_<suffix>.png.
  void frames(
    String name,
    Size size, {
    AppThemeMode theme = AppThemeMode.dark,
    Future<void> Function(AppDatabase db)? seed,
    List<Override> overrides = const [],
    required Future<void> Function(
      WidgetTester tester,
      AppDatabase db,
      Future<void> Function(String) shot,
      Future<void> Function() settle,
    )
    body,
  }) {
    testWidgets('archive $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      await tester.runAsync(() => (seed ?? _seed)(db));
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
                AppSettings(userName: 'Alex Doe', themeMode: theme),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              ...overrides,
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
            p.join(outDir, 'archive_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/archive');
      await settle();
      await body(tester, db, shot, settle);
    });
  }

  ScaffoldMessengerState messenger(WidgetTester tester) =>
      ScaffoldMessenger.of(tester.element(find.byType(AppShell)));
  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));
  Finder visibleRestore() => find.text('Restore').hitTestable();

  const sizes = [('1600', Size(1600, 1000)), ('min_1100', Size(1100, 700))];

  for (final (theme, mode) in [
    ('dark', AppThemeMode.dark),
    ('light', AppThemeMode.light),
  ]) {
    for (final (label, size) in sizes) {
      final name = '${theme}_$label';
      frames(
        name,
        size,
        theme: mode,
        body: (tester, db, shot, settle) async {
          await shot('page');
          // The keyboard on the first row (Tab).
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await shot('focused');
          // Restored, with Undo (the toast sits below the last row).
          await tester.tap(visibleRestore().at(1));
          await shot('restored');
          messenger(tester).clearSnackBars();
          await settle();
          if (mode == AppThemeMode.light) return;
          // The link to the project that's deleted too.
          await tester.tap(find.text('project deleted too').first);
          await shot('parent');
          // A reminder whose task is deleted too.
          final list = tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const Key('archive-list')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.ensureVisible(find.text('task deleted too').first);
          await shot('task_link');
          // Already restored elsewhere: the click says so.
          final first = find.text('Restore').hitTestable().first;
          final key =
              (tester
                          .widget<OutlinedButton>(
                            find.ancestor(
                              of: first,
                              matching: find.byType(OutlinedButton),
                            ),
                          )
                          .key!
                      as ValueKey<String>)
                  .value
                  .replaceFirst('archive-restore-', '');
          final (kind, id) = (key.split(':').first, key.split(':').last);
          await tester.runAsync(
            () => db.customUpdate(
              'UPDATE ${kind}s SET deleted_at = NULL WHERE id = ?',
              variables: [Variable.withString(id)],
            ),
          );
          await tester.tap(first);
          await shot('already_gone');
          messenger(tester).clearSnackBars();
          await settle();
          // Only the Personal side; a note's link to its task there.
          list.position.jumpTo(0);
          container(tester)
              .read(environmentFilterProvider.notifier)
              .set(EnvironmentFilter.personal);
          await shot('personal');
          await tester.tap(find.text('task deleted too').first);
          await shot('personal_link');
          messenger(tester).clearSnackBars();
          await settle();
          // Nothing left.
          for (final env in [
            EnvironmentFilter.personal,
            EnvironmentFilter.all,
          ]) {
            container(tester).read(environmentFilterProvider.notifier).set(env);
            await settle();
            for (
              var i = 0;
              i < 30 && visibleRestore().evaluate().isNotEmpty;
              i++
            ) {
              await tester.tap(visibleRestore().first);
              await settle();
              messenger(tester).clearSnackBars();
              await settle();
            }
          }
          await shot('empty');
        },
      );
    }
  }

  // The sidebar at the smallest window: Archive scrolled into view (the
  // list's end, a fade at the top), then Overview (its top, a fade at the
  // bottom).
  for (final (theme, mode) in [
    ('dark', AppThemeMode.dark),
    ('light', AppThemeMode.light),
  ]) {
    frames(
      'sidebar_${theme}_min_1100',
      const Size(1100, 700),
      theme: mode,
      body: (tester, db, shot, settle) async {
        await shot('end');
        GoRouter.of(tester.element(find.byType(AppShell))).go('/overview');
        // The list scrolls up, then the top fade goes: let both finish.
        await settle();
        await shot('top');
      },
    );
  }

  // Sixty deleted tasks, scrolled to the end.
  for (final (label, size) in sizes) {
    frames(
      'dark_${label}_sixty',
      size,
      seed: (db) async {
        final tasks = TaskRepository(db, ActivityRepository(db));
        for (var i = 1; i <= 60; i++) {
          final id = await tasks.create(
            title: 'Follow up on order #${1000 + i}',
            environment: i.isEven
                ? LifeEnvironment.work
                : LifeEnvironment.personal,
          );
          await tasks.softDelete([id]);
        }
      },
      body: (tester, db, shot, settle) async {
        final list = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('archive-list')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        list.position.jumpTo(list.position.maxScrollExtent);
        await shot('end');
      },
    );

    // Loading, then an error with Try again.
    final never = StreamController<List<Task>>.broadcast();
    tearDownAll(never.close);
    frames(
      'dark_${label}_loading',
      size,
      overrides: [deletedTasksProvider.overrideWith((ref) => never.stream)],
      body: (tester, db, shot, settle) async {
        await shot('spinner');
        never.addError(
          StateError('the database file is locked by another program'),
        );
        await shot('error');
      },
    );
  }

  // The Delete forever button on the row titled [title].
  Finder purgeButton(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(ArchiveRow)),
    matching: find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('archive-purge-'),
    ),
  );
  const invoice = 'Send the March invoice to the three suppliers';

  /// Presses Tab until the keyboard is on [target] (a button).
  Future<void> tabTo(WidgetTester tester, Finder target) async {
    final want = target.evaluate().single;
    bool there() {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        found = e == want;
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 40 && !there(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
  }

  // Delete forever: what it asks for a task and a project, and the toast.
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
  ]) {
    frames(
      'purge_$name',
      size,
      theme: mode,
      seed: _seedPurge,
      body: (tester, db, shot, settle) async {
        await shot('page');
        await tester.tap(purgeButton(invoice));
        await shot('task_confirm');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settle();
        await tester.tap(purgeButton('Website relaunch'));
        await shot('project_confirm');
        await tester.tap(find.byKey(const Key('archive-purge-confirm')));
        await shot('deleted');
      },
    );
  }

  const min = Size(1100, 700);

  // A title of 80+ characters: the question wraps in a capped dialog.
  frames(
    'purge_dark_min_1100_long',
    min,
    seed: (db) async {
      final tasks = TaskRepository(db, ActivityRepository(db));
      final id = await tasks.create(
        title:
            'Collect the signed contracts from the three suppliers and check '
            'the delivery terms against the quote before the review',
        environment: LifeEnvironment.work,
      );
      await tasks.addSubtask(id, 'Call the suppliers');
      await tasks.softDelete([id]);
    },
    body: (tester, db, shot, settle) async {
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('archive-purge-'),
        ),
      );
      await shot('confirm');
    },
  );

  // Large text: Delete forever narrows to its icon; the keyboard on it.
  frames(
    'purge_dark_min_1100_large_text',
    min,
    seed: _seedPurge,
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      await shot('page');
      await tabTo(tester, purgeButton('Pick a font'));
      await shot('focus_delete');
    },
  );

  // From the keyboard: the focus ring on a row's Delete forever, then the
  // question opened with Delete, Cancel holding the keyboard.
  frames(
    'purge_dark_1600_keys',
    const Size(1600, 1000),
    seed: _seedPurge,
    body: (tester, db, shot, settle) async {
      await tabTo(tester, purgeButton(invoice));
      await shot('focus_delete');
      // Back on the row: Delete asks.
      await tester.tap(find.text(invoice));
      await settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await shot('focus_cancel');
    },
  );

  // Attached files that can't be removed (open in another app): the
  // toast says where they are and what to do.
  final store = Directory(p.join('build', 'review_attachments'));
  frames(
    'purge_dark_1600_files_left',
    const Size(1600, 1000),
    seed: _seedPurge,
    overrides: [
      archivePurgeRepositoryProvider.overrideWith(
        (ref) => ArchivePurgeRepository(
          ref.watch(databaseProvider),
          AttachmentRepository(
            ref.watch(databaseProvider),
            () async => store,
            deleteFolder: (d) async =>
                throw FileSystemException('in use', d.path),
          ),
        ),
      ),
    ],
    body: (tester, db, shot, settle) async {
      await tester.runAsync(() async {
        for (final f in ['a1', 'a2']) {
          Directory(p.join(store.path, f)).createSync(recursive: true);
        }
      });
      await tester.tap(purgeButton(invoice));
      await settle();
      await tester.tap(find.byKey(const Key('archive-purge-confirm')));
      await shot('toast');
    },
  );

  // Empty: the button, the question with its totals in All and in the Work
  // view, ticked, the toast and the empty page afterwards.
  final emptyButton = find.byKey(const Key('archive-empty-button'));
  final understood = find.byKey(const Key('archive-empty-understood'));
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    frames(
      'empty_$name',
      size,
      theme: mode,
      body: (tester, db, shot, settle) async {
        await tabTo(tester, emptyButton);
        await shot('button_focused');
        await tester.tap(emptyButton);
        await shot('confirm_all');
        await tester.tap(find.byKey(const Key('archive-empty-cancel')));
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
        await settle();
        await tester.tap(emptyButton);
        await settle();
        await tester.tap(understood);
        await shot('confirm_work_ticked');
        await tester.tap(find.byKey(const Key('archive-empty-confirm')));
        await shot('done');
        messenger(tester).clearSnackBars();
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.all);
        await settle();
        await tester.tap(emptyButton);
        await settle();
        await tester.tap(understood);
        await settle();
        await tester.tap(find.byKey(const Key('archive-empty-confirm')));
        await settle();
        messenger(tester).clearSnackBars();
        await shot('empty_page');
      },
    );
  }

  // Large text at the smallest window: the question still fits.
  frames(
    'empty_dark_min_1100_large_text',
    min,
    seed: (db) async {
      await _seed(db);
      await _seedPurge(db);
    },
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      await shot('page');
      await tester.tap(emptyButton);
      await shot('confirm');
      // Scrolled to the end, ticked.
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('archive-empty-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await settle();
      await tester.tap(understood);
      await shot('confirm_bottom_ticked');
    },
  );

  // The Personal view's question.
  frames(
    'empty_dark_1600_personal',
    const Size(1600, 1000),
    body: (tester, db, shot, settle) async {
      container(tester)
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.personal);
      await settle();
      await tester.tap(emptyButton);
      await shot('confirm');
    },
  );

  // Counting (or deleting): the button says it's working.
  final never = Completer<void>();
  tearDownAll(() {
    if (!never.isCompleted) never.complete();
  });
  frames(
    'empty_dark_1600_busy',
    const Size(1600, 1000),
    overrides: [
      archivePurgeRepositoryProvider.overrideWith(
        (ref) => _SlowCount(
          ref.watch(databaseProvider),
          AttachmentRepository(ref.watch(databaseProvider), () async => store),
          never.future,
        ),
      ),
    ],
    body: (tester, db, shot, settle) async {
      await tester.tap(emptyButton);
      await tester.pump();
      await shot('emptying');
    },
  );

  // Something restored while the question was open: nothing deleted.
  frames(
    'empty_dark_1600_changed',
    const Size(1600, 1000),
    body: (tester, db, shot, settle) async {
      await tester.tap(emptyButton);
      await settle();
      await tester.runAsync(
        () => db.customUpdate(
          'UPDATE tasks SET deleted_at = NULL WHERE id = '
          '(SELECT id FROM tasks WHERE deleted_at IS NOT NULL LIMIT 1)',
        ),
      );
      await tester.tap(understood);
      await settle();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await shot('toast');
    },
  );

  // Attached files that can't be removed: emptied anyway, says where.
  frames(
    'empty_dark_1600_files_left',
    const Size(1600, 1000),
    seed: _seedPurge,
    overrides: [
      archivePurgeRepositoryProvider.overrideWith(
        (ref) => ArchivePurgeRepository(
          ref.watch(databaseProvider),
          AttachmentRepository(
            ref.watch(databaseProvider),
            () async => store,
            deleteFolder: (d) async =>
                throw FileSystemException('in use', d.path),
          ),
        ),
      ),
    ],
    body: (tester, db, shot, settle) async {
      await tester.runAsync(() async {
        for (final f in ['a1', 'a2']) {
          Directory(p.join(store.path, f)).createSync(recursive: true);
        }
      });
      await tester.tap(emptyButton);
      await settle();
      await tester.tap(understood);
      await settle();
      await tester.tap(find.byKey(const Key('archive-empty-confirm')));
      await shot('toast');
    },
  );

  // Deleted habits: the group, Restore of one that was archived first,
  // Delete forever with its logged days, and Empty's totals.
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
  ]) {
    frames(
      'habits_$name',
      size,
      theme: mode,
      seed: _seedHabits,
      body: (tester, db, shot, settle) async {
        await shot('page');
        await tester.tap(purgeButton('Read 20 pages'));
        await shot('purge_confirm');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settle();
        await tester.tap(emptyButton);
        await shot('empty_confirm');
        await tester.tap(find.byKey(const Key('archive-empty-cancel')));
        await settle();
        final restore = find.descendant(
          of: find.ancestor(
            of: find.text('Morning stretch'),
            matching: find.byType(ArchiveRow),
          ),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'archive-restore-',
                ),
          ),
        );
        await tester.tap(restore);
        await shot('restored_archived');
      },
    );
  }

  // Large text at the smallest window.
  frames(
    'habits_dark_min_1100_large_text',
    min,
    seed: _seedHabits,
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      await shot('page');
    },
  );

  // Nothing deleted: the empty page names what the Archive holds.
  frames(
    'habits_dark_1600_nothing',
    const Size(1600, 1000),
    seed: (db) async {},
    body: (tester, db, shot, settle) async {
      await shot('empty_page');
    },
  );

  // Archived tasks: their own group, Unarchive from the keyboard, the
  // toast, and Empty leaving them.
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
  ]) {
    frames(
      'archived_tasks_$name',
      size,
      theme: mode,
      seed: _seedArchivedTasks,
      body: (tester, db, shot, settle) async {
        await shot('page');
        final unarchive = find.descendant(
          of: find.ancestor(
            of: find.text('Ask the printer for a quote'),
            matching: find.byType(ArchiveRow),
          ),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'archive-restore-',
                ),
          ),
        );
        await tabTo(tester, unarchive);
        await shot('focus_unarchive');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await shot('unarchived');
        messenger(tester).clearSnackBars();
        await settle();
        await tester.tap(emptyButton);
        await shot('empty_confirm');
      },
    );
  }

  // Only archived tasks: nothing deleted, so no Empty button.
  frames(
    'archived_tasks_dark_1600_only',
    const Size(1600, 1000),
    seed: (db) async {
      final tasks = TaskRepository(db, ActivityRepository(db));
      for (final title in ['Pick a font', 'Ask the printer for a quote']) {
        final id = await tasks.create(
          title: title,
          environment: LifeEnvironment.work,
        );
        await tasks.archive([id]);
      }
    },
    body: (tester, db, shot, settle) async {
      await shot('page');
    },
  );

  frames(
    'archived_tasks_dark_min_1100_large_text',
    min,
    seed: _seedArchivedTasks,
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      final link = find.text('project deleted too');
      await tester.ensureVisible(link);
      await shot('link');
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('archive-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await shot('end');
    },
  );

  // Deleted Inbox items: the group, Delete forever, Empty, Restore.
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
  ]) {
    frames(
      'inbox_$name',
      size,
      theme: mode,
      seed: _seedInbox,
      body: (tester, db, shot, settle) async {
        await shot('page');
        await tester.tap(purgeButton('Call the plumber about the kitchen tap'));
        await shot('purge_confirm');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
        await settle();
        await shot('work_view');
        await tester.tap(emptyButton);
        await shot('empty_work_confirm');
        await tester.tap(find.byKey(const Key('archive-empty-cancel')));
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.all);
        await settle();
        final restore = find.descendant(
          of: find.ancestor(
            of: find.text('Buy stamps'),
            matching: find.byType(ArchiveRow),
          ),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'archive-restore-',
                ),
          ),
        );
        await tester.tap(restore);
        await shot('restored');
      },
    );
  }

  // Deleted Finance entries: the group, the keyboard on a row, Delete
  // forever, the Work view and its Empty, Restore with its toast.
  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
  ]) {
    frames(
      'finance_$name',
      size,
      theme: mode,
      seed: _seedFinance,
      body: (tester, db, shot, settle) async {
        await shot('page');
        await tester.tap(find.text('Groceries'));
        await shot('focused');
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await shot('purge_confirm');
        await tester.tap(find.byKey(const Key('archive-purge-cancel')));
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
        await settle();
        await shot('work_view');
        await tester.tap(emptyButton);
        await shot('empty_work_confirm');
        await tester.tap(find.byKey(const Key('archive-empty-cancel')));
        await settle();
        container(
          tester,
        ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.all);
        await settle();
        final restore = find.descendant(
          of: find.ancestor(
            of: find.text('Train tickets'),
            matching: find.byType(ArchiveRow),
          ),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'archive-restore-',
                ),
          ),
        );
        await tester.tap(restore);
        await shot('restored');
      },
    );
  }

  frames(
    'finance_dark_min_1100_large_text',
    min,
    seed: _seedFinance,
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      await shot('page');
      const long = 'Household and garden supplies for the whole spring season';
      await tester.scrollUntilVisible(
        find.text(long),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('archive-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await shot('long_row');
      await tester.tap(purgeButton(long));
      await shot('purge_confirm');
    },
  );

  // The Personal view's Empty: its own items and those with no side.
  for (final (label, size) in sizes) {
    frames(
      'inbox_dark_${label}_personal',
      size,
      seed: _seedInbox,
      body: (tester, db, shot, settle) async {
        container(tester)
            .read(environmentFilterProvider.notifier)
            .set(EnvironmentFilter.personal);
        await settle();
        await shot('page');
        await tester.tap(emptyButton);
        await shot('empty_confirm');
        await tester.tap(understood);
        await settle();
        await tester.tap(find.byKey(const Key('archive-empty-confirm')));
        await shot('emptied');
      },
    );
  }

  // Every group at once, in order: a tall render.
  frames(
    'all_groups_dark_1600_tall',
    const Size(1600, 3400),
    seed: (db) async {
      await _seed(db);
      await _seedHabits(db);
      await _seedInbox(db);
      await _seedArchivedTasks(db);
    },
    body: (tester, db, shot, settle) async {
      await shot('page');
    },
  );

  frames(
    'inbox_dark_min_1100_large_text',
    min,
    seed: _seedInbox,
    body: (tester, db, shot, settle) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle();
      await shot('page');
    },
  );

  // A repeating event with a date left out: the whole series goes; an
  // occurrence changed on its own stays.
  for (final (label, size) in sizes) {
    frames(
      'purge_dark_${label}_event',
      size,
      seed: (db) async {
        final activity = ActivityRepository(db);
        final events = EventRepository(
          db,
          activity,
          reminders: ReminderRepository(db, activity),
        );
        final now = DateTime.now();
        final start = DateTime(now.year, now.month, now.day + 1, 9);
        final id = await events.create(
          title: 'Team stand-up',
          environment: LifeEnvironment.work,
          startAt: start,
          endAt: start.add(const Duration(minutes: 15)),
          recurrence: RecurrenceRule.daily,
          reminderMinutesBefore: 10,
        );
        await events.skipOccurrence(id, start.add(const Duration(days: 2)));
        await events.softDelete(id);
      },
      body: (tester, db, shot, settle) async {
        await tester.tap(purgeButton('Team stand-up'));
        await shot('confirm');
      },
    );
  }
}

/// Counting that waits for [until]: the busy state, held still.
class _SlowCount extends ArchivePurgeRepository {
  _SlowCount(super.db, super.attachments, this.until);

  final Future<void> until;

  @override
  Future<EmptyImpact> emptyImpactOf({LifeEnvironment? env}) async {
    await until;
    return super.emptyImpactOf(env: env);
  }
}
