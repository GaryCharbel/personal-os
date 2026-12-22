// Renders the Inbox page, quick capture's "Keep in Inbox" and organising an
// item into a task, note, reminder or event from the REAL
// widget tree to PNGs for visual review (and PR screenshots). Not part of
// the test suite.
// Run:  flutter test tool/review/inbox_screens_test.dart
// Output: build/review_frames/inbox_*.png
//
// Uses an in-memory database with made-up captures: no personal data.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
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
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/inbox/application/inbox.dart';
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

final _now = DateTime(2026, 3, 18, 15, 30);

Future<void> _item(
  AppDatabase db,
  String content,
  Duration ago, {
  InboxKind kind = InboxKind.task,
  LifeEnvironment? env,
}) async {
  final id = await InboxRepository(db).add(content, kind: kind, env: env);
  await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
    InboxItemsCompanion(createdAt: Value(_now.subtract(ago))),
  );
}

/// A believable set of captures, at fixed times before [_now].
Future<void> _seed(AppDatabase db) async {
  await _item(
    db,
    'Ask Sam about the press kit deadline',
    const Duration(minutes: 12),
    env: LifeEnvironment.work,
  );
  await _item(
    db,
    'Idea: a short video walking through the website relaunch, one feature '
    'per scene, ending on the new pricing page. Check with Maya whether the '
    'launch budget covers a voice-over, and whether the beta testers would '
    'agree to be filmed for a few seconds each.',
    const Duration(hours: 3),
    kind: InboxKind.idea,
  );
  await _item(
    db,
    'Remind me to renew the car insurance next month',
    const Duration(hours: 26),
    kind: InboxKind.reminder,
    env: LifeEnvironment.personal,
  );
  await _item(
    db,
    'Lunch with Alex Doe on Thursday at 1pm',
    const Duration(days: 2),
    kind: InboxKind.event,
    env: LifeEnvironment.personal,
  );
  await _item(
    db,
    'Note: the staging password rotates on the 1st',
    const Duration(days: 5),
    kind: InboxKind.note,
    env: LifeEnvironment.work,
  );
  await _item(db, 'Book flights for the conference', const Duration(days: 12));
  for (var i = 1; i <= 6; i++) {
    await _item(
      db,
      'Follow up on the onboarding kit, part $i',
      Duration(days: 20 + i),
      env: LifeEnvironment.work,
    );
  }
}

/// A 4000-character capture (the most an item holds) on top of the rest.
Future<void> _seedLongest(AppDatabase db) async {
  await _seed(db);
  final words = StringBuffer();
  while (words.length < InboxRepository.maxLength) {
    words.write('Notes from the relaunch retro: what went well, what to ');
  }
  await _item(
    db,
    words.toString().substring(0, InboxRepository.maxLength),
    const Duration(minutes: 1),
    kind: InboxKind.note,
  );
}

/// More than 99 waiting, for the "99+" badge.
Future<void> _seedMany(AppDatabase db) async {
  for (var i = 1; i <= 120; i++) {
    await _item(db, 'Quick thought number $i', Duration(minutes: i * 7));
  }
}

/// Adding a task always fails (a full disk, a locked database).
class _FailingTasks extends TaskRepository {
  _FailingTasks(AppDatabase db) : super(db, ActivityRepository(db));

  @override
  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    String description = '',
    String? category,
    String? projectId,
    Priority priority = Priority.none,
    TaskStatus status = TaskStatus.todo,
    DateTime? startDate,
    DateTime? dueAt,
    bool hasDueTime = false,
    int? estimatedMinutes,
    String? notes,
    RecurrenceRule? recurrence,
    DateTime? seriesStart,
    String? myDayDate,
    List<String> tagIds = const [],
  }) async => throw StateError('database is locked');
}

/// Keeping in the Inbox always fails too.
class _FailingInbox extends InboxRepository {
  _FailingInbox(super.db);

  @override
  Future<String> add(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async => throw StateError('disk is full');
}

/// Every item has already left the Inbox when it's organised (organised
/// or deleted elsewhere meanwhile).
class _GoneInbox extends InboxRepository {
  _GoneInbox(super.db);

