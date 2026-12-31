// Renders the Calendar from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/calendar_screens_test.dart
// Output: build/review_frames/calendar_*.png
//
// Uses an in-memory database with made-up events, tasks and reminders: no
// personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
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
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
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

/// A believable month around today.
Future<DateTime> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final events = EventRepository(db, activity);
  final reminders = ReminderRepository(db, activity);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final m = DateTime(today.year, today.month);
  DateTime on(int day, [int h = 0, int min = 0]) =>
      DateTime(m.year, m.month, day, h, min);

  Future<void> event(
    String title,
    DateTime start,
    DateTime end, {
    LifeEnvironment env = LifeEnvironment.work,
    bool allDay = false,
    int? color,
    RecurrenceRule? recurrence,
  }) => events
      .create(
        title: title,
        environment: env,
        startAt: start,
        endAt: end,
        allDay: allDay,
        color: color,
        recurrence: recurrence,
      )
      .then((_) {});

  await event(
    'Team standup',
    on(1, 9, 30),
    on(1, 9, 45),
    recurrence: const RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: [1, 3, 5],
    ),
  );
  await event('Design review', on(8, 14), on(8, 15), color: 0xFF14B8A6);
  await event('Acme offsite', on(16), on(18), allDay: true, color: 0xFFF59E0B);
  await event('Dentist', on(11, 16), on(11, 17), env: LifeEnvironment.personal);
  await event(
    'Weekend trip',
    on(19, 10),
    on(21, 18),
    env: LifeEnvironment.personal,
  );
  await event(
    'Gym',
    on(2, 18, 30),
    on(2, 19, 30),
    env: LifeEnvironment.personal,
    recurrence: const RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: [2, 4],
    ),
  );
  for (final (title, day, env, timed) in [
    ('Send invoice', 5, LifeEnvironment.work, false),
    ('Ship release 1.2', 10, LifeEnvironment.work, true),
    ('Renew car insurance', 14, LifeEnvironment.personal, false),
    ('Quarterly report', 24, LifeEnvironment.work, false),
    ('Pay rent', 1, LifeEnvironment.personal, false),
  ]) {
    await tasks.create(
      title: title,
      environment: env,
      dueAt: timed ? on(day, 17) : on(day),
      hasDueTime: timed,
    );
  }
  final done = await tasks.create(
    title: 'Book flights',
    environment: LifeEnvironment.personal,
    dueAt: on(3),
  );
  await tasks.setStatus(done, TaskStatus.completed);
  // Around the busy day: overlapping events for the week and day views.
  await event('Sprint planning', on(22, 10), on(22, 11, 30), color: 0xFF14B8A6);
  await event('1:1 with Maya', on(22, 10, 30), on(22, 11));
  await event(
    'Lunch with Sam',
    on(22, 12, 30),
    on(22, 13, 30),
    env: LifeEnvironment.personal,
  );
  await event('Client call', on(23, 15), on(23, 15, 45), color: 0xFFF43F5E);
  await event('Workshop', on(24, 13), on(24, 17), color: 0xFFF59E0B);
  // A busy day: "+N more".
  for (var i = 0; i < 6; i++) {
    await tasks.create(
      title: [
        'Fix login bug',
        'Review PRs',
        'Write docs',
        'Call client',
        'Plan sprint',
        'Update roadmap',
      ][i],
      environment: LifeEnvironment.work,
      dueAt: on(22, 9 + i),
      hasDueTime: true,
    );
  }
  // A task with events linked to it (its details list them).
  final planning = (await tasks.fetch(
    const TaskQuery(search: 'Plan sprint'),
  )).single;
  await events.create(
    title: 'Sprint planning prep',
    environment: LifeEnvironment.work,
    startAt: on(21, 15),
    endAt: on(21, 16),
    taskId: planning.id,
  );
  await events.create(
    title: 'Sprint review',
    environment: LifeEnvironment.work,
    startAt: on(29, 11),
    endAt: on(29, 12),
    taskId: planning.id,
  );
  await reminders.create(
    title: 'Water plants',
    environment: LifeEnvironment.personal,
    // Every week on the weekday the month starts on.
    remindAt: on(1, 8),
    recurrence: RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: [on(1).weekday],
    ),
  );
  await reminders.create(
    title: 'Call mum',
    environment: LifeEnvironment.personal,
    remindAt: today.add(const Duration(days: 1, hours: 19)),
  );
  return on(22);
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

  // (name, window, text scale)
  for (final (name, size, scale) in [
    ('dark_1600', const Size(1600, 1000), 1.0),
    ('dark_min_1100', const Size(1100, 700), 1.0),
    // Larger text (an accessibility setting): the month view only.
    ('dark_1600_text1_5x', const Size(1600, 1000), 1.5),
    ('dark_min_1100_text1_5x', const Size(1100, 700), 1.5),
    ('dark_1600_text2x', const Size(1600, 1000), 2.0),
    ('dark_min_1100_text2x', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('calendar $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      final busy = (await tester.runAsync(() => _seed(db)))!;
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
            p.join(outDir, 'calendar_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/calendar');
      await shot('month');
      if (scale != 1) {
        // The busy day's "+N", which lists the whole day.
        final more = find.byKey(ValueKey('calendar-more-${dayKey(busy)}'));
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more);
          await shot('day_list');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle();
        }
        expect(tester.takeException(), isNull);
        return;
      }
      // The editor: a new event, then an existing one.
      await tester.tap(find.byKey(const Key('calendar-new-event')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('event-title')),
        'Lunch with Sam',
      );
      await shot('editor_new');
      // A category and a colour: the offer to colour the whole category.
      await tester.enterText(
        find.byKey(const Key('event-category')),
        'Meeting',
      );
      await tester.tap(find.byKey(const Key('event-color-3')));
      await shot('editor_category');
      await tester.tap(find.text('Cancel'));
      await settle();
      // (a repeating event that fits the cell at any size)
      await tester.tap(find.text('Team standup').first);
      await shot('editor_edit');
      // A repeating event: "only this one, or all of them?"
      await tester.tap(find.byKey(const Key('event-delete')));
      await shot('occurrence_scope');
      await tester.tap(find.text('Cancel').last);
      await settle();
      await tester.tap(find.text('Cancel'));
      await settle();
      // Week and day (on the busy day, so they're full).
      await tester.tap(find.byKey(ValueKey('calendar-open-${dayKey(busy)}')));
      await settle();
      await shot('day');
      // A task's details with its linked events (from the day view).
      await tester.tap(find.text('Plan sprint').first);
      await shot('task_events');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await shot('week');
      // The agenda, from the start of the month.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await shot('agenda');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await settle();
      final more = find.byKey(ValueKey('calendar-more-${dayKey(busy)}'));
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more);
        await shot('day_list');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle();
      }
      // Dragging: the busy week, an event lifted and on its way to the
      // next day, an hour later (the target column lights up).
      await tester.tap(find.byKey(ValueKey('calendar-open-${dayKey(busy)}')));
      await settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settle();
      final block = find.text('Lunch with Sam').first;
      final next = find.byKey(
        ValueKey('calendar-column-${dayKey(busy.addDays(1))}'),
      );
      final gesture = await tester.startGesture(tester.getCenter(block));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(
        Offset(tester.getCenter(next).dx, tester.getCenter(block).dy + 48),
      );
      await shot('drag');
      await gesture.up();
      await settle();
    });
  }
}
