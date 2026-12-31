// Renders the Finance page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/finance_screens_test.dart
// Output: build/review_frames/finance_*.png
//
// Uses an in-memory database with made-up transactions (generic categories,
// round amounts): no personal data.
import 'dart:async';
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
import 'package:personal_os/data/repositories/recurring_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/finance/application/bills.dart';
import 'package:personal_os/features/finance/application/finance.dart';
import 'package:personal_os/features/finance/application/finance_summary.dart';
import 'package:personal_os/features/finance/application/finance_summary_providers.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames';

/// A fixed moment, so every part of the window (the page and the side
/// panel's clock) shows the same day whenever the frames are made.
final now = DateTime(2026, 3, 15, 10, 30);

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
    int year = 2026,
  }) => finance.create(
    environment: env,
    direction: direction,
    amountMinor: amountMinor,
    currency: currency,
    day:
        '$year-${month.toString().padLeft(2, '0')}-'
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
  await add(11, 4500, 'Bookshop', currency: 'GBP', note: 'Gift for a friend');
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
  // The last months of last year, for the summary's trend: a salary and
  // rent each month, the groceries spelt two ways (merged in the summary),
  // a lean December that ends below zero, and steady work on the other
  // side.
  for (final m in [10, 11, 12]) {
    await add(
      1,
      m == 12 ? 150000 : 400000,
      'Salary',
      direction: MoneyDirection.income,
      month: m,
      year: 2025,
    );
    await add(1, 120000, 'Rent', month: m, year: 2025);
    await add(8, 15000 + m * 500, 'Groceries', month: m, year: 2025);
    await add(18, 6000, 'groceries', month: m, year: 2025);
    await add(
      5,
      90000 + m * 4000,
      'Consulting',
      direction: MoneyDirection.income,
      env: LifeEnvironment.work,
      month: m,
      year: 2025,
    );
    await add(
      12,
      8000,
      'Software',
      env: LifeEnvironment.work,
      month: m,
      year: 2025,
    );
  }
  await add(20, 64000, 'Holiday gifts', month: 12, year: 2025);
  await add(22, 31000, 'Travel', currency: 'EUR', month: 12, year: 2025);
  await add(14, 4200, 'Dinner out', currency: 'EUR', month: 11, year: 2025);
  // January: currencies with no decimals and with three.
  await add(8, 450000, 'Hotel', currency: 'JPY', month: 1);
  await add(
    9,
    12500,
    'Car hire',
    currency: 'KWD',
    env: LifeEnvironment.work,
    month: 1,
  );
}