  @override
  Future<String?> organise(
    String id,
    EntityType type,
    Future<String> Function() create,
  ) async => null;
}

/// The steps of one scenario: [shot] saves a frame, [settle] lets it
/// render, [key] presses a key (with Ctrl).
typedef _Script =
    Future<void> Function(
      WidgetTester tester,
      Future<void> Function(String) shot,
      Future<void> Function() settle,
      Future<void> Function(LogicalKeyboardKey, {bool ctrl}) key,
    );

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

  /// One scenario at [size]: the data goes in before the app starts (a
  /// write from outside while its live queries run would stall the test).
  void scenario(
    String name,
    _Script script, {
    Future<void> Function(AppDatabase)? seed,
    AppThemeMode theme = AppThemeMode.dark,
    List<Override> Function(AppDatabase)? overrides,
    bool desktop = false,
  }) {
    for (final (sizeName, size) in [
      ('1600', const Size(1600, 1000)),
      ('min_1100', const Size(1100, 700)),
    ]) {
      final prefix = '${theme.name}_$sizeName';
      testWidgets('inbox $prefix $name', (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final db = AppDatabase(NativeDatabase.memory());
        final tmp = Directory.systemTemp.createTempSync('pos_review');
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          await tester.pump(Duration.zero);
          await db.close();
          tmp.deleteSync(recursive: true);
        });
        if (seed != null) await tester.runAsync(() => seed(db));
        // As on the desktop (no touch selection handles on text fields):
        // set before the app's theme is made, unset before the test ends.
        if (desktop) {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        }
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final bootstrap = await tester.runAsync(
          () => BootstrapConfig.load(tmp),
        );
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
                nowProvider.overrideWithValue(_now),
                todayProvider.overrideWithValue(DateTime(2026, 3, 18)),
                ...?overrides?.call(db),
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
              p.join(outDir, 'inbox_${prefix}_$suffix.png'),
            ).writeAsBytesSync(png!.buffer.asUint8List());
            image.dispose();
          });
        }

        Future<void> key(LogicalKeyboardKey k, {bool ctrl = false}) async {
          const ctrlKey = LogicalKeyboardKey.controlLeft;
          if (ctrl) await tester.sendKeyDownEvent(ctrlKey);
          await tester.sendKeyEvent(k);
          if (ctrl) await tester.sendKeyUpEvent(ctrlKey);
          await settle();
        }

        await settle();
        GoRouter.of(tester.element(find.byType(AppShell))).go('/inbox');
        await settle();
        try {
          await script(tester, shot, settle, key);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  Future<void> capture(WidgetTester tester, String text) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.enterText(find.byKey(const Key('capture-field')), text);
  }

  Future<void> altEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  }

  for (final theme in [AppThemeMode.dark, AppThemeMode.light]) {
    // Empty, then keeping a capture from the quick capture box.
    scenario('empty', theme: theme, (tester, shot, settle, key) async {
      await shot('empty');
      await capture(
        tester,
        'Remind me to call the venue about the launch party tomorrow at '
        '10am',
      );
      await shot('capture_keep');
      await tester.tap(find.byKey(const Key('capture-keep')));
      await shot('kept_toast');
    });

    // A page full of captures.
    scenario('page', theme: theme, seed: _seed, (
      tester,
      shot,
      settle,
      key,
    ) async {
      await shot('page');
      if (theme == AppThemeMode.light) return;
      // A focused row (Tab), outlined.
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (FocusManager.instance.primaryFocus?.debugLabel?.startsWith(
              'inbox ',
            ) ??
            false) {
          break;
        }
      }
      await shot('row_focused');
      await key(LogicalKeyboardKey.delete);
      await shot('deleted_undo');
      // Adding one by hand: the toast goes when the box opens.
      await tester.tap(find.byKey(const Key('inbox-new')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('inbox-text')),
        'Check whether the old blog URLs still redirect',
      );
      await shot('editor');
      await tester.tap(find.byKey(const Key('inbox-cancel')));
      await shot('discard');
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await settle();
      // The Work view: work items and the ones kept for both.
      await tester.tap(find.text('WORK').first);
      await shot('work_view');
      // The sidebar collapsed: the count on the icon.
      await key(LogicalKeyboardKey.keyB, ctrl: true);
      await shot('sidebar_collapsed');
    });
  }

  /// Gives the row starting with [start] the keyboard, as Tab would: no
  /// pointer, so no touch selection handles or hover tooltips show in the
  /// frames that follow.
  Future<void> pickRow(
    WidgetTester tester,
    Future<void> Function() settle,
    String start,
  ) async {
    FocusNode? row;
    tester.element(find.textContaining(start).first).visitAncestorElements((e) {
      final w = e.widget;
      if (w is Focus && (w.focusNode?.debugLabel ?? '').startsWith('inbox ')) {
        row = w.focusNode;
        return false;
      }
      return true;
    });
    row!.requestFocus();
    await settle();
  }

  /// Lets a dialog's opening (and a row's leaving) run to the end, and
  /// takes away the last toast, so a frame shows only what it's about.
  Future<void> calm(WidgetTester tester, {bool keepToast = false}) async {
    if (!keepToast) {
      ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      ).removeCurrentSnackBar();
    }
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  // Organising: the menu, each kind's editor filled in from the item, and
  // the toast with Undo. The editors read the app clock (frozen here).
  for (final theme in [AppThemeMode.dark, AppThemeMode.light]) {
    scenario('organise', theme: theme, seed: _seed, desktop: true, (
      tester,
      shot,
      settle,
      key,
    ) async {
      final first = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('inbox-organise-'),
      );
      await tester.tap(first.first);
      await calm(tester);
      await shot('organise_menu');
      await key(LogicalKeyboardKey.escape);
      await pickRow(tester, settle, 'Ask Sam about');
      await calm(tester);
      await shot('organise_row_keys');
      await key(LogicalKeyboardKey.keyT);
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'Ask Sam about the press kit deadline tomorrow at 10am #launch !!',
      );
      await calm(tester);
      await shot('organise_task');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await calm(tester, keepToast: true);
      await shot('organised_toast');
      for (final (start, k, name) in [
        ('Idea: a short video', LogicalKeyboardKey.keyN, 'organise_note'),
        ('Lunch with Alex Doe', LogicalKeyboardKey.keyE, 'organise_event'),
        ('Remind me to renew', LogicalKeyboardKey.keyR, 'organise_reminder'),
      ]) {
        await pickRow(tester, settle, start);
        await calm(tester);
        await key(k);
        await calm(tester);
        await shot(name);
        if (k != LogicalKeyboardKey.keyR) {
          await Navigator.of(
            tester.element(find.byType(AlertDialog).last),
          ).maybePop();
          await calm(tester);
        }
      }
      // The reminder made: its toast says when it goes off.
      await tester.tap(find.byKey(const Key('reminder-save')));
      await calm(tester, keepToast: true);
      await shot('organised_reminder_toast');
    });
  }

  // Large text: the rows, the menu and an editor.
  scenario('organise_large_text', seed: _seed, desktop: true, (
    tester,
    shot,
    settle,
    key,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await calm(tester);
    await pickRow(tester, settle, 'Ask Sam about');
    await calm(tester);
    await shot('organise_large_text_rows');
    await key(LogicalKeyboardKey.keyN);
    await calm(tester);
    await shot('organise_large_text_note');
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.keyT);
    await calm(tester);
    await shot('organise_large_text_task');
  });

  // Making it fails: the box says why and stays open; nothing changed.
  scenario(
    'organise_fails',
    seed: _seed,
    desktop: true,
    overrides: (db) => [
      taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
    ],
    (tester, shot, settle, key) async {
      await pickRow(tester, settle, 'Ask Sam about');
      await key(LogicalKeyboardKey.keyT);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await calm(tester);
      await shot('organise_failed');
    },
  );

  // The item left the Inbox meanwhile (organised or deleted elsewhere).
  scenario(
    'organise_gone',
    seed: _seed,
    desktop: true,
    overrides: (db) => [
      inboxRepositoryProvider.overrideWithValue(_GoneInbox(db)),
    ],
    (tester, shot, settle, key) async {
      await pickRow(tester, settle, 'Ask Sam about');
      await key(LogicalKeyboardKey.keyN);
      await tester.tap(find.byKey(const Key('note-save')));
      await calm(tester, keepToast: true);
      await shot('organise_gone');
    },
  );

  // The editor near and past its limit.
  scenario('editor_limit', (tester, shot, settle, key) async {
    await key(LogicalKeyboardKey.keyN);
    await tester.enterText(
      find.byKey(const Key('inbox-text')),
      'Pasted meeting notes ${'and a long list of points ' * 160}',
    );
    await shot('editor_too_long');
  });

  // Kept on the side the view hides: the toast names the side, with Undo.
  scenario('kept_other_side', (tester, shot, settle, key) async {
    await tester.tap(find.text('WORK').first);
    await settle();
    await capture(tester, 'Pick up the dry cleaning #personal');
    await settle();
    await altEnter(tester);
    await shot('kept_other_side_toast');
  });

  // Adding too much in the editor: the reason under the field.
  scenario('editor_error', (tester, shot, settle, key) async {
    await key(LogicalKeyboardKey.keyN);
    await tester.enterText(
      find.byKey(const Key('inbox-text')),
      'Pasted meeting notes ${'and a long list of points ' * 160}',
    );
    await settle();
    await tester.tap(find.byKey(const Key('inbox-save')));
    await shot('editor_error');
  });

  // A 4000-character item.
  scenario('longest', seed: _seedLongest, (tester, shot, settle, key) async {
    await shot('longest_item');
  });

  // The badge past 99, expanded and collapsed.
  scenario('many', seed: _seedMany, (tester, shot, settle, key) async {
    await shot('badge_99_expanded');
    await key(LogicalKeyboardKey.keyB, ctrl: true);
    await shot('badge_99_collapsed');
  });

  // Loading and error.
  scenario(
    'loading',
    overrides: (_) => [
      inboxItemsProvider.overrideWith(
        (ref) => StreamController<List<InboxItem>>().stream,
      ),
    ],
    (tester, shot, settle, key) async => shot('loading'),
  );
  scenario(
    'error',
    overrides: (_) => [
      inboxItemsProvider.overrideWith(
        (ref) => Stream.error(StateError('the database file is locked')),
      ),
    ],
    (tester, shot, settle, key) async => shot('error'),
  );

  // Adding the task fails: it goes to the Inbox, with Open.
  scenario(
    'fallback',
    overrides: (db) => [
      taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
    ],
    (tester, shot, settle, key) async {
      await capture(tester, 'Send the slides to Maya tomorrow');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await shot('fallback_toast');
    },
  );

  // Even the Inbox fails: the box stays open with the text.
  scenario(
    'double_failure',
    overrides: (db) => [
      taskRepositoryProvider.overrideWithValue(_FailingTasks(db)),
      inboxRepositoryProvider.overrideWithValue(_FailingInbox(db)),
    ],
    (tester, shot, settle, key) async {
      await capture(tester, 'Send the slides to Maya tomorrow');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await shot('double_failure');
      await tester.enterText(
        find.byKey(const Key('capture-field')),
        'Send the slides to Maya tomorrow #work',
      );
      await settle();
      await altEnter(tester);
      await shot('double_failure_keep');
    },
  );

  // Too long for a task title: Alt+Enter keeps all of it.
  scenario('capture_long', (tester, shot, settle, key) async {
    await capture(
      tester,
      'Draft the press release ${'with every detail of the relaunch ' * 18}',
    );
    await shot('capture_too_long_for_task');
  });

  // A "note:" line: Add note, and Keep in Inbox beside it.
  scenario('capture_note', (tester, shot, settle, key) async {
    await capture(
      tester,
      'note: Launch party venue needs chairs, a projector and the guest '
      'list at the door #events',
    );
    await shot('capture_note');
  });
}
