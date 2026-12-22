import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';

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
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    settings: settings,
    location: '/finance',
    overrides: [todayProvider.overrideWithValue(today)],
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
    expect(tileText(tester, 'finance-income-EUR'), contains('0.00 EUR'));
    expect(tileText(tester, 'finance-net-EUR'), contains('0.00 EUR'));
  });

  testWidgets('N adds one; viewing both sides, it asks which', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-editor')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('finance-amount')), '1,250.5');
    await tester.enterText(find.byKey(const Key('finance-category')), 'Rent');
    await tester.tap(find.byKey(const Key('finance-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('finance-problem')), findsOneWidget);
    expect(find.textContaining('Work or Personal'), findsOneWidget);
    expect(await live(tester), isEmpty);

    await tester.tap(find.text('Personal').last);
    await settleApp(tester);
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
    expect(tileText(tester, 'finance-expenses-USD'), contains('1,250.50 USD'));
    expect(tileText(tester, 'finance-net-USD'), contains('-1,250.50 USD'));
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
    expect(tileText(tester, 'finance-expenses-USD'), contains('10.00 USD'));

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
    expect(tileText(tester, 'finance-income-USD'), contains('20.00 USD'));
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
    expect(tileText(tester, 'finance-expenses-USD'), contains('7.00 USD'));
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
    expect(find.byKey(const Key('finance-summary-USD')), findsOneWidget);
    expect(find.byKey(const Key('finance-summary-EUR')), findsOneWidget);
    expect(tileText(tester, 'finance-income-USD'), contains('Income · USD'));
    expect(tileText(tester, 'finance-net-USD'), contains('75.00 USD'));
    expect(tileText(tester, 'finance-expenses-EUR'), contains('40.00 EUR'));
    expect(tileText(tester, 'finance-net-EUR'), contains('-40.00 EUR'));
    // USD (the default) leads.
    expect(
      tester.getTopLeft(find.byKey(const Key('finance-summary-USD'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('finance-summary-EUR'))).dy,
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
    expect(find.byKey(const Key('finance-discard')), findsOneWidget);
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
    await tester.tap(find.byKey(const Key('finance-discard-confirm')));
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
    await tester.enterText(find.byKey(const Key('finance-category')), 'gr');
    await settleApp(tester);
    expect(find.text('Groceries'), findsWidgets);
    expect(find.text('Gifts'), findsNothing);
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
    expect(find.byKey(const Key('finance-problem')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+number opens Finance when it has a number', (tester) async {
    final main = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList();
    final index = main.indexWhere((s) => s.id == 'finance');
    expect(index, main.length - 1, reason: 'last of the main group');
    if (index >= 9) return; // no Ctrl+number left for it
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/tasks',
      overrides: [todayProvider.overrideWithValue(today)],
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(
      LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + index),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('finance-new')), findsOneWidget);
  });
}
