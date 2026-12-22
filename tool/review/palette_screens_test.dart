// Renders the command palette (Ctrl+K) from the REAL widget tree to PNGs for
// visual review (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/palette_screens_test.dart
// Output: build/review_frames/palette_*.png
//
// Uses an in-memory database with made-up tasks: no personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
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

/// A few tasks, so the page behind the palette isn't empty.
Future<void> _seed(AppDatabase db) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  for (final (title, env) in [
    ('Website relaunch: final copy review', LifeEnvironment.work),
    ('Send the invoice to Alex Doe', LifeEnvironment.work),
    ('Book the dentist', LifeEnvironment.personal),
    ('Plan the team offsite agenda', LifeEnvironment.work),
    ('Renew the gym membership', LifeEnvironment.personal),
  ]) {
    await tasks.create(title: title, environment: env);
  }
}

/// Made-up entries with long names, for the overflow check.
final _longItems = [
  for (var i = 1; i <= 30; i++)
    PaletteItem(
      id: 'long$i',
      kind: PaletteKind.section,
      label:
          'Website relaunch planning board for the spring campaign, '
          'phase $i, with a name far longer than the palette',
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

  for (final (name, size) in [
    ('dark_1600', const Size(1600, 1000)),
    ('dark_min_1100', const Size(1100, 700)),
  ]) {
    for (final long in [false, true]) {
      testWidgets('palette $name${long ? ' long' : ''}', (tester) async {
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
        final bootstrap = await tester.runAsync(
          () => BootstrapConfig.load(tmp),
        );
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ProviderScope(
              overrides: <Override>[
                databaseProvider.overrideWithValue(db),
                initialSettingsProvider.overrideWithValue(
                  const AppSettings(userName: 'Alex Doe'),
                ),
                bootstrapConfigProvider.overrideWithValue(bootstrap!),
                appDataDirProvider.overrideWithValue(() async => tmp),
                if (long) paletteItemsProvider.overrideWithValue(_longItems),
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
          expect(tester.takeException(), isNull);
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

        final field = find.byKey(const Key('palette-field'));
        await settle();
        GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
        await settle();
        if (long) {
          await openPalette();
          await shot('long_names');
          // Up wraps to the last one, scrolled into view.
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await shot('long_last');
          return;
        }
        await shot('top_bar');
        await openPalette();
        await shot('open');
        await tester.enterText(field, 'cal');
        await shot('typed');
        await tester.enterText(field, '');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await shot('moved');
        await tester.enterText(field, 'zebra');
        await shot('no_match');
      });
    }
  }
}
