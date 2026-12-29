// Renders Settings, About and its licences from the REAL widget tree to PNGs
// for visual review (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/licences_screens_test.dart
// Output: build/review_frames/licences_*.png
//
// Shows the real licence list the build bundles (public texts), on an empty
// in-memory database: no personal data.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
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
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/settings/application/licences.dart';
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

Future<void> main() async {
  var root = Directory(p.dirname(p.dirname(Platform.resolvedExecutable)));
  while (!Directory(
        p.join(root.path, 'bin', 'cache', 'artifacts'),
      ).existsSync() &&
      root.parent.path != root.path) {
    root = root.parent;
  }
  late final List<LicenseEntry> bundled;

  /// What the registry gives in the current test, besides the font's.
  late Stream<LicenseEntry> Function() shown;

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
    LicenseRegistry.addLicense(() => shown());
    registerBundledLicences();
    // Tests don't register the bundled list, so it is read here the way
    // Flutter does in the app.
    final data = await rootBundle.load('NOTICES.Z');
    bundled = [
      for (final block
          in utf8
              .decode(gzip.decode(data.buffer.asUint8List()))
              .split('\n${'-' * 80}\n'))
        if (block.indexOf('\n\n') case final split when split >= 0)
          LicenseEntryWithLineBreaks(
            block.substring(0, split).split('\n'),
            block.substring(split + 2),
          ),
    ];
  });

  void frames(
    String name,
    Size size,
    AppThemeMode theme,
    Stream<LicenseEntry> Function() licences,
    Future<void> Function(
      WidgetTester tester,
      Future<void> Function(String) shot,
      Future<void> Function() open,
    )
    body,
  ) {
    testWidgets('licences $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      shown = licences;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
            p.join(outDir, 'licences_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/settings');
      await settle();
      await tester.tap(find.text('About'));
      await settle();
      await body(tester, shot, () async {
        await tester.tap(find.byKey(const Key('about-licences')));
        await settle();
      });
    });
  }

  final field = find.byKey(const Key('licences-search'));

  for (final (theme, mode) in [
    ('dark', AppThemeMode.dark),
    ('light', AppThemeMode.light),
  ]) {
    for (final (label, size) in const [
      ('1600', Size(1600, 1000)),
      ('min_1100', Size(1100, 700)),
    ]) {
      final name = '${theme}_$label';
      frames(name, size, mode, () => Stream.fromIterable(bundled), (
        tester,
        shot,
        open,
      ) async {
        await shot('about');
        await open();
        await shot('open');
        // A package with hundreds of licences, chosen and read by keyboard.
        await tester.enterText(field, 'icu');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await shot('many');
        await tester.enterText(field, 'inter font');
        await shot('inter');
        await tester.enterText(field, 'material icons');
        await tester.pump();
        // A click in the text: it has the keyboard, and shows it.
        await tester.tapAt(
          tester.getCenter(find.byKey(const Key('licences-text'))),
          kind: ui.PointerDeviceKind.mouse,
        );
        await shot('icons_text_focused');
        await tester.enterText(field, 'zebra');
        await shot('no_match');
        await tester.enterText(field, '');
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        }
        await shot('arrows');
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await shot('large_text');
        // The Settings page behind doesn't fit text this large yet.
        tester.takeException();
      });

      final never = StreamController<LicenseEntry>();
      tearDownAll(never.close);
      frames('${name}_loading', size, mode, () => never.stream, (
        tester,
        shot,
        open,
      ) async {
        await open();
        await shot('spinner');
        never.addError(StateError('unreadable'));
        await shot('error');
      });
    }
  }
}
