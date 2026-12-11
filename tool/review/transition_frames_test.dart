// Renders page-transition frames (Tasks -> Settings -> Tasks) from the real
// widget tree, to inspect the animation. Not part of the test suite.
// Run: flutter test tool/review/transition_frames_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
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
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames/transition';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await l.load();
}

void main() {
  testWidgets('transition frames', (tester) async {
    var root = Directory(p.dirname(p.dirname(Platform.resolvedExecutable)));
    while (!Directory(
          p.join(root.path, 'bin', 'cache', 'artifacts'),
        ).existsSync() &&
        root.parent.path != root.path) {
      root = root.parent;
    }
    await tester.runAsync(() async {
      await _font('Inter', [
        for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
          'assets/fonts/Inter-$w.ttf',
      ]);
      await _font('MaterialIcons', [
        p.join(
          root.path,
          'bin',
          'cache',
          'artifacts',
          'material_fonts',
          'materialicons-regular.otf',
        ),
      ]);
    });
    Directory(outDir).createSync(recursive: true);
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final tmp = Directory.systemTemp.createTempSync('pos_trans');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await db.close();
      tmp.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      final repo = TaskRepository(db, ActivityRepository(db));
      for (var i = 0; i < 6; i++) {
        await repo.create(
          title: 'Task number $i',
          environment: LifeEnvironment.work,
          dueAt: DateTime.now().add(Duration(days: i)),
        );
      }
    });
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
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
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    var n = 0;
    Future<void> shot(String tag) async {
      await tester.runAsync(() async {
        final ro =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await ro.toImage(pixelRatio: 0.5);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(outDir, '${(n++).toString().padLeft(2, '0')}_$tag.png'),
        ).writeAsBytesSync(png!.buffer.asUint8List());
        img.dispose();
      });
    }

    Future<void> go(LogicalKeyboardKey k, String tag) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await shot('${tag}_${i * 40}ms');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
    }

    await shot('start');
    await go(LogicalKeyboardKey.comma, 'to_settings');
    await go(LogicalKeyboardKey.digit1, 'to_tasks');
  });
}
