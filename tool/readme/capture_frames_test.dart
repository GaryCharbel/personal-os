// Renders README screenshots/GIF frames from the REAL app widget tree.
//
// Not part of the test suite (lives outside test/, so CI doesn't run it).
// Run:  flutter test tool/readme/capture_frames_test.dart
// Then: python tool/readme/build_demo.py
//
// Uses an in-memory database and the bundled fonts, so the output contains
// no personal data and never captures anything else on screen.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/readme_frames';
const size = Size(1440, 900);

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Future<void> main() async {
  final flutterRoot = p.dirname(p.dirname(Platform.resolvedExecutable));
  // resolvedExecutable = <flutter>/bin/cache/dart-sdk/bin/dart(.exe) or the
  // flutter_tester; walk up until we find bin/cache/artifacts.
  var root = Directory(flutterRoot);
  while (!Directory(
        p.join(root.path, 'bin', 'cache', 'artifacts'),
      ).existsSync() &&
      root.parent.path != root.path) {
    root = root.parent;
  }
  final iconFont = p.join(
    root.path,
    'bin',
    'cache',
    'artifacts',
    'material_fonts',
    'materialicons-regular.otf',
  );

  setUpAll(() async {
    await _loadFont('Inter', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
        'assets/fonts/Inter-$w.ttf',
    ]);
    await _loadFont('MaterialIcons', [iconFont]);
    Directory(outDir).createSync(recursive: true);
  });

  testWidgets('capture README frames', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final tmp = Directory.systemTemp.createTempSync('pos_readme');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await db.close();
      tmp.deleteSync(recursive: true);
    });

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
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            bootstrapConfigProvider.overrideWithValue(bootstrap!),
            appDataDirProvider.overrideWithValue(() async => tmp),
          ],
          child: const PersonalOsApp(),
        ),
      ),
    );
    // Drift delivers on real timers; the Tasks list spins until it does.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    var frame = 0;
    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await ro.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          p.join(outDir, '${(frame++).toString().padLeft(2, '0')}_$name.png'),
        );
        file.writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
      });
    }

    // Fixed pumps instead of pumpAndSettle: some views show a spinner while
    // reading files, which never "settles" under the test clock.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> tapText(String text) async {
      await tester.tap(find.text(text).first);
      await settle();
    }

    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle();
    }

    // The app opens on Tasks; these frames show Settings (Ctrl+,).
    await ctrl(LogicalKeyboardKey.comma);
    await shot('general_dark');
    await tapText('Appearance');
    await shot('appearance_dark');
    await tapText('Light');
    await shot('appearance_light');
    // Violet accent (second swatch).
    await tester.tap(find.bySemanticsLabel(RegExp('Colour #8B5CF6')).first);
    await settle();
    await shot('appearance_light_violet');
    await tapText('Dark');
    await shot('appearance_dark_violet');
    await tester.tap(find.bySemanticsLabel(RegExp('Colour #4D8DFF')).first);
    await settle();
    await tapText('Data & backups');
    await shot('data_dark');
    await ctrl(LogicalKeyboardKey.keyB);
    await shot('data_collapsed');
    await tapText('Keyboard shortcuts');
    await shot('shortcuts_collapsed');
    await ctrl(LogicalKeyboardKey.keyB);
    await tapText('General');
    await shot('general_dark_end');
  });
}
