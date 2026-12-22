// Renders the Inbox page and quick capture's "Keep in Inbox" from the REAL
// widget tree to PNGs for visual review (and PR screenshots). Not part of
// the test suite.
// Run:  flutter test tool/review/inbox_screens_test.dart
// Output: build/review_frames/inbox_*.png
//
// Uses an in-memory database with made-up captures: no personal data.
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
import 'package:personal_os/data/repositories/inbox_repository.dart';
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

/// A believable set of captures, at fixed times before [now].
Future<void> _seed(AppDatabase db, DateTime now) async {
  final inbox = InboxRepository(db);
  Future<void> item(
    String content,
    Duration ago, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async {
    final id = await inbox.add(content, kind: kind, env: env);
    await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(createdAt: Value(now.subtract(ago))),
    );
  }

  await item(
    'Ask Sam about the press kit deadline',
    const Duration(minutes: 12),
    env: LifeEnvironment.work,
  );
  await item(
    'Idea: a short video walking through the website relaunch, one feature '
    'per scene, ending on the new pricing page. Check with Maya whether the '
    'launch budget covers a voice-over, and whether the beta testers would '
    'agree to be filmed for a few seconds each.',
    const Duration(hours: 3),
    kind: InboxKind.idea,
  );
  await item(
    'Remind me to renew the car insurance next month',
    const Duration(hours: 26),
    kind: InboxKind.reminder,
    env: LifeEnvironment.personal,
  );
  await item(
    'Lunch with Alex Doe on Thursday at 1pm',
    const Duration(days: 2),
    kind: InboxKind.event,
    env: LifeEnvironment.personal,
  );
  await item(
    'Note: the staging password rotates on the 1st',
    const Duration(days: 5),
    kind: InboxKind.note,
    env: LifeEnvironment.work,
  );
  await item('Book flights for the conference', const Duration(days: 12));
  for (var i = 1; i <= 6; i++) {
    await item(
      'Follow up on the onboarding kit, part $i',
      Duration(days: 20 + i),
      env: LifeEnvironment.work,
    );
  }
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

  final now = DateTime(2026, 3, 18, 15, 30);

  for (final (name, size) in [
    ('dark_1600', const Size(1600, 1000)),
    ('dark_min_1100', const Size(1100, 700)),
  ]) {
    // First an empty Inbox (and keeping a capture), then a full one. The
    // data goes in before the app starts: a write from outside while its
    // live queries run would stall the test.
    for (final full in [false, true]) {
      testWidgets('inbox $name ${full ? 'full' : 'empty'}', (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final db = AppDatabase(NativeDatabase.memory());
        final tmp = Directory.systemTemp.createTempSync('pos_review');
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          await tester.pump(Duration.zero);
          await db.close();
          tmp.deleteSync(recursive: true);
        });
        if (full) await tester.runAsync(() => _seed(db, now));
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
                  const AppSettings(userName: 'Alex Doe'),
                ),
                bootstrapConfigProvider.overrideWithValue(bootstrap!),
                appDataDirProvider.overrideWithValue(() async => tmp),
                nowProvider.overrideWithValue(now),
                todayProvider.overrideWithValue(DateTime(2026, 3, 18)),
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
              p.join(outDir, 'inbox_${name}_$suffix.png'),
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
        if (!full) {
          await shot('empty');
          // Quick capture: Alt+Enter / Keep in Inbox.
          await key(LogicalKeyboardKey.space, ctrl: true);
          await tester.enterText(
            find.byKey(const Key('capture-field')),
            'Remind me to call the venue about the launch party tomorrow at '
            '10am',
          );
          await shot('capture_keep');
          await tester.tap(find.byKey(const Key('capture-keep')));
          await shot('kept_toast');
          return;
        }
        // A page full of captures.
        await shot('page');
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
        // Adding one by hand.
        await tester.tap(find.byKey(const Key('inbox-new')));
        await settle();
        await tester.enterText(
          find.byKey(const Key('inbox-text')),
          'Check whether the old blog URLs still redirect',
        );
        await shot('editor');
        await tester.tap(find.byKey(const Key('inbox-cancel')));
        await shot('discard');
        await tester.tap(find.byKey(const Key('inbox-discard-confirm')));
        await settle();
        // The Work view: work items and the ones kept for both.
        await tester.tap(find.text('WORK').first);
        await shot('work_view');
        // The sidebar collapsed: the count on the icon.
        await key(LogicalKeyboardKey.keyB, ctrl: true);
        await shot('sidebar_collapsed');
      });
    }
  }
}