/// Bills on both sides in two currencies: one overdue, one several
/// payments behind, one due today, a weekly one, a subscription, income
/// expected, one later and one paused (generic names, round amounts).
Future<void> _seedBills(AppDatabase db) async {
  final bills = RecurringRepository(db);
  const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
  Future<String> add(
    String name,
    DateTime due,
    int amountMinor, {
    String category = 'Bills',
    LifeEnvironment env = LifeEnvironment.personal,
    MoneyDirection direction = MoneyDirection.expense,
    String currency = 'USD',
    RecurrenceRule rule = monthly,
    bool subscription = false,
  }) => bills.create(
    environment: env,
    direction: direction,
    name: name,
    amountMinor: amountMinor,
    currency: currency,
    category: category,
    rule: rule,
    firstDue: due,
    isSubscription: subscription,
  );

  await add('Rent', DateTime(2026, 3, 1), 120000, category: 'Housing');
  await add('Phone', DateTime(2026, 1, 10), 3000, category: 'Utilities');
  await add('Internet', DateTime(2026, 3, 15), 6000, category: 'Utilities');
  await add(
    'Cleaner',
    DateTime(2026, 3, 18),
    4000,
    category: 'Home',
    rule: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
  );
  await add(
    'Design tool',
    DateTime(2026, 3, 20),
    2500,
    category: 'Software',
    env: LifeEnvironment.work,
    currency: 'EUR',
    subscription: true,
  );
  await add(
    'Video streaming',
    DateTime(2026, 3, 27),
    1299,
    category: 'Entertainment',
    currency: 'EUR',
    subscription: true,
  );
  await add(
    'Monthly retainer',
    DateTime(2026, 4, 1),
    150000,
    category: 'Consulting',
    env: LifeEnvironment.work,
    direction: MoneyDirection.income,
  );
  await add(
    'Home insurance',
    DateTime(2026, 6, 1),
    48000,
    category: 'Insurance',
    rule: const RecurrenceRule(frequency: RecurrenceFrequency.yearly),
  );
  final gym = await add('Gym', DateTime(2026, 3, 5), 3500, category: 'Health');
  await bills.setActive(gym, false, today: DateTime(2026, 3, 15));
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

  const configs = [
    ('dark_1600', Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', Size(1100, 700), AppThemeMode.light),
  ];

  /// Pumps the app on seeded data (with [overrides]) and gives [script] a
  /// way to take shots.
  Future<void> run(
    WidgetTester tester,
    String name,
    Size size,
    AppThemeMode theme,
    Future<void> Function(Shooter shoot) script, {
    List<Object> overrides = const [],
    double textScale = 1,
  }) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final tmp = Directory.systemTemp.createTempSync('pos_review');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await db.close();
      tmp.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      await _seed(db);
      await _seedBills(db);
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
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
            nowProvider.overrideWithValue(now),
            ...overrides.cast(),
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
      expect(tester.takeException(), isNull, reason: '$name $suffix');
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

    await settle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/finance');
    await settle();
    await script(
      Shooter(
        shot: shot,
        settle: settle,
        clearToasts: () async {
          ScaffoldMessenger.of(
            tester.element(find.byType(AppShell)),
          ).clearSnackBars();
          await settle();
        },
      ),
    );
  }

  for (final (name, size, theme) in configs) {
    testWidgets('finance $name', (tester) async {
      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
      }

      await run(tester, name, size, theme, (s) async {
        // Both sides, three currencies: one row of figures per side and
        // currency.
        await s.shot('page');
        // Only the work side.
        await tester.tap(find.text('WORK').first);
        await s.shot('work');
        await tester.tap(find.text('ALL').first);
        await s.settle();
        // A new one, viewing both sides: the preview of what will be saved.
        await key(LogicalKeyboardKey.keyN);
        await s.settle();
        await tester.enterText(
          find.byKey(const Key('finance-amount')),
          '1,500',
        );
        await tester.enterText(find.byKey(const Key('finance-category')), 'gr');
        await s.shot('editor_new');
        // Saving without a side: the choice is outlined.
        await tester.tap(find.byKey(const Key('finance-save')));
        await s.shot('editor_side_missing');
        await key(LogicalKeyboardKey.escape);
        await s.shot('editor_discard');
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await s.settle();
        // Changing one.
        await tester.ensureVisible(find.text('Books'));
        await s.settle();
        await tester.tap(find.text('Books'));
        await s.shot('editor_edit');
        await tester.tap(find.byKey(const Key('finance-cancel')));
        await s.settle();
        // Deleted, with Undo.
        await tester.ensureVisible(find.byTooltip('Delete (Delete)').first);
        await s.settle();
        await tester.tap(find.byTooltip('Delete (Delete)').first);
        await s.shot('delete_undo');
        await s.clearToasts();
        // A month with a single entry, then whole and three-decimal
        // currencies, then a month with nothing yet.
        await key(LogicalKeyboardKey.pageUp);
        await s.shot('single_entry_month');
        await key(LogicalKeyboardKey.pageUp);
        await s.shot('other_decimals');
        await tester.ensureVisible(find.text('Car hire'));
        await s.settle();
        await tester.tap(find.text('Car hire'));
        await s.shot('editor_three_decimals');
        await tester.tap(find.byKey(const Key('finance-cancel')));
        await s.settle();
        await key(LogicalKeyboardKey.home);
        await key(LogicalKeyboardKey.pageDown);
        await s.shot('empty_month');
        // The default currency in Settings.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await s.settle();
        await tester.ensureVisible(find.byKey(const Key('settings-currency')));
        await s.shot('settings_currency');
      });
    });

    testWidgets('finance $name summary', (tester) async {
      await run(tester, name, size, theme, (s) async {
        await tester.tap(find.text('SUMMARY'));
        // Both sides, several currencies: a block for each, never added.
        await s.shot('summary_all');
        // The keyboard on the first chart, one month back.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await s.settle();
        final chart = find.byKey(const Key('summary-trend-work-USD'));
        Focus.of(
          tester.element(
            find.descendant(of: chart, matching: find.byType(Column)).first,
          ),
        ).requestFocus();
        await s.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await s.shot('summary_chart_keyboard');
        await tester.tap(find.text('WORK').first);
        await s.shot('summary_work');
        await tester.tap(find.text('PERSONAL').first);
        await s.settle();
        await tester.tap(find.text('12 MONTHS'));
        await s.shot('summary_personal_12');
        await tester.tap(find.text('ALL').first);
        await s.settle();
      });
    });

    testWidgets('finance $name summary empty', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) async {
          await tester.tap(find.text('SUMMARY'));
          await s.shot('summary_empty');
        },
        overrides: [
          financePeriodSummaryProvider.overrideWith(
            (ref) => Stream.value(const <SideBlock>[
              (
                environment: LifeEnvironment.work,
                hasEntries: false,
                currencies: [],
              ),
              (
                environment: LifeEnvironment.personal,
                hasEntries: false,
                currencies: [],
              ),
            ]),
          ),
        ],
      );
    });

    testWidgets('finance $name summary error', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) async {
          await tester.tap(find.text('SUMMARY'));
          await s.shot('summary_error');
        },
        overrides: [
          financePeriodSummaryProvider.overrideWith(
            (ref) => Stream<List<SideBlock>>.error(const TotalTooLarge()),
          ),
        ],
      );
    });

    testWidgets('finance $name summary small amounts', (tester) async {
      // Coffee money: the scale's figures keep their cents (and a dinar's
      // fils), and a net below zero has its own guide.
      MonthTotal m(
        String month,
        int minor, {
        String currency = 'USD',
        MoneyDirection direction = MoneyDirection.expense,
      }) => (
        environment: LifeEnvironment.personal,
        direction: direction,
        currency: currency,
        month: month,
        totalMinor: minor,
      );
      final months = [
        m('2026-01', 80),
        m('2026-02', 120),
        m('2026-03', 200, direction: MoneyDirection.income),
        m('2026-03', 45),
        m('2026-02', 750, currency: 'KWD'),
        m('2026-03', 1250, currency: 'KWD'),
      ];
      final totals = <MoneyTotal>[
        (
          environment: LifeEnvironment.personal,
          direction: MoneyDirection.expense,
          currency: 'USD',
          totalMinor: 245,
        ),
        (
          environment: LifeEnvironment.personal,
          direction: MoneyDirection.income,
          currency: 'USD',
          totalMinor: 200,
        ),
        (
          environment: LifeEnvironment.personal,
          direction: MoneyDirection.expense,
          currency: 'KWD',
          totalMinor: 2000,
        ),
      ];
      CategoryTotal c(String name, int minor, String currency) => (
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        currency: currency,
        category: name,
        totalMinor: minor,
        count: 1,
      );
      await run(
        tester,
        name,
        size,
        theme,
        (s) async {
          await tester.tap(find.text('PERSONAL').first);
          await s.settle();
          await tester.tap(find.text('SUMMARY'));
          await s.shot('summary_small_amounts');
        },
        overrides: [
          financePeriodSummaryProvider.overrideWith(
            (ref) => Stream.value(
              periodSummary(
                totals: totals,
                monthTotals: months,
                categoryTotals: [
                  c('Coffee', 200, 'USD'),
                  c('Snacks', 45, 'USD'),
                  c('Tea', 2000, 'KWD'),
                ],
                window: summaryWindow(now, SummaryPeriod.six),
                first: 'USD',
                sides: const [LifeEnvironment.personal],
              ),
            ),
          ),
        ],
      );
    });

    testWidgets('finance $name summary large text', (tester) async {
      await run(tester, name, size, theme, textScale: 2, (s) async {
        await tester.tap(find.text('SUMMARY'));
        await s.shot('summary_large_text');
      });
    });

    testWidgets('finance $name bills', (tester) async {
      await run(tester, name, size, theme, (s) async {
        await tester.tap(find.text('BILLS'));
        // Both sides, two currencies: totals per side and currency, the
        // overdue ones first.
        await s.shot('bills_all');
        await tester.drag(
          find.byKey(const Key('bills-list')),
          const Offset(0, -2000),
        );
        await s.shot('bills_all_end');
        await tester.drag(
          find.byKey(const Key('bills-list')),
          const Offset(0, 3000),
        );
        await s.settle();
        await tester.tap(find.text('WORK').first);
        await s.shot('bills_work');
        await tester.tap(find.text('ALL').first);
        await s.settle();
        // Rent paid: recorded on its due day, with Undo.
        await tester.tap(find.text('Mark paid').first);
        await s.shot('bills_paid_undo');
        await s.clearToasts();
        // A new one.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await s.settle();
        await tester.enterText(
          find.byKey(const Key('bill-name')),
          'Cloud storage',
        );
        await tester.enterText(find.byKey(const Key('bill-amount')), '9.99');
        await s.shot('bills_editor_new');
        // Saving without a side: the choice is outlined.
        await tester.tap(find.byKey(const Key('bill-save')));
        await s.shot('bills_editor_side_missing');
        await tester.tap(find.byKey(const Key('bill-cancel')));
        await s.settle();
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await s.settle();
        // Changing one (the list back at its top).
        await tester.drag(
          find.byKey(const Key('bills-list')),
          const Offset(0, 3000),
        );
        await s.settle();
        await tester.tap(find.text('Phone'));
        await s.shot('bills_editor_edit');
        await tester.tap(find.byKey(const Key('bill-cancel')));
        await s.settle();
      });
    });

    if (size.width == 1100) {
      testWidgets('finance $name bills delete', (tester) async {
        await run(tester, name, size, theme, (s) async {
          await tester.tap(find.text('BILLS'));
          await s.settle();
          await tester.tap(
            find.byTooltip('More for Rent: edit, pause, delete'),
          );
          await s.settle();
          await tester.tap(find.byKey(const Key('bill-menu-delete')));
          await s.shot('bills_delete_confirm');
        });
      });
    }

    testWidgets('finance $name bills large text', (tester) async {
      await run(tester, name, size, theme, textScale: 2, (s) async {
        await tester.tap(find.text('BILLS'));
        await s.shot('bills_large_text');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await s.shot('bills_large_text_editor');
      });
    });

    testWidgets('finance $name bills empty', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) async {
          await tester.tap(find.text('BILLS'));
          await s.shot('bills_empty');
        },
        overrides: [
          billsOverviewProvider.overrideWith(
            (ref) => Stream.value(upcomingBills(const [], now)),
          ),
        ],
      );
    });

    testWidgets('finance $name bills error', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) async {
          await tester.tap(find.text('BILLS'));
          await s.shot('bills_error');
        },
        overrides: [
          billsOverviewProvider.overrideWith(
            (ref) => Stream<BillsOverview>.error(
              StateError('the database file is locked by another program'),
            ),
          ),
        ],
      );
    });

    testWidgets('finance $name loading', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) => s.shot('loading'),
        overrides: [
          financeTransactionsProvider.overrideWith(
            (ref) => StreamController<List<MoneyTransaction>>().stream,
          ),
        ],
      );
    });

    testWidgets('finance $name error', (tester) async {
      await run(
        tester,
        name,
        size,
        theme,
        (s) => s.shot('error'),
        overrides: [
          financeTransactionsProvider.overrideWith(
            (ref) => Stream<List<MoneyTransaction>>.error(
              StateError('the database file is locked by another program'),
            ),
          ),
        ],
      );
    });

    testWidgets('finance $name large text', (tester) async {
      await run(tester, name, size, theme, textScale: 1.5, (s) async {
        await s.shot('large_text');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await s.shot('large_text_editor');
      });
    });
  }
}

/// What a frame script can do.
class Shooter {
  Shooter({
    required this.shot,
    required this.settle,
    required this.clearToasts,
  });

  final Future<void> Function(String suffix) shot;
  final Future<void> Function() settle;

  /// Takes any toast off the screen, so the next state is seen whole.
  final Future<void> Function() clearToasts;
}
