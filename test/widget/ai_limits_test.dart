import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/settings/sections/ai_section.dart';

import '../helpers/app_harness.dart';
import '../helpers/fake_ai_http.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FakeAiHttp api;
  // A fixed day, so the month never depends on when the tests run.
  final today = DateTime(2027, 1, 20);
  final economy = AiModelDefaults.models.first;
  const balanced = AiModelDefaults.defaultModel;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_ai_limits_test');
    api = FakeAiHttp();
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(aiEnabled: true),
    Size size = const Size(1440, 900),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings,
    size: size,
    location: '/settings?tab=ai',
    aiHttp: api.client,
    overrides: [todayProvider.overrideWithValue(today)],
  );

  Finder byKey(String k) => find.byKey(Key(k));
  AppSettings settingsOf(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(AiSection)),
  ).read(settingsProvider);
  TextField field(WidgetTester tester, String key) =>
      tester.widget<TextField>(byKey(key));

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.ensureVisible(byKey(key));
    await tester.tap(byKey(key));
    await tester.enterText(byKey(key), text);
    await tester.pump();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
  }

  Future<void> spend(DateTime at, int micros, {String? status}) async {
    await db
        .into(db.aiUsage)
        .insert(
          AiUsageCompanion.insert(
            model: balanced.id,
            feature: 'chat',
            costMicros: Value(micros),
            status: Value(status ?? AiUsageStatus.ok),
            createdAt: Value(at),
          ),
        );
  }

  testWidgets('everything waits for Use AI; the spend shows either way', (
    tester,
  ) async {
    await open(tester, settings: const AppSettings());
    for (final k in ['ai-warn-at', 'ai-stop-at', 'ai-max-output']) {
      expect(field(tester, k).enabled, isFalse, reason: k);
    }
    await tester.ensureVisible(byKey('ai-model-${economy.id}'));
    await tester.tap(byKey('ai-model-${economy.id}'));
    await settleApp(tester);
    expect(settingsOf(tester).aiModelId, isNull);
    expect(byKey('ai-month-spend'), findsOneWidget);

    await tester.ensureVisible(byKey('ai-enabled'));
    await tester.tap(
      find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
    );
    await settleApp(tester);
    expect(field(tester, 'ai-stop-at').enabled, isTrue);
    expect(api.requests, isEmpty);
  });

  testWidgets('the balanced model is chosen until another is picked', (
    tester,
  ) async {
    await open(tester);
    bool selected(AiModel m) => tester
        .widget<Semantics>(
          find.descendant(
            of: byKey('ai-model-${m.id}'),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.inMutuallyExclusiveGroup ?? false),
            ),
          ),
        )
        .properties
        .selected!;
    expect(selected(balanced), isTrue);
    expect(selected(economy), isFalse);
    await tester.ensureVisible(byKey('ai-model-${economy.id}'));
    await tester.tap(byKey('ai-model-${economy.id}'));
    await settleApp(tester);
    expect(settingsOf(tester).aiModelId, economy.id);
    expect(find.text('JARVIS will use ${economy.name}.'), findsOneWidget);
    expect(api.requests, isEmpty);
  });

  testWidgets('a model can be picked from the keyboard', (tester) async {
    await open(tester);
    final best = AiModelDefaults.models.last;
    await tester.ensureVisible(byKey('ai-model-${best.id}'));
    final focus = Focus.of(
      tester.element(
        find.descendant(
          of: byKey('ai-model-${best.id}'),
          matching: find.byType(Row),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(settingsOf(tester).aiModelId, best.id);
  });

  testWidgets(r'the stop amount can never go above $50', (tester) async {
    await open(tester);
    await type(tester, 'ai-stop-at', '60');
    expect(find.text(r'At most $50.00'), findsOneWidget);
    await submit(tester);
    expect(settingsOf(tester).aiStopAtCents, 5000);

    await type(tester, 'ai-stop-at', '50.01');
    await submit(tester);
    expect(settingsOf(tester).aiStopAtCents, 5000);

    // Lowering it below the warning moves the warning under it.
    await type(tester, 'ai-stop-at', '30');
    await submit(tester);
    expect(settingsOf(tester).aiStopAtCents, 3000);
    expect(settingsOf(tester).aiWarnAtCents, 2400);
    expect(find.textContaining(r'warning moved to $24.00'), findsOneWidget);
    expect(field(tester, 'ai-warn-at').controller!.text, '24.00');
  });

  testWidgets('a warn amount at or above the stop amount is refused', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'ai-warn-at', '50');
    expect(find.text(r'Below the stop amount ($50.00)'), findsOneWidget);
    await submit(tester);
    expect(settingsOf(tester).aiWarnAtCents, 4000);

    await type(tester, 'ai-warn-at', '45.50');
    await submit(tester);
    expect(settingsOf(tester).aiWarnAtCents, 4550);
    expect(find.text(r'A warning comes at $45.50 a month.'), findsOneWidget);
  });

  testWidgets('reply length and timeout save in range only', (tester) async {
    await open(tester);
    await type(tester, 'ai-max-output', '100');
    expect(find.textContaining('Whole tokens'), findsOneWidget);
    await submit(tester);
    expect(settingsOf(tester).aiMaxOutputTokens, 8192);
    await type(tester, 'ai-max-output', '2000');
    await submit(tester);
    expect(settingsOf(tester).aiMaxOutputTokens, 2000);

    await type(tester, 'ai-timeout', '90');
    await submit(tester);
    expect(settingsOf(tester).aiTimeoutSeconds, 90);
  });

  testWidgets('the month so far counts this month only, running requests '
      'at their most', (tester) async {
    await tester.runAsync(() async {
      await spend(DateTime(2026, 12, 31, 23, 59), 9000000); // last month
      await spend(DateTime(2027, 1, 2, 9), 12000000);
      await spend(DateTime(2027, 1, 19, 18), 300001); // part of a cent
      await spend(
        DateTime(2027, 1, 20, 8),
        30000000,
        status: AiUsageStatus.pending,
      );
    });
    await open(tester);
    final text = tester.widget<RichText>(
      find.descendant(
        of: byKey('ai-month-spend'),
        matching: find.byType(RichText),
      ),
    );
    expect(text.text.toPlainText(), r'$42.31 of $50.00');
    final meter = tester.widget<LinearProgressIndicator>(
      byKey('ai-month-meter'),
    );
    expect(meter.value, closeTo(42.300001 / 50, 0.0001));
  });

  testWidgets('a price can be corrected and reset', (tester) async {
    await open(tester);
    expect(byKey('ai-price-${balanced.id}-input'), findsNothing);
    await tester.ensureVisible(byKey('ai-prices-toggle'));
    await tester.tap(byKey('ai-prices-toggle'));
    await settleApp(tester);
    final input = 'ai-price-${balanced.id}-input';
    expect(field(tester, input).controller!.text, '2.00');

    await type(tester, input, '2.25');
    await submit(tester);
    expect(
      settingsOf(tester).aiPriceOverrides[balanced.id],
      balanced.prices.copyWith(input: 2250000),
    );
    expect(find.text('Corrected'), findsOneWidget);

    await tester.ensureVisible(byKey('ai-prices-reset-${balanced.id}'));
    await tester.tap(byKey('ai-prices-reset-${balanced.id}'));
    await settleApp(tester);
    expect(settingsOf(tester).aiPriceOverrides, isEmpty);
    expect(field(tester, input).controller!.text, '2.00');
  });

  group('fits', () {
    for (final (scale, size) in [
      (1.0, const Size(1100, 700)),
      (2.0, const Size(1100, 700)),
    ]) {
      testWidgets('at text size x$scale in 1100x700, prices open, a field '
          'refused', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.runAsync(() => spend(DateTime(2027, 1, 10), 47000000));
        await open(
          tester,
          size: size,
          settings: AppSettings(
            aiEnabled: true,
            aiPriceOverrides: {economy.id: economy.prices},
          ),
        );
        await tester.ensureVisible(byKey('ai-prices-toggle'));
        await tester.tap(byKey('ai-prices-toggle'));
        await settleApp(tester);
        await type(tester, 'ai-stop-at', '75');
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(byKey('ai-prices-reset-${economy.id}'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
