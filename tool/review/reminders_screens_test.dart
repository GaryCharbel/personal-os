// Renders the Reminders page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/reminders_screens_test.dart
// Output: build/review_frames/reminders_*.png
//
// Uses an in-memory database with made-up tasks and reminders: no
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

/// A believable set of reminders around now.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final reminders = ReminderRepository(db, activity);
  final events = EventRepository(db, activity, reminders: reminders);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime at(int days, int h, [int m = 0]) =>
      today.add(Duration(days: days, hours: h, minutes: m));

  Future<String> add(
    String title,
    DateTime when, {
    LifeEnvironment env = LifeEnvironment.personal,
    RecurrenceRule? recurrence,
    String? taskId,
    String notes = '',
  }) => reminders.create(
    title: title,
    environment: env,
    remindAt: when,
    recurrence: recurrence,
    taskId: taskId,
    notes: notes,
  );

  await add(
    'Call the bank about the card',
    now.subtract(const Duration(hours: 2)),
  );
  await add(
    'Send the weekly update',
    now.subtract(const Duration(minutes: 20)),
    env: LifeEnvironment.work,
  );
  final zz = await add(
    'Take the bins out',
    now.subtract(const Duration(hours: 1)),
  );
  await reminders.snooze(zz, SnoozeOption.hour1);
  await add(
    'Water plants',
    at(1, 8),
    recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
  );
  final passport = await tasks.create(
    title: 'Renew passport',
    environment: LifeEnvironment.personal,
  );
  await add('Renew passport', at(3, 9), taskId: passport);
  await add(
    'Prepare the client demo',
    at(0, 23, 30).isAfter(now) ? at(0, 23, 30) : at(1, 16),
    env: LifeEnvironment.work,
    notes: 'Laptop charged, slides on USB',
  );
  await events.create(
    title: 'Dentist',
    environment: LifeEnvironment.personal,
    startAt: at(5, 16),
    endAt: at(5, 17),
    reminderMinutesBefore: 60,
  );
  final done = await add('Book flights', now.subtract(const Duration(days: 2)));
  await reminders.complete(done);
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

  for (final (name, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    // The amber attention card's count on its tint.
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('reminders $name', (tester) async {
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
                AppSettings(userName: 'Alex Doe', themeMode: theme),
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
            p.join(outDir, 'reminders_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/reminders');
      await shot('page');
      // The snooze choices.
      await tester.tap(find.byTooltip('Snooze').first);
      await shot('snooze');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      // Done, with Undo.
      await tester.tap(find.text('Done').first);
      await shot('done_undo');
      // A new reminder, then changing one.
      await tester.tap(find.byKey(const Key('reminders-new')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('reminder-title')),
        'Call Sam about Friday',
      );
      await shot('editor_new');
      await tester.tap(find.text('Cancel'));
      await settle();
      await tester.tap(find.text('Water plants'));
      await shot('editor_edit');
      // What can't be saved says why.
      await tester.enterText(find.byKey(const Key('reminder-title')), '');
      await tester.tap(find.byKey(const Key('reminder-save')));
      await shot('editor_problem');
    });
  }
}
