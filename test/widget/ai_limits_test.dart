import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/budget_guard.dart';
import 'package:personal_os/features/assistant/application/ai_budget.dart';
import 'package:personal_os/features/settings/sections/ai_section.dart';

import '../helpers/app_harness.dart';
import '../helpers/fake_ai_http.dart';
import '../helpers/test_db.dart';

/// Counts the settings it saves, and fails the next [failures] saves the
/// way a full or locked disk would.
class _CountingSettingsRepository extends SettingsRepository {
  _CountingSettingsRepository(super.db);

  final saved = <AppSettings>[];
  int failures = 0;

  /// How long each save takes, so the screen can redraw in the middle.
  Duration delay = Duration.zero;

  @override
  Future<void> save(AppSettings settings) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (failures > 0) {
      failures--;
      throw const FileSystemException('disk full (made up)');
    }
    saved.add(settings);
    await super.save(settings);
  }
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FakeAiHttp api;
  late _CountingSettingsRepository repo;
  // A fixed day, so the month never depends on when the tests run.
  final today = DateTime(2027, 1, 20);
  final now = DateTime(2027, 1, 20, 10, 15);
  final economy = AiModelDefaults.models.first;
  const balanced = AiModelDefaults.defaultModel;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_ai_limits_test');
    api = FakeAiHttp();
    repo = _CountingSettingsRepository(db);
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
    overrides: [
      todayProvider.overrideWithValue(today),
      nowProvider.overrideWithValue(now),
      settingsRepositoryProvider.overrideWithValue(repo),
    ],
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

  group('spend dated after today (the PC clock was ahead)', () {
    const line =
        r'Includes $2.50 recorded with a date after today (the PC clock was '
        'ahead).';

    Future<List<DateTime>> dates(WidgetTester tester) async => (await tester
        .runAsync(() => db.select(db.aiUsage).map((u) => u.createdAt).get()))!;

    testWidgets('shows only when there is some', (tester) async {
      await tester.runAsync(() => spend(DateTime(2027, 1, 20, 9), 1000000));
      await open(tester);
      expect(byKey('ai-future-spend'), findsNothing);
      expect(byKey('ai-future-move'), findsNothing);
    });

    testWidgets('says how much, and Move to today dates it now after asking', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await spend(DateTime(2027, 1, 10), 1000000);
        await spend(DateTime(2027, 2, 3, 8), 2500000);
      });
      await open(tester);
      expect(find.text(line), findsOneWidget);
      expect(find.textContaining(r'$3.50 of $50.00'), findsOneWidget);

      // Cancel changes nothing.
      await tester.ensureVisible(byKey('ai-future-move'));
      await tester.tap(byKey('ai-future-move'));
      await settleApp(tester);
      expect(find.text('Move this spend to today?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleApp(tester);
      expect(await dates(tester), contains(DateTime(2027, 2, 3, 8)));

      await tester.tap(byKey('ai-future-move'));
      await settleApp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Move to today'));
      await settleApp(tester);
      expect(
        find.text(
          r'Moved $2.50 to today. It counts this month and stops counting '
          'from next month.',
        ),
        findsOneWidget,
      );
      expect(await dates(tester), [DateTime(2027, 1, 10), now]);
      expect(byKey('ai-future-spend'), findsNothing);
      // Still counted this month.
      expect(find.textContaining(r'$3.50 of $50.00'), findsOneWidget);
    });

    testWidgets('works from the keyboard and leaves focus on the next field', (
      tester,
    ) async {
      await tester.runAsync(() => spend(DateTime(2027, 3, 1), 2500000));
      await open(tester);
      await tester.ensureVisible(byKey('ai-future-move'));
      Focus.of(
        tester.element(
          find.descendant(
            of: byKey('ai-future-move'),
            matching: find.text('Move to today'),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      // The confirm button has the keyboard.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(await dates(tester), [now]);
      expect(byKey('ai-future-spend'), findsNothing);
      expect(field(tester, 'ai-warn-at').focusNode!.hasFocus, isTrue);
    });

    testWidgets('a failed move says what to do', (tester) async {
      await tester.runAsync(() => spend(DateTime(2027, 3, 1), 2500000));
      await open(tester);
      await tester.runAsync(
        () => db.customStatement(
          'CREATE TRIGGER no_moves BEFORE UPDATE ON ai_usage '
          "BEGIN SELECT RAISE(ABORT, 'disk full (made up)'); END",
        ),
      );
      await tester.ensureVisible(byKey('ai-future-move'));
      await tester.tap(byKey('ai-future-move'));
      await settleApp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Move to today'));
      await settleApp(tester);
      expect(find.textContaining("Couldn't change the dates"), findsOneWidget);
      expect(find.text(line), findsOneWidget);
    });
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

  testWidgets('leaving a field saves it', (tester) async {
    await open(tester);
    await type(tester, 'ai-timeout', '90');
    expect(repo.saved, isEmpty);
    // Moving on to another field is leaving this one.
    await tester.tap(byKey('ai-max-output'));
    await settleApp(tester);
    expect(settingsOf(tester).aiTimeoutSeconds, 90);
    expect(repo.saved.single.aiTimeoutSeconds, 90);
  });

  testWidgets('Enter and then leaving the field saves once', (tester) async {
    await open(tester);
    await type(tester, 'ai-max-output', '2000');
    await submit(tester);
    await tester.tap(byKey('ai-timeout'));
    await settleApp(tester);
    expect(repo.saved, hasLength(1));
    expect(repo.saved.single.aiMaxOutputTokens, 2000);
  });

  testWidgets('a failed save says so on the field and can be retried', (
    tester,
  ) async {
    await open(tester);
    repo.failures = 1;
    await type(tester, 'ai-stop-at', '30');
    await submit(tester);
    // Nothing with the new amount is stored (what was stored may be
    // written back while the setting is put back).
    expect(repo.saved.map((s) => s.aiStopAtCents), everyElement(5000));
    expect(find.textContaining("Couldn't save that change"), findsOneWidget);
    expect(find.text('Not saved. Press Enter to try again.'), findsOneWidget);

    // Enter again tries again, and this time it's saved.
    await submit(tester);
    expect(repo.saved.last.aiStopAtCents, 3000);
    expect(find.text('Not saved. Press Enter to try again.'), findsNothing);
    final stored = await tester.runAsync(() => SettingsRepository(db).load());
    expect(stored!.aiStopAtCents, 3000);
  });

  group('after a failed save, the setting in force is the stored one', () {
    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AiSection)));
    const notSaved = 'Not saved. Press Enter to try again.';

    testWidgets('a raise that failed lets the guard allow nothing more', (
      tester,
    ) async {
      await open(
        tester,
        settings: const AppSettings(
          aiEnabled: true,
          aiWarnAtCents: 1500,
          aiStopAtCents: 2000,
        ),
      );
      repo.failures = 1;
      await type(tester, 'ai-stop-at', '50');
      await submit(tester);
      expect(repo.saved.map((s) => s.aiStopAtCents), everyElement(2000));
      expect(find.text(notSaved), findsOneWidget);
      // The field still holds what was typed, to try again.
      expect(field(tester, 'ai-stop-at').controller!.text, '50');

      final c = containerOf(tester);
      expect(c.read(settingsProvider).aiStopAtCents, 2000);
      expect(c.read(aiLimitsProvider).stopAtCents, 2000);
      // The guard, with $19 spent, refuses a request that could cost $2.
      final check = checkBudget(
        spentMicros: 19000000,
        pendingMicros: 0,
        nextCostMicros: 2000000,
        limits: c.read(aiLimitsProvider),
        now: today,
      );
      expect(check.allowed, isFalse);
      // The meter counts against the stored stop too.
      expect(find.textContaining(r'of $20.00'), findsOneWidget);
    });

    testWidgets('a cut that failed is not saved later by another setting', (
      tester,
    ) async {
      await open(tester);
      repo.failures = 1;
      await type(tester, 'ai-stop-at', '20');
      await submit(tester);
      final c = containerOf(tester);
      expect(c.read(aiLimitsProvider).stopAtCents, 5000);
      expect(find.text(notSaved), findsOneWidget);

      // Any other setting saved afterwards writes the stored stop amount.
      await tester.runAsync(
        () => c
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(aiTimeoutSeconds: 90)),
      );
      await settleApp(tester);
      expect(repo.saved.map((s) => s.aiStopAtCents), everyElement(5000));
      expect(repo.saved.last.aiTimeoutSeconds, 90);
      expect(find.text(notSaved), findsOneWidget);

      // Enter tries the cut again, and this time it holds.
      await submit(tester);
      expect(repo.saved.last.aiStopAtCents, 2000);
      expect(c.read(aiLimitsProvider).stopAtCents, 2000);
      expect(find.text(notSaved), findsNothing);
    });

    testWidgets('a slow save that fails keeps the typed value on the field', (
      tester,
    ) async {
      await open(tester);
      // Slower than a frame, so the screen redraws with the new amount and
      // again with the stored one before the save reports back.
      repo
        ..delay = const Duration(milliseconds: 30)
        ..failures = 1;
      await type(tester, 'ai-stop-at', '30');
      await submit(tester);
      final c = containerOf(tester);
      expect(c.read(aiLimitsProvider).stopAtCents, 5000);
      expect(find.text(notSaved), findsOneWidget);
      expect(field(tester, 'ai-stop-at').controller!.text, '30');

      await submit(tester);
      expect(c.read(aiLimitsProvider).stopAtCents, 3000);
      expect(repo.saved.last.aiStopAtCents, 3000);
      expect(find.text(notSaved), findsNothing);
    });

    testWidgets('a model or price that failed to save is not in force', (
      tester,
    ) async {
      await open(tester);
      final c = containerOf(tester);
      // The disk stays full: every save in this test fails.
      repo.failures = 1000;
      await tester.ensureVisible(byKey('ai-model-${economy.id}'));
      await tester.tap(byKey('ai-model-${economy.id}'));
      await settleApp(tester);
      expect(c.read(aiModelProvider).id, balanced.id);
      expect(c.read(settingsProvider).aiModelId, isNull);

      await tester.ensureVisible(byKey('ai-prices-toggle'));
      await tester.tap(byKey('ai-prices-toggle'));
      await settleApp(tester);
      await type(tester, 'ai-price-${balanced.id}-input', '4');
      await submit(tester);
      expect(c.read(settingsProvider).aiPriceOverrides, isEmpty);
      expect(find.text(notSaved), findsOneWidget);
      expect(find.text('Corrected'), findsNothing);

      await type(tester, 'ai-timeout', '90');
      await submit(tester);
      expect(
        c.read(settingsProvider).aiTimeoutSeconds,
        defaultAiTimeoutSeconds,
      );
      await type(tester, 'ai-max-output', '2000');
      await submit(tester);
      expect(
        c.read(settingsProvider).aiMaxOutputTokens,
        defaultAiMaxOutputTokens,
      );
      expect(repo.saved, isEmpty);
    });

    testWidgets('a Use AI switch that failed to save stays as stored', (
      tester,
    ) async {
      await open(tester);
      repo.failures = 1;
      await tester.ensureVisible(byKey('ai-enabled'));
      await tester.tap(
        find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
      );
      await settleApp(tester);
      expect(containerOf(tester).read(settingsProvider).aiEnabled, isTrue);
      expect(find.textContaining("Couldn't save that change"), findsOneWidget);
    });
  });

  testWidgets('a price correction below the list price is refused on the '
      'field', (tester) async {
    await open(tester);
    await tester.ensureVisible(byKey('ai-prices-toggle'));
    await tester.tap(byKey('ai-prices-toggle'));
    await settleApp(tester);
    final output = 'ai-price-${balanced.id}-output';
    expect(field(tester, output).controller!.text, '10.00');

    // A slip: $1 typed for $10.
    await type(tester, output, '1');
    const refusal =
        r"Can't be lower than the built-in price ($10.00). Corrections can "
        'only raise a price.';
    expect(find.text(refusal), findsOneWidget);
    await submit(tester);
    expect(settingsOf(tester).aiPriceOverrides, isEmpty);
    expect(repo.saved, isEmpty);
    expect(find.text('List price'), findsWidgets);

    await type(tester, output, '12');
    await submit(tester);
    expect(settingsOf(tester).aiPriceOverrides[balanced.id]!.output, 12000000);
  });

  group('the month meter says when a limit is reached', () {
    for (final (micros, words) in [
      (41000000, 'Warning reached'),
      (50000000, 'Limit reached'),
    ]) {
      testWidgets(words, (tester) async {
        await tester.runAsync(() => spend(DateTime(2027, 1, 10), micros));
        await open(tester);
        expect(byKey('ai-month-status'), findsOneWidget);
        expect(find.text(words), findsOneWidget);
        expect(
          tester.getSemantics(byKey('ai-month-meter-semantics')).label,
          contains(words),
        );
      });
    }

    testWidgets('below the warning, no words', (tester) async {
      await tester.runAsync(() => spend(DateTime(2027, 1, 10), 1000000));
      await open(tester);
      expect(byKey('ai-month-status'), findsNothing);
    });
  });

  testWidgets('the advanced model can be picked', (tester) async {
    await open(tester);
    final opus = AiModelDefaults.byId('claude-opus-5-6')!;
    await tester.ensureVisible(byKey('ai-model-${opus.id}'));
    await tester.tap(byKey('ai-model-${opus.id}'));
    await settleApp(tester);
    expect(settingsOf(tester).aiModelId, opus.id);
    expect(find.text('Advanced'), findsOneWidget);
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
        await tester.runAsync(() async {
          await spend(DateTime(2027, 1, 10), 47000000);
          // Dated after today: the line under the meter shows too.
          await spend(DateTime(2027, 2, 14), 1234567);
        });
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
        expect(byKey('ai-future-move'), findsOneWidget);
        await type(tester, 'ai-stop-at', '75');
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(byKey('ai-prices-reset-${economy.id}'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
