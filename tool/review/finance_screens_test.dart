// Renders the Finance page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/finance_screens_test.dart
// Output: build/review_frames/finance_*.png
//
// Uses an in-memory database with made-up transactions (generic categories,
// round amounts): no personal data.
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
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames';

/// A fixed day, so the frames are the same whenever they're made.
final today = DateTime(2026, 3, 15);

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

/// A believable month on both sides, mostly in dollars, some in euros.
Future<void> _seed(AppDatabase db) async {
  final finance = FinanceRepository(db);
  Future<void> add(
    int day,
    int amountMinor,
    String category, {
    MoneyDirection direction = MoneyDirection.expense,
    LifeEnvironment env = LifeEnvironment.personal,
    String currency = 'USD',
    String note = '',
    int month = 3,
  }) => finance.create(
    environment: env,
    direction: direction,
    amountMinor: amountMinor,
    currency: currency,
    day:
        '2026-${month.toString().padLeft(2, '0')}-'
        '${day.toString().padLeft(2, '0')}',
    category: category,
    note: note,
  );

  await add(1, 400000, 'Salary', direction: MoneyDirection.income);
  await add(1, 120000, 'Rent', note: 'March rent');
  await add(3, 6000, 'Internet');
  await add(
    5,
    150000,
    'Consulting',
    direction: MoneyDirection.income,
    env: LifeEnvironment.work,
    note: 'Website relaunch, first part',
  );
  await add(6, 8500, 'Groceries');
  await add(9, 12000, 'Office supplies', env: LifeEnvironment.work);
  await add(10, 24000, 'Travel', currency: 'EUR', note: 'Train tickets');
  await add(12, 3000, 'Software', env: LifeEnvironment.work);
  await add(14, 500, 'Coffee');
  await add(14, 9000, 'Groceries', note: 'Weekly shop');
  await add(15, 5000, 'Dinner out', currency: 'EUR');
  await add(15, 2000, 'Books');
  // A long one, to see that it fits.
  await add(
    15,
    123456789,
    'Home and garden upkeep, a yearly service contract for all',
    note: 'Paid in one go for the whole year, covering every visit and part',
  );
  await add(20, 9000, 'Groceries', month: 2);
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
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('finance $name', (tester) async {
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
              todayProvider.overrideWithValue(today),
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
        expect(tester.takeException(), isNull, reason: suffix);
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'finance_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await settle();
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/finance');
      await shot('page');
      // Only the work side.
      await tester.tap(find.text('WORK').first);
      await shot('work');
      await tester.tap(find.text('ALL').first);
      await settle();
      // A new one, viewing both sides: it asks which.
      await key(LogicalKeyboardKey.keyN);
      await tester.enterText(find.byKey(const Key('finance-amount')), '42.50');
      await tester.enterText(find.byKey(const Key('finance-category')), 'gr');
      await shot('editor_new');
      await tester.tap(find.byKey(const Key('finance-save')));
      await shot('editor_problem');
      await key(LogicalKeyboardKey.escape);
      await shot('editor_discard');
      await tester.tap(find.byKey(const Key('finance-discard-confirm')));
      await settle();
      // Changing one.
      await tester.tap(find.text('Books'));
      await shot('editor_edit');
      await tester.tap(find.byKey(const Key('finance-cancel')));
      await settle();
      // Deleted, with Undo.
      await tester.tap(find.byTooltip('Delete (Delete)').first);
      await shot('delete_undo');
      // Last month, and a month with nothing yet.
      await key(LogicalKeyboardKey.pageUp);
      await shot('previous_month');
      await key(LogicalKeyboardKey.pageDown);
      await key(LogicalKeyboardKey.pageDown);
      await shot('empty_month');
      // The default currency in Settings.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle();
      await tester.ensureVisible(find.byKey(const Key('settings-currency')));
      await shot('settings_currency');
    });
  }
}
