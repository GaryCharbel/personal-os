import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/data/repositories/recurring_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/finance/application/bills.dart';
import 'package:personal_os/features/finance/application/finance_summary.dart';
import 'package:personal_os/features/finance/application/finance_summary_providers.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FinanceRepository finance;

  setUp(() async {
    db = newTestDatabase();
    finance = FinanceRepository(db);
    tmp = await Directory.systemTemp.createTemp('pos_finance_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// A fixed "today": tests never depend on the real date.
  final today = DateTime(2026, 3, 15);

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    AppSettings settings = const AppSettings(),
    List<Object> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    settings: settings,
    location: '/finance',
    overrides: [todayProvider.overrideWithValue(today), ...overrides.cast()],
  );

  Future<String> add(
    int amountMinor, {
    MoneyDirection direction = MoneyDirection.expense,
    String currency = 'USD',
    String day = '2026-03-10',
    LifeEnvironment env = LifeEnvironment.personal,
    String category = 'Groceries',
    String note = '',
  }) => finance.create(
    environment: env,
    direction: direction,
    amountMinor: amountMinor,
    currency: currency,
    day: day,
    category: category,
    note: note,
  );

  Future<List<MoneyTransaction>> live(WidgetTester tester) async =>
      (await tester.runAsync(
        () => (db.select(
          db.moneyTransactions,
        )..where((t) => t.deletedAt.isNull())).get(),
      ))!;

  String monthShown(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('finance-month'))).data!;

  String tileText(WidgetTester tester, String key) {
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Text),
            matchRoot: true,
          ),
        )
        .map((t) => t.data)
        .toList();
    return texts.join(' | ');
  }

  /// Puts the keyboard on transaction [id]'s row.
  Future<void> focusRow(WidgetTester tester, String id) async {
    final inside = find.descendant(
      of: find.byKey(ValueKey('finance-edit-$id')),
      matching: find.byType(Container),
    );
    Focus.of(tester.element(inside.first)).requestFocus();
    await tester.pump();
  }

  testWidgets('nothing yet: zeros in the default currency and how to add', (
    tester,
  ) async {
    await open(tester, settings: const AppSettings(currency: 'EUR'));
    expect(find.byKey(const Key('finance-empty')), findsOneWidget);
    expect(monthShown(tester), 'March 2026');
    expect(
      tileText(tester, 'finance-income-personal-EUR'),
      contains('0.00 EUR'),
    );
    expect(tileText(tester, 'finance-net-personal-EUR'), contains('0.00 EUR'));
  });

  testWidgets('N adds one; viewing both sides, it asks which', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('finance-amount')), '1,250.5');
    await tester.enterText(find.byKey(const Key('finance-category')), 'Rent');
    expect(find.text('Saves as 1,250.50 USD'), findsOneWidget);
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    // Asked beside the Work/Personal choice, outlined.
    expect(
      find.byKey(const Key('finance-environment-missing')),
      findsOneWidget,
    );
    expect(find.textContaining('Work or Personal'), findsOneWidget);
    expect(await live(tester), isEmpty);

    await tester.tap(find.text('Personal').last);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-environment-missing')), findsNothing);
    expect(find.byKey(const Key('finance-problem')), findsNothing);
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsNothing);
    final t = (await live(tester)).single;
    expect(t.amountMinor, 125050);
    expect(t.currency, 'USD');
    expect(t.category, 'Rent');
    expect(t.day, '2026-03-15');
    expect(t.environment, LifeEnvironment.personal);
    expect(t.direction, MoneyDirection.expense);
    expect(find.textContaining('Added expense'), findsOneWidget);
    expect(find.byKey(ValueKey('finance-tx-${t.id}')), findsOneWidget);
    expect(
      tileText(tester, 'finance-expenses-personal-USD'),
      contains('1,250.50 USD'),
    );
    expect(
      tileText(tester, 'finance-net-personal-USD'),
      contains('-1,250.50 USD'),
    );
  });

  testWidgets('a bad amount says what to fix', (tester) async {
    await open(tester, settings: const AppSettings(currency: 'JPY'));
    await tester.tap(find.byKey(const Key('finance-new')));
    await settleApp(tester);
    await tester.tap(find.text('Work').last);
    await tester.enterText(find.byKey(const Key('finance-amount')), '15.5');
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    expect(find.textContaining('whole amounts'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('finance-amount')), '1500');
    await settleApp(tester);
    expect(find.byKey(const Key('finance-problem')), findsNothing);
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    final t = (await live(tester)).single;
    expect(t.amountMinor, 1500);
    expect(t.currency, 'JPY');
  });

  testWidgets('follows the Work/Personal view; a new one takes its side', (
    tester,
  ) async {
    await add(1000, env: LifeEnvironment.work, category: 'Office supplies');
    await add(2000, category: 'Groceries');
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(find.text('Office supplies'), findsOneWidget);
    expect(find.text('Groceries'), findsNothing);
    expect(
      tileText(tester, 'finance-expenses-work-USD'),
      contains('10.00 USD'),
    );
    expect(find.byKey(const Key('finance-summary-personal-USD')), findsNothing);
    expect(find.text('Finance · Work'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('finance-amount')), '40');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    final added = (await live(
      tester,
    )).where((t) => t.amountMinor == 4000).single;
    expect(added.environment, LifeEnvironment.work);
    expect(added.category, 'General');
  });

  testWidgets('Enter on a row changes it', (tester) async {
    final id = await add(1000, category: 'Groceries', note: 'Market');
    await open(tester);
    await focusRow(tester, id);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(find.text('Edit transaction'), findsOneWidget);
    expect(find.text('10.00'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('finance-amount')), '20');
    await tester.tap(find.text('Income').last);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsNothing);
    final t = (await live(tester)).single;
    expect(t.amountMinor, 2000);
    expect(t.direction, MoneyDirection.income);
    expect(t.description, 'Market');
    expect(
      tileText(tester, 'finance-income-personal-USD'),
      contains('20.00 USD'),
    );
  });

  testWidgets('Delete removes it, with Undo; the keyboard stays useful', (
    tester,
  ) async {
    final a = await add(1000, category: 'Groceries');
    final b = await add(500, category: 'Coffee');
    await open(tester);
    await focusRow(tester, a);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settleApp(tester);
    expect(find.byKey(ValueKey('finance-tx-$a')), findsNothing);
    expect(find.textContaining('Deleted 10.00 USD, Groceries'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.byKey(ValueKey('finance-tx-$a')), findsOneWidget);
    expect((await live(tester)).length, 2);

    // The button does the same.
    await tester.tap(find.byKey(ValueKey('finance-delete-$b')));
    await settleApp(tester);
    expect(find.byKey(ValueKey('finance-tx-$b')), findsNothing);
    expect((await live(tester)).single.id, a);

    // After a keyboard delete, N still adds.
    await focusRow(tester, a);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settleApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsOneWidget);
  });

  testWidgets('Page Up / Page Down change the month; This month comes back', (
    tester,
  ) async {
    await add(700, day: '2026-02-28', category: 'February bill');
    await add(300, day: '2026-03-01', category: 'March bill');
    await open(tester);
    expect(find.text('March bill'), findsOneWidget);
    expect(find.text('February bill'), findsNothing);
    final thisMonth = find.byKey(const Key('finance-this-month'));
    expect(tester.widget<OutlinedButton>(thisMonth).onPressed, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await settleApp(tester);
    expect(monthShown(tester), 'February 2026');
    expect(find.text('February bill'), findsOneWidget);
    expect(find.text('March bill'), findsNothing);
    expect(
      tileText(tester, 'finance-expenses-personal-USD'),
      contains('7.00 USD'),
    );
    expect(tester.widget<OutlinedButton>(thisMonth).onPressed, isNotNull);

    await tester.tap(thisMonth);
    await settleApp(tester);
    expect(monthShown(tester), 'March 2026');

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settleApp(tester);
    expect(monthShown(tester), 'April 2026');
    expect(find.byKey(const Key('finance-empty')), findsOneWidget);
  });

  testWidgets('two currencies side by side, never added together', (
    tester,
  ) async {
    await add(10000, direction: MoneyDirection.income);
    await add(2500);
    await add(4000, currency: 'EUR');
    await open(tester);
    expect(
      find.byKey(const Key('finance-summary-personal-USD')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('finance-summary-personal-EUR')),
      findsOneWidget,
    );
    // Three lines (Work USD, Personal USD, Personal EUR): one table.
    expect(find.byKey(const Key('finance-summary-table')), findsOneWidget);
    // A screen reader hears each line whole.
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        'Personal, USD: income 100.00 USD, expenses 25.00 USD, '
        'net 75.00 USD',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Personal, EUR: income 0.00 EUR, expenses 40.00 EUR, '
        'net -40.00 EUR',
      ),
      findsOneWidget,
    );
    semantics.dispose();
    expect(tileText(tester, 'finance-income-personal-USD'), contains('100.00'));
    expect(tileText(tester, 'finance-net-personal-USD'), contains('75.00 USD'));
    expect(
      tileText(tester, 'finance-expenses-personal-EUR'),
      contains('40.00 EUR'),
    );
    expect(
      tileText(tester, 'finance-net-personal-EUR'),
      contains('-40.00 EUR'),
    );
    // USD (the default) leads.
    expect(
      tester
          .getTopLeft(find.byKey(const Key('finance-summary-personal-USD')))
          .dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const Key('finance-summary-personal-EUR')))
            .dy,
      ),
    );
    // No figure anywhere mixes them (100 - 25 - 40 = 35).
    expect(find.textContaining('35.00'), findsNothing);
  });

  testWidgets('Escape asks before throwing away what was typed', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    // Nothing typed: Escape just closes.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('finance-amount')), '9');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('finance-amount')),
        matching: find.text('9'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('finance-cancel')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsNothing);
    expect(await live(tester), isEmpty);
  });

  testWidgets('category suggestions come from what was used', (tester) async {
    await add(100, category: 'Groceries');
    await add(100, category: 'Gifts', day: '2026-01-05');
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    final options = find.byKey(const Key('finance-category-options'));
    await tester.enterText(find.byKey(const Key('finance-category')), 'gr');
    await settleApp(tester);
    // Viewing both sides, nothing is offered until a side is picked.
    expect(options, findsNothing);
    await tester.tap(find.text('Personal').last);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('finance-category')), 'g');
    await settleApp(tester);
    expect(
      find.descendant(of: options, matching: find.text('Groceries')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: options, matching: find.text('Gifts')),
      findsOneWidget,
    );
    // The other side's categories aren't offered.
    await tester.tap(find.text('Work').last);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('finance-category')), 'gr');
    await settleApp(tester);
    expect(options, findsNothing);
  });

  testWidgets('the smallest window: long names, large amounts, no overflow', (
    tester,
  ) async {
    for (var i = 0; i < 14; i++) {
      await add(
        999999999999 + i,
        day: '2026-03-${(1 + i).toString().padLeft(2, '0')}',
        category:
            'A very long category name that goes on and on for testing $i',
        note: 'An equally long note about what this was for, number $i',
        env: i.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
        direction: i % 3 == 0 ? MoneyDirection.income : MoneyDirection.expense,
      );
    }
    await add(999999999999999, currency: 'EUR', day: '2026-03-02');
    await add(123456789, currency: 'JPY', day: '2026-03-03');
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.drag(
      find.byKey(const Key('finance-list')),
      const Offset(0, -1500),
    );
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    await tester.enterText(
      find.byKey(const Key('finance-category')),
      'A very long category name that goes on and on',
    );
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    expect(
      find.byKey(const Key('finance-environment-missing')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+number reaches Finance only through its own digit', (
    tester,
  ) async {
    // The digit comes from the section order; other pages may be added
    // before it, so it may have none.
    final main = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList();
    final index = main.indexWhere((s) => s.id == 'finance');
    expect(index, isNonNegative, reason: 'Finance is in the main group');
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      overrides: [todayProvider.overrideWithValue(today)],
    );
    Future<void> press(int i) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(
        LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
    }

    final page = find.byKey(const Key('finance-new'));
    if (index < 9) {
      await press(index);
      expect(page, findsOneWidget);
    } else {
      // No digit of its own: none of Ctrl+1..9 opens it.
      for (var i = 0; i < 9; i++) {
        await press(i);
        expect(page, findsNothing, reason: 'Ctrl+${i + 1}');
      }
    }
  });

  group('typed amounts', () {
    Future<void> newOne(WidgetTester tester) async {
      await open(
        tester,
        settings: const AppSettings(
          defaultEnvironment: EnvironmentFilter.personal,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
    }

    String amountText(WidgetTester tester) => tester
        .widget<TextField>(find.byKey(const Key('finance-amount')))
        .controller!
        .text;

    testWidgets('a paste is kept as typed and explained, never cleaned up', (
      tester,
    ) async {
      await newOne(tester);
      for (final (paste, says) in [
        ('1e3', 'isn’t an amount'),
        ('-12.50', 'without a sign'),
        ('1O0', 'isn’t an amount'),
      ]) {
        await tester.enterText(find.byKey(const Key('finance-amount')), paste);
        await tester.tap(find.byKey(const Key('finance-save')));
        await settleApp(tester);
        expect(amountText(tester), paste);
        expect(find.textContaining(says), findsOneWidget, reason: paste);
        expect(find.textContaining('Saves as'), findsNothing, reason: paste);
      }
      expect(await live(tester), isEmpty);
    });

    testWidgets('the preview shows what a comma means before saving', (
      tester,
    ) async {
      await newOne(tester);
      await tester.enterText(find.byKey(const Key('finance-amount')), '1,500');
      await tester.pump();
      expect(find.text('Saves as 1,500.00 USD'), findsOneWidget);
      // With three decimals a lone comma could mean either: refused.
      await tester.enterText(find.byKey(const Key('finance-currency')), 'kwd');
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('finance-currency')))
            .controller!
            .text,
        'KWD',
      );
      expect(find.textContaining('Saves as'), findsNothing);
      await tester.tap(find.byKey(const Key('finance-save')));
      await settleApp(tester);
      expect(find.textContaining('point for decimals'), findsOneWidget);
      expect(await live(tester), isEmpty);
    });

    testWidgets('switching currency reads the same text in the new one', (
      tester,
    ) async {
      await newOne(tester);
      await tester.enterText(find.byKey(const Key('finance-amount')), '12.50');
      await tester.enterText(find.byKey(const Key('finance-currency')), 'JPY');
      await tester.tap(find.byKey(const Key('finance-save')));
      await settleApp(tester);
      expect(find.textContaining('whole amounts'), findsOneWidget);
      expect(await live(tester), isEmpty);

      await tester.enterText(find.byKey(const Key('finance-amount')), '1250');
      await tester.pump();
      expect(find.text('Saves as 1,250 JPY'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('finance-currency')), 'USD');
      await tester.pump();
      expect(find.text('Saves as 1,250.00 USD'), findsOneWidget);
      await tester.tap(find.byKey(const Key('finance-save')));
      await settleApp(tester);
      final t = (await live(tester)).single;
      expect(t.amountMinor, 125000);
      expect(t.currency, 'USD');
    });

    testWidgets('too many digits says it is too large', (tester) async {
      await newOne(tester);
      await tester.enterText(
        find.byKey(const Key('finance-amount')),
        '1234567890123456',
      );
      await tester.tap(find.byKey(const Key('finance-save')));
      await settleApp(tester);
      expect(find.textContaining('too large'), findsOneWidget);
    });

    testWidgets('a double Ctrl+Enter or double click adds one', (tester) async {
      await newOne(tester);
      await tester.enterText(find.byKey(const Key('finance-amount')), '5');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
      expect((await live(tester)).length, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('finance-amount')), '6');
      final save = find.byKey(const Key('finance-save'));
      await tester.tap(save);
      await tester.tap(save, warnIfMissed: false);
      await settleApp(tester);
      expect((await live(tester)).length, 2);
    });

    testWidgets('Escape while saving is ignored', (tester) async {
      await newOne(tester);
      await tester.enterText(find.byKey(const Key('finance-amount')), '7');
      await tester.tap(find.byKey(const Key('finance-save')));
      // The write is still running: Escape must neither close nor ask.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('discard-prompt')), findsNothing);
      await settleApp(tester);
      expect(find.byKey(const Key('discard-prompt')), findsNothing);
      expect(find.byKey(const Key('finance-editor')), findsNothing);
      expect((await live(tester)).single.amountMinor, 700);
    });
  });

  testWidgets('both sides shown: Work and Personal have their own figures', (
    tester,
  ) async {
    await add(
      100000,
      env: LifeEnvironment.work,
      direction: MoneyDirection.income,
    );
    await add(2500);
    await open(tester);
    expect(
      tileText(tester, 'finance-income-work-USD'),
      contains('1,000.00 USD'),
    );
    expect(
      tileText(tester, 'finance-income-work-USD'),
      contains('Income · Work · USD'),
    );
    expect(
      tileText(tester, 'finance-expenses-personal-USD'),
      contains('25.00'),
    );
    expect(tileText(tester, 'finance-net-work-USD'), contains('1,000.00 USD'));
    expect(
      tileText(tester, 'finance-net-personal-USD'),
      contains('-25.00 USD'),
    );
    // Work first; and no combined 975.00 anywhere.
    expect(
      tester.getTopLeft(find.byKey(const Key('finance-summary-work-USD'))).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const Key('finance-summary-personal-USD')))
            .dy,
      ),
    );
    expect(find.textContaining('975.00'), findsNothing);
    expect(find.text('Finance'), findsWidgets);
  });

  testWidgets('moved to the side not shown: the message says where', (
    tester,
  ) async {
    final id = await add(1000, env: LifeEnvironment.work, category: 'Desk');
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    await tester.tap(find.text('Desk'));
    await settleApp(tester);
    await tester.tap(find.text('Personal').last);
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    expect(find.textContaining('It’s under Personal.'), findsOneWidget);
    expect(find.byKey(ValueKey('finance-tx-$id')), findsNothing);
  });

  testWidgets('Undo that finds it gone says so', (tester) async {
    final id = await add(1000, category: 'Groceries');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('finance-delete-$id')));
    await settleApp(tester);
    // Deleted forever from the Archive while the Undo was still shown.
    await tester.runAsync(
      () => ArchivePurgeRepository(
        db,
        AttachmentRepository(db, () async => tmp),
      ).purge(EntityType.finance, id),
    );
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.textContaining('removed for good'), findsOneWidget);
  });

  testWidgets('Undo after it was restored elsewhere: it is back, no error', (
    tester,
  ) async {
    final id = await add(1000, category: 'Groceries');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('finance-delete-$id')));
    await settleApp(tester);
    // Restored from the Archive while the Undo was still shown.
    await tester.runAsync(() => finance.restore(id));
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.textContaining('removed for good'), findsNothing);
    expect(find.byKey(ValueKey('finance-tx-$id')), findsOneWidget);
  });

  group('summary', () {
    Future<void> showSummary(WidgetTester tester) async {
      await tester.tap(find.text('SUMMARY'));
      await settleApp(tester);
    }

    /// Both sides, two currencies, and spellings of one category that
    /// differ only in capitals; one entry before the last six months.
    Future<void> seed() async {
      await add(
        500000,
        env: LifeEnvironment.work,
        direction: MoneyDirection.income,
        day: '2026-01-10',
        category: 'Consulting',
      );
      await add(
        20000,
        env: LifeEnvironment.work,
        day: '2026-03-02',
        category: 'Software',
      );
      await add(
        9000,
        env: LifeEnvironment.work,
        currency: 'EUR',
        day: '2026-02-05',
        category: 'Travel',
      );
      await add(
        300000,
        direction: MoneyDirection.income,
        day: '2026-03-01',
        category: 'Salary',
      );
      for (final d in ['03', '04', '05']) {
        await add(30000, day: '2026-03-$d', category: 'Food');
      }
      await add(10000, day: '2026-03-06', category: 'food');
      await add(120000, day: '2026-02-01', category: 'Rent');
      await add(77700, day: '2025-09-20', category: 'Old thing');
    }

    Finder inside(String key, Finder f) =>
        find.descendant(of: find.byKey(Key(key)), matching: f);

    testWidgets('the switch offers Month, Bills and Summary and works from '
        'the keyboard; the choice is kept for the session', (tester) async {
      await open(tester);
      final segments = find.descendant(
        of: find.byKey(const Key('finance-view')),
        matching: find.byType(Text),
      );
      expect(tester.widgetList<Text>(segments).map((t) => t.data), [
        'MONTH',
        'BILLS',
        'SUMMARY',
      ]);
      // Month as it was.
      expect(find.byKey(const Key('finance-month')), findsOneWidget);
      expect(find.byKey(const Key('finance-new')), findsOneWidget);

      // The keyboard on the switch: Right picks Bills, then Summary, and
      // stays on the switch, so Left comes back.
      Focus.of(
        tester.element(inside('finance-view', find.text('MONTH'))),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settleApp(tester);
      expect(find.byKey(const Key('finance-bills-view')), findsOneWidget);
      expect(find.byKey(const Key('finance-month')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settleApp(tester);
      expect(find.byKey(const Key('finance-summary-view')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settleApp(tester);
      expect(find.byKey(const Key('finance-month')), findsOneWidget);

      // Kept while going to another page and back.
      await showSummary(tester);
      final router = GoRouter.of(tester.element(find.byType(AppShell)));
      router.go('/tasks');
      await settleApp(tester);
      router.go('/finance');
      await settleApp(tester);
      expect(find.byKey(const Key('finance-summary-view')), findsOneWidget);
    });

    testWidgets('Month keeps its keys after a trip to Summary', (tester) async {
      await open(tester);
      await showSummary(tester);
      await tester.tap(find.text('MONTH'));
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await settleApp(tester);
      expect(monthShown(tester), 'February 2026');
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await settleApp(tester);
      expect(monthShown(tester), 'March 2026');
    });

    testWidgets('per side and currency, never added together; capitals '
        'merged; the period choice', (tester) async {
      await seed();
      // Tall enough for every block at once.
      await open(tester, size: const Size(1440, 2600));
      await showSummary(tester);
      expect(
        find.text('October 2025 – March 2026'),
        findsOneWidget,
        reason: 'six months ending with the app day\'s month',
      );
      expect(
        tileText(tester, 'summary-income-work-USD'),
        contains('5,000.00 USD'),
      );
      expect(
        tileText(tester, 'summary-expenses-work-USD'),
        contains('200.00 USD'),
      );
      expect(
        tileText(tester, 'summary-net-work-USD'),
        contains('4,800.00 USD'),
      );
      expect(tileText(tester, 'summary-net-work-EUR'), contains('-90.00 EUR'));
      expect(
        tileText(tester, 'summary-income-personal-USD'),
        contains('3,000.00 USD'),
      );
      expect(
        tileText(tester, 'summary-expenses-personal-USD'),
        contains('2,200.00 USD'),
      );
      // Never a combined dollar figure across the sides.
      expect(find.textContaining('8,000.00'), findsNothing);
      expect(find.textContaining('2,400.00'), findsNothing);
      // Work first, the default currency first within it.
      double top(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
      expect(
        top('summary-block-work-USD'),
        lessThan(top('summary-block-work-EUR')),
      );
      expect(
        top('summary-block-work-EUR'),
        lessThan(top('summary-block-personal-USD')),
      );
      // "Food" and "food" are one row; shares add up to 100%.
      await tester.ensureVisible(
        find.byKey(const Key('summary-categories-personal-USD')),
      );
      await settleApp(tester);
      final cats = find.byKey(const Key('summary-categories-personal-USD'));
      expect(
        find.descendant(of: cats, matching: find.text('Food')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cats, matching: find.text('food')),
        findsNothing,
      );
      expect(
        find.descendant(of: cats, matching: find.text('1,000.00 USD')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cats, matching: find.text('45.45%')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cats, matching: find.text('54.55%')),
        findsOneWidget,
      );
      expect(find.text('Old thing'), findsNothing);

      // 3 picks the last 12 months: the older entry comes in.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await settleApp(tester);
      expect(find.text('April 2025 – March 2026'), findsOneWidget);
      expect(
        tileText(tester, 'summary-expenses-personal-USD'),
        contains('2,977.00 USD'),
      );
      // 1 the last 3 months: January to March.
      await tester.tap(find.text('3 MONTHS'));
      await settleApp(tester);
      expect(find.text('January 2026 – March 2026'), findsOneWidget);
    });

    testWidgets('a net below zero has its sign and the readable danger '
        'colour', (tester) async {
      await seed();
      await open(
        tester,
        settings: const AppSettings(themeMode: AppThemeMode.light),
      );
      await showSummary(tester);
      final figure = tester
          .widgetList<Text>(inside('summary-net-work-EUR', find.byType(Text)))
          .firstWhere((t) => t.data == '-90.00 EUR');
      expect(figure.style?.color, AppPalette.dangerText(isDark: false));
    });

    testWidgets('the chart lists every month and figure for screen readers', (
      tester,
    ) async {
      await seed();
      await open(tester);
      await showSummary(tester);
      final label = tester
          .getSemantics(find.byKey(const Key('summary-trend-work-EUR')))
          .label;
      expect(label, contains('October 2025: income 0.00 EUR'));
      expect(
        label,
        contains(
          'February 2026: income 0.00 EUR, expenses '
          '90.00 EUR, net -90.00 EUR.',
        ),
      );
      expect(label, contains('March 2026'));
      // Told apart by words, not colour alone.
      expect(
        inside('summary-block-work-EUR', find.text('Income')),
        findsWidgets,
      );
      expect(
        inside('summary-block-work-EUR', find.text('Expenses')),
        findsWidgets,
      );
    });

    testWidgets('follows the Work/Personal view', (tester) async {
      await seed();
      await open(
        tester,
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
      );
      await showSummary(tester);
      expect(find.byKey(const Key('summary-block-work-USD')), findsOneWidget);
      expect(find.byKey(const Key('summary-block-personal-USD')), findsNothing);
      expect(find.text('Finance · Work'), findsOneWidget);
    });

    testWidgets('nothing in the period: says what to do; N adds one; Page Up '
        'does nothing here', (tester) async {
      await add(1000, day: '2025-01-10');
      await open(tester);
      await showSummary(tester);
      expect(find.byKey(const Key('summary-empty')), findsOneWidget);
      expect(find.text('Nothing in the last 6 months'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await settleApp(tester);
      expect(find.byKey(const Key('finance-summary-view')), findsOneWidget);
      expect(find.text('October 2025 – March 2026'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('finance-editor')), findsOneWidget);
    });

    testWidgets('one side with nothing: its own empty note, the other '
        'side\'s figures', (tester) async {
      await add(1000, env: LifeEnvironment.work, day: '2026-03-02');
      await open(tester);
      await showSummary(tester);
      expect(find.byKey(const Key('summary-block-work-USD')), findsOneWidget);
      expect(
        find.byKey(const Key('summary-side-empty-personal')),
        findsOneWidget,
      );
    });

    testWidgets('loading state', (tester) async {
      await open(
        tester,
        overrides: [
          financePeriodSummaryProvider.overrideWith(
            (ref) => StreamController<List<SideBlock>>().stream,
          ),
        ],
      );
      // (a spinner never settles: pump a few frames instead)
      await tester.tap(find.text('SUMMARY'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        inside('finance-summary-view', find.byType(LoadingState)),
        findsOneWidget,
      );
    });

    testWidgets('a sum too large to add up: an error that says what to do', (
      tester,
    ) async {
      for (final day in ['2026-03-01', '2026-03-02']) {
        await db
            .into(db.moneyTransactions)
            .insert(
              MoneyTransactionsCompanion.insert(
                environment: LifeEnvironment.personal,
                direction: MoneyDirection.expense,
                amountMinor: 1 << 62,
                currency: const Value('USD'),
                day: day,
              ),
            );
      }
      await open(tester);
      await showSummary(tester);
      expect(find.byKey(const Key('summary-error')), findsOneWidget);
      expect(find.textContaining('too large to add up'), findsOneWidget);
      expect(find.textContaining('3 months (1)'), findsOneWidget);
      expect(find.textContaining('Month view'), findsOneWidget);
      // A backup holds the same entries: no advice to restore one.
      expect(find.textContaining('backup'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      // On 3 months there is no shorter period to offer.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settleApp(tester);
      expect(find.byKey(const Key('summary-error')), findsOneWidget);
      expect(find.textContaining('too large to add up'), findsOneWidget);
      expect(find.textContaining('shorter'), findsNothing);
      expect(find.textContaining('months ('), findsNothing);
      expect(find.textContaining('backup'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('another error keeps the backup advice; Try again listens '
        'again and recovers once the totals load', (tester) async {
      var calls = 0;
      await open(
        tester,
        overrides: [
          financePeriodSummaryProvider.overrideWith((ref) {
            calls++;
            if (calls == 1) {
              return Stream<List<SideBlock>>.error(
                StateError('the database file is locked'),
              );
            }
            return Stream.value(
              periodSummary(
                totals: const [
                  (
                    environment: LifeEnvironment.personal,
                    direction: MoneyDirection.expense,
                    currency: 'USD',
                    totalMinor: 4200,
                  ),
                ],
                monthTotals: const [
                  (
                    environment: LifeEnvironment.personal,
                    direction: MoneyDirection.expense,
                    currency: 'USD',
                    month: '2026-03',
                    totalMinor: 4200,
                  ),
                ],
                categoryTotals: const [],
                window: summaryWindow(today, SummaryPeriod.six),
                first: 'USD',
                sides: const [LifeEnvironment.personal],
              ),
            );
          }),
        ],
      );
      await showSummary(tester);
      expect(find.byKey(const Key('summary-error')), findsOneWidget);
      expect(find.textContaining('locked'), findsOneWidget);
      expect(find.textContaining('restore the latest backup'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await settleApp(tester);
      expect(calls, 2);
      expect(find.byKey(const Key('summary-error')), findsNothing);
      expect(
        tileText(tester, 'summary-expenses-personal-USD'),
        contains('42.00 USD'),
      );
    });

    testWidgets('1 and 2 pick 3 and 6 months', (tester) async {
      await seed();
      await open(tester);
      await showSummary(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settleApp(tester);
      expect(find.text('January 2026 – March 2026'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await settleApp(tester);
      expect(find.text('April 2025 – March 2026'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await settleApp(tester);
      expect(find.text('October 2025 – March 2026'), findsOneWidget);
    });

    testWidgets('a small amount: the scale\'s top keeps its cents', (
      tester,
    ) async {
      await add(120, day: '2026-03-02', category: 'Coffee');
      await open(tester);
      await showSummary(tester);
      final chart = find.byKey(const Key('summary-trend-personal-USD'));
      // 1.20 spent: the scale goes to 1.50, never "1" or a second "0".
      expect(
        find.descendant(of: chart, matching: find.text('1.50')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chart, matching: find.text('1')),
        findsNothing,
      );
      expect(
        find.descendant(of: chart, matching: find.text('0')),
        findsOneWidget,
      );
    });

    testWidgets('the chart from the keyboard: Left, Right, Home and End move '
        'an outline and the figures under the chart follow', (tester) async {
      await seed();
      // Tall enough for every block at once.
      await open(tester, size: const Size(1440, 2600));
      await showSummary(tester);
      const id = 'personal-USD';
      final chart = find.byKey(const Key('summary-trend-$id'));
      final cursor = find.descendant(
        of: chart,
        matching: find.byKey(const Key('summary-trend-cursor')),
      );
      String readout() => tester
          .widget<Text>(
            find.descendant(
              of: chart,
              matching: find.byKey(const Key('summary-trend-readout')),
            ),
          )
          .data!;
      double cursorX() => tester.getCenter(cursor).dx;
      double monthX(String m) => tester
          .getCenter(find.descendant(of: chart, matching: find.text(m)))
          .dx;

      expect(cursor, findsNothing, reason: 'no outline until focused');
      Focus.of(
        tester.element(
          find.descendant(of: chart, matching: find.byType(Column)).first,
        ),
      ).requestFocus();
      // The focus lands, then the chart redraws with its outline.
      await tester.pump();
      await tester.pump();
      // Starts on this month.
      expect(cursor, findsOneWidget);
      expect(cursorX(), moreOrLessEquals(monthX('Mar'), epsilon: 1));
      expect(readout(), startsWith('March 2026: income 3,000.00 USD'));
      // An outline drawn over the month, not a fill or a shadow.
      final box = tester.widget<DecoratedBox>(
        find.descendant(of: cursor, matching: find.byType(DecoratedBox)),
      );
      expect(box.position, DecorationPosition.foreground);
      final deco = box.decoration as BoxDecoration;
      expect(deco.border, isNotNull);
      expect(deco.boxShadow, isNull);
      expect(deco.color, isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(cursorX(), moreOrLessEquals(monthX('Feb'), epsilon: 1));
      expect(readout(), startsWith('February 2026: income 0.00 USD'));
      expect(readout(), contains('expenses 1,200.00 USD'));

      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(cursorX(), moreOrLessEquals(monthX('Oct'), epsilon: 1));
      expect(readout(), startsWith('October 2025'));
      // Left on the first month stays there.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(readout(), startsWith('October 2025'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(cursorX(), moreOrLessEquals(monthX('Nov'), epsilon: 1));
      expect(readout(), startsWith('November 2025'));

      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(cursorX(), moreOrLessEquals(monthX('Mar'), epsilon: 1));
      expect(readout(), startsWith('March 2026'));
      // Right on the last month stays there.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(readout(), startsWith('March 2026'));
    });

    testWidgets('the figures under the chart wrap in full at 2x text in the '
        'smallest window', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await add(
        999999999999999,
        direction: MoneyDirection.income,
        day: '2025-09-05',
        category: 'Salary',
      );
      await add(999999999999998, day: '2025-09-06', category: 'Rent');
      // Personal only, so its card is the first one.
      await open(
        tester,
        size: const Size(1100, 700),
        settings: const AppSettings(
          defaultEnvironment: EnvironmentFilter.personal,
        ),
      );
      await showSummary(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await settleApp(tester);
      const id = 'personal-USD';
      final chart = find.byKey(const Key('summary-trend-$id'));
      await tester.ensureVisible(chart);
      await settleApp(tester);
      Focus.of(
        tester.element(
          find.descendant(of: chart, matching: find.byType(Column)).first,
        ),
      ).requestFocus();
      await tester.pump();
      // April 2025 is first: September is five months on.
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.pump();
      final readout = find.descendant(
        of: chart,
        matching: find.byKey(const Key('summary-trend-readout')),
      );
      await tester.ensureVisible(readout);
      await settleApp(tester);
      final text = tester.widget<Text>(readout);
      expect(
        text.data,
        'September 2025: income 9,999,999,999,999.99 USD, expenses '
        '9,999,999,999,999.98 USD, net 0.01 USD',
      );
      expect(text.maxLines, isNull);
      expect(text.overflow, isNot(TextOverflow.ellipsis));
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: readout, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      // Inside its card, on as many lines as it needs.
      final card = tester.getRect(find.byKey(const Key('summary-block-$id')));
      final rect = tester.getRect(readout);
      expect(rect.left, greaterThanOrEqualTo(card.left));
      expect(rect.right, lessThanOrEqualTo(card.right));
      expect(rect.bottom, lessThanOrEqualTo(card.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the card\'s tooltip says what Top spending leaves out', (
      tester,
    ) async {
      await seed();
      await open(tester, size: const Size(1440, 2600));
      await showSummary(tester);
      final card = tester.widget<SectionCard>(
        find.byKey(const Key('summary-block-personal-USD')),
      );
      expect(card.info, contains('zero or below'));
      expect(card.info, contains('counted in Expenses'));
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('the smallest window at ${scale}x text: long names, many '
          'categories, two currencies, no overflow', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await seed();
        for (var i = 0; i < 8; i++) {
          await add(
            999999999999 + i,
            day: '2026-0${1 + i % 3}-1${i % 9}',
            category:
                'A very long category name that goes on and on for testing $i',
            env: i.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
          );
        }
        await add(999999999999999, currency: 'JPY', day: '2026-03-03');
        await open(tester, size: const Size(1100, 700));
        await showSummary(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('12 MONTHS'));
        await settleApp(tester);
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.byKey(const Key('finance-summary')),
          const Offset(0, -3000),
        );
        await settleApp(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('bills', () {
    late RecurringRepository bills;
    setUp(() => bills = RecurringRepository(db));

    const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);

    Future<String> addBill(
      String name,
      DateTime due, {
      int amount = 120000,
      String currency = 'USD',
      String category = 'Housing',
      LifeEnvironment env = LifeEnvironment.personal,
      MoneyDirection direction = MoneyDirection.expense,
      RecurrenceRule rule = monthly,
      bool subscription = false,
    }) => bills.create(
      environment: env,
      direction: direction,
      name: name,
      amountMinor: amount,
      currency: currency,
      category: category,
      rule: rule,
      firstDue: due,
      isSubscription: subscription,
    );

    Future<void> showBills(WidgetTester tester) async {
      await tester.tap(find.text('BILLS'));
      await settleApp(tester);
    }

    Future<RecurringItem> bill(WidgetTester tester, String id) async =>
        (await tester.runAsync(() => bills.getBill(id)))!;

    String dueText(WidgetTester tester, String id) =>
        tester.widget<Text>(find.byKey(ValueKey('bill-due-$id'))).data!;

    Future<void> focusBill(WidgetTester tester, String id) async {
      final inside = find.descendant(
        of: find.byKey(ValueKey('bill-edit-$id')),
        matching: find.byType(Container),
      );
      Focus.of(tester.element(inside.first)).requestFocus();
      await tester.pump();
    }

    Finder deleteDialog() => find.byKey(const Key('bill-delete-dialog'));

    Future<void> confirmDelete(WidgetTester tester) async {
      expect(deleteDialog(), findsOneWidget);
      await tester.tap(
        find.descendant(of: deleteDialog(), matching: find.text('Delete')),
      );
      await settleApp(tester);
    }

    Finder inGroup(String group, String id) => find.descendant(
      of: find.byKey(ValueKey('bills-group-$group')),
      matching: find.byKey(ValueKey('bill-$id')),
    );

    testWidgets('nothing yet: says what to do; N opens the editor', (
      tester,
    ) async {
      await open(tester);
      await showBills(tester);
      expect(find.byKey(const Key('bills-empty')), findsOneWidget);
      expect(find.textContaining('New bill'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('bill-editor')), findsOneWidget);
      expect(find.text('New bill'), findsWidgets);
    });

    testWidgets('the list: overdue first, due in words, the side when both '
        'are shown; totals per side and currency, never added', (tester) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 12));
      final net = await addBill(
        'Internet',
        today,
        amount: 6000,
        category: 'Utilities',
      );
      final tool = await addBill(
        'Design tool',
        DateTime(2026, 3, 20),
        amount: 2500,
        currency: 'EUR',
        category: 'Software',
        env: LifeEnvironment.work,
        subscription: true,
      );
      final later = await addBill(
        'Insurance',
        DateTime(2026, 6, 1),
        amount: 40000,
        rule: const RecurrenceRule(frequency: RecurrenceFrequency.yearly),
      );
      final gym = await addBill('Gym', DateTime(2026, 3, 1), amount: 3000);
      await bills.setActive(gym, false, today: today);
      await open(tester, size: const Size(1440, 1400));
      await showBills(tester);

      expect(inGroup('overdue', rent), findsOneWidget);
      expect(inGroup('today', net), findsOneWidget);
      expect(inGroup('upcoming', tool), findsOneWidget);
      expect(inGroup('later', later), findsOneWidget);
      expect(inGroup('paused', gym), findsOneWidget);
      expect(dueText(tester, rent), 'overdue by 3 days · Thu 12 Mar');
      expect(dueText(tester, net), 'due today · Sun 15 Mar');
      expect(dueText(tester, tool), 'in 5 days · Fri 20 Mar');
      expect(dueText(tester, gym), 'paused');
      expect(find.text('1,200.00 USD'), findsOneWidget);
      expect(find.text('25.00 EUR'), findsWidgets);
      expect(
        find.textContaining('Software · Every month · subscription'),
        findsOneWidget,
      );
      // Viewing both sides, each row says its side.
      expect(
        find.descendant(
          of: find.byKey(ValueKey('bill-$tool')),
          matching: find.text('Work'),
        ),
        findsOneWidget,
      );
      // Rent twice (12 Mar missed, 12 Apr), Internet once (15 Apr is past
      // the window): never with the euros or the other side.
      expect(
        tileText(tester, 'bills-total-personal-USD-expense'),
        allOf(contains('2,460.00 USD'), contains('3 payments')),
      );
      expect(
        tileText(tester, 'bills-total-work-EUR-expense'),
        allOf(contains('25.00 EUR'), contains('To pay · Work · EUR')),
      );
      expect(
        find.byKey(const Key('bills-total-personal-EUR-expense')),
        findsNothing,
      );

      // One side: only its bills and figures, no side on the rows.
      await tester.tap(find.text('WORK').first);
      await settleApp(tester);
      expect(find.byKey(ValueKey('bill-$rent')), findsNothing);
      expect(find.byKey(ValueKey('bill-$tool')), findsOneWidget);
      expect(
        find.byKey(const Key('bills-total-personal-USD-expense')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey('bill-$tool')),
          matching: find.text('Work'),
        ),
        findsNothing,
      );
    });

    testWidgets('Mark paid records on the due day, not today; Undo takes it '
        'back; the payment shows in the Month view', (tester) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 12));
      await open(tester);
      await showBills(tester);
      await tester.tap(find.byKey(ValueKey('bill-pay-$rent')));
      await settleApp(tester);
      final t = (await live(tester)).single;
      expect(t.day, '2026-03-12');
      expect(t.amountMinor, 120000);
      expect(t.recurringId, rent);
      expect(
        find.textContaining('Recorded Rent: 1,200.00 USD on Thu 12 Mar.'),
        findsOneWidget,
      );
      expect(find.textContaining('Next due Sun 12 Apr'), findsOneWidget);
      expect(dueText(tester, rent), 'in 28 days · Sun 12 Apr');

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await live(tester), isEmpty);
      expect(dueText(tester, rent), 'overdue by 3 days · Thu 12 Mar');

      // Paid again (after the pause that stops a double click), it is an
      // entry of March like any other.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(ValueKey('bill-pay-$rent')));
      await settleApp(tester);
      await tester.tap(find.text('MONTH'));
      await settleApp(tester);
      final paid = (await live(tester)).single;
      expect(find.byKey(ValueKey('finance-tx-${paid.id}')), findsOneWidget);
      expect(
        tileText(tester, 'finance-expenses-personal-USD'),
        contains('1,200.00 USD'),
      );
    });

    testWidgets('Undo after the payment was deleted in the Month view says '
        'why and leaves the bill', (tester) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 12));
      await open(tester);
      await showBills(tester);
      await tester.tap(find.byKey(ValueKey('bill-pay-$rent')));
      await settleApp(tester);
      final paid = (await live(tester)).single;
      await tester.runAsync(() => finance.softDelete(paid.id));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(find.textContaining('changed since'), findsOneWidget);
      expect((await bill(tester, rent)).nextDue, DateTime(2026, 4, 12));
    });

    testWidgets('several payments behind: says how many, and one Mark paid '
        'records the oldest', (tester) async {
      final phone = await addBill('Phone', DateTime(2026, 1, 10), amount: 3000);
      await open(tester);
      await showBills(tester);
      expect(dueText(tester, phone), 'overdue by 64 days · Sat 10 Jan');
      expect(find.byKey(ValueKey('bill-missed-$phone')), findsOneWidget);
      expect(find.text('3 payments missed'), findsOneWidget);
      final pay = tester.widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(ValueKey('bill-pay-$phone')),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      expect(pay.message, contains('Mark paid again for each'));
      await tester.tap(find.byKey(ValueKey('bill-pay-$phone')));
      await settleApp(tester);
      expect((await live(tester)).single.day, '2026-01-10');
      expect(find.textContaining('Still overdue'), findsOneWidget);
      expect(dueText(tester, phone), 'overdue by 33 days · Tue 10 Feb');
      expect(find.text('2 payments missed'), findsOneWidget);
    });

    testWidgets('a double click records one payment; a press after the '
        'pause records the next', (tester) async {
      final phone = await addBill('Phone', DateTime(2026, 1, 10), amount: 3000);
      final rent = await addBill('Rent', DateTime(2026, 3, 12));
      await open(tester);
      await showBills(tester);
      final pay = find.byKey(ValueKey('bill-pay-$phone'));
      await tester.tap(pay);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(pay);
      // The first payment is written (real time for the database, the
      // test's clock barely moving).
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      expect(await live(tester), hasLength(1));
      // Still behind, still under the pointer: a click right after is
      // ignored, and so is one on another bill.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(pay);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(ValueKey('bill-pay-$rent')));
      await settleApp(tester);
      expect((await live(tester)).map((t) => t.day), ['2026-01-10']);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(pay);
      await settleApp(tester);
      expect((await live(tester)).map((t) => t.day).toList()..sort(), [
        '2026-01-10',
        '2026-02-10',
      ]);
    });

    testWidgets('a held Enter on Mark paid records one payment', (
      tester,
    ) async {
      final phone = await addBill('Phone', DateTime(2026, 1, 10), amount: 3000);
      await open(tester);
      await showBills(tester);
      final button = find.byKey(ValueKey('bill-pay-$phone'));
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(seconds: 1));
        await settleApp(tester);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect((await live(tester)).single.day, '2026-01-10');
    });

    testWidgets('Mark paid from the keyboard: the keyboard stays on that '
        "bill's button after it moves", (tester) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 12));
      await addBill('Internet', DateTime(2026, 3, 20), amount: 6000);
      await open(tester);
      await showBills(tester);
      final button = find.byKey(ValueKey('bill-pay-$rent'));
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(inGroup('upcoming', rent), findsOneWidget);
      final focused = FocusManager.instance.primaryFocus!;
      expect(
        find.descendant(
          of: find.byKey(ValueKey('bill-pay-$rent')),
          matching: find.byWidgetPredicate(
            (w) => w is Focus && w.focusNode == focused,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the editor says what to fix; Enter saves a new bill', (
      tester,
    ) async {
      await open(tester);
      await showBills(tester);
      await tester.tap(find.byKey(const Key('bills-new')));
      await settleApp(tester);
      // Enter with nothing typed: the name first.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(find.byKey(const Key('bill-problem')), findsOneWidget);
      expect(find.textContaining('Give the bill a name'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('bill-name')), 'Internet');
      await tester.enterText(find.byKey(const Key('bill-amount')), '60.5');
      await settleApp(tester);
      expect(find.text('Saves as 60.50 USD, every month'), findsOneWidget);
      // Viewing both sides: it asks which.
      await tester.tap(find.byKey(const Key('bill-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('bill-environment-missing')), findsOneWidget);
      await tester.tap(find.text('Personal').last);
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('bill-every')), '0');
      await tester.tap(find.byKey(const Key('bill-save')));
      await settleApp(tester);
      expect(find.textContaining('1 to 99'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('bill-every')), '3');
      await tester.tap(find.byKey(const Key('bill-subscription')));
      await tester.enterText(find.byKey(const Key('bill-amount')), '60.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(find.byKey(const Key('bill-editor')), findsNothing);
      final b = (await tester.runAsync(
        () => bills.watchActive(null).first,
      ))!.single;
      expect(b.name, 'Internet');
      expect(b.amountMinor, 6050);
      expect(b.nextDue, today);
      expect(b.isSubscription, isTrue);
      expect(
        RecurrenceRule.decode(b.recurrence),
        const RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
          interval: 3,
        ),
      );
      expect(
        find.textContaining('Added Internet: 60.50 USD, every 3 months'),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('bill-${b.id}')), findsOneWidget);
    });

    testWidgets('Enter on a row edits it; Escape asks before discarding', (
      tester,
    ) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 20));
      await open(tester);
      await showBills(tester);
      await focusBill(tester, rent);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.text('Edit bill'), findsOneWidget);
      expect(find.text('1200.00'), findsOneWidget);
      expect(find.text('Next due'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('bill-name')), 'Flat rent');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await settleApp(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
      expect(find.byKey(const Key('bill-editor')), findsNothing);
      expect((await bill(tester, rent)).name, 'Flat rent');
      expect(find.text('Flat rent'), findsOneWidget);
    });

    testWidgets('Delete removes a bill with Undo; pause and resume', (
      tester,
    ) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 20));
      final gym = await addBill('Gym', DateTime(2026, 3, 1), amount: 3000);
      await open(tester);
      await showBills(tester);
      await focusBill(tester, rent);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await confirmDelete(tester);
      expect(find.byKey(ValueKey('bill-$rent')), findsNothing);
      expect(find.textContaining('Deleted Rent'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(find.byKey(ValueKey('bill-$rent')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('bill-menu-$gym')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('bill-menu-pause')));
      await settleApp(tester);
      expect(inGroup('paused', gym), findsOneWidget);
      expect(find.byKey(ValueKey('bill-pay-$gym')), findsNothing);
      await tester.tap(find.byKey(ValueKey('bill-menu-$gym')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('bill-menu-resume')));
      await settleApp(tester);
      // Its date passed while paused: the next one from today.
      expect(inGroup('upcoming', gym), findsOneWidget);
      expect(
        find.textContaining('Resumed Gym: next due Wed 1 Apr'),
        findsOneWidget,
      );
      // After a keyboard delete, N still adds.
      await focusBill(tester, gym);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await confirmDelete(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('bill-editor')), findsOneWidget);
    });

    testWidgets('deleting asks first: Cancel and Escape delete nothing; '
        'confirming deletes and Undo brings it back', (tester) async {
      final rent = await addBill('Rent', DateTime(2026, 3, 20));
      await open(tester);
      await showBills(tester);
      await tester.tap(find.byKey(ValueKey('bill-menu-$rent')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('bill-menu-delete')));
      await settleApp(tester);
      expect(
        find.descendant(
          of: deleteDialog(),
          matching: find.text('Delete Rent?'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('stay in the Month view'), findsOneWidget);
      expect(find.textContaining('can’t be restored'), findsOneWidget);
      // The safe choice has the keyboard: Enter cancels.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(deleteDialog(), findsNothing);
      expect(find.byKey(ValueKey('bill-$rent')), findsOneWidget);

      await focusBill(tester, rent);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(deleteDialog(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await tester.tap(
        find.descendant(of: deleteDialog(), matching: find.text('Cancel')),
      );
      await settleApp(tester);
      expect((await bill(tester, rent)).deletedAt, isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settleApp(tester);
      await confirmDelete(tester);
      expect((await bill(tester, rent)).deletedAt, isNotNull);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await bill(tester, rent)).deletedAt, isNull);
      expect(find.byKey(ValueKey('bill-$rent')), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('the delete question fits the smallest window at ${scale}x '
          'text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final id = await addBill(
          'A very long bill name that goes on and on for testing the dialog',
          DateTime(2026, 3, 20),
        );
        await open(tester, size: const Size(1100, 700));
        await showBills(tester);
        await focusBill(tester, id);
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await settleApp(tester);
        expect(deleteDialog(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('loading state', (tester) async {
      await open(
        tester,
        overrides: [
          billsOverviewProvider.overrideWith(
            (ref) => StreamController<BillsOverview>().stream,
          ),
        ],
      );
      await tester.tap(find.text('BILLS'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.descendant(
          of: find.byKey(const Key('finance-bills-view')),
          matching: find.byType(LoadingState),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an error says what happened and Try again recovers', (
      tester,
    ) async {
      var calls = 0;
      await open(
        tester,
        overrides: [
          billsOverviewProvider.overrideWith((ref) {
            calls++;
            if (calls == 1) {
              return Stream<BillsOverview>.error(
                StateError('the database file is locked'),
              );
            }
            return Stream.value(upcomingBills(const [], today));
          }),
        ],
      );
      await showBills(tester);
      expect(find.byKey(const Key('bills-error')), findsOneWidget);
      expect(find.textContaining('Couldn’t load your bills'), findsOneWidget);
      expect(find.textContaining('database file is locked'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await settleApp(tester);
      expect(find.byKey(const Key('bills-empty')), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('the smallest window at ${scale}x text: long names, many '
          'bills, two currencies, the editor, no overflow', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (var i = 0; i < 12; i++) {
          await addBill(
            'A very long bill name that goes on and on for testing $i',
            DateTime(2026, 2 + i % 3, 1 + i * 2),
            amount: 999999999999 + i,
            currency: i % 4 == 0 ? 'EUR' : 'USD',
            category: 'A long category name for testing the row $i',
            env: i.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
            direction: i % 5 == 0
                ? MoneyDirection.income
                : MoneyDirection.expense,
            subscription: i % 3 == 0,
          );
        }
        final paused = await addBill('Paused one', DateTime(2026, 3, 2));
        await bills.setActive(paused, false, today: today);
        await open(tester, size: const Size(1100, 700));
        await showBills(tester);
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.byKey(const Key('bills-list')),
          const Offset(0, -4000),
        );
        await settleApp(tester);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await settleApp(tester);
        await tester.enterText(
          find.byKey(const Key('bill-name')),
          'A very long bill name that goes on and on',
        );
        await tester.tap(find.byKey(const Key('bill-save')));
        await settleApp(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
