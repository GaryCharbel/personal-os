import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/ai_failed_save.dart';

void main() {
  group('the model table', () {
    test('has one model per tier, the balanced one the default', () {
      expect(AiModelDefaults.models.map((m) => m.tier), [
        AiTier.economy,
        AiTier.balanced,
        AiTier.advanced,
        AiTier.best,
      ]);
      expect(AiModelDefaults.defaultModel.tier, AiTier.balanced);
      expect(
        AiModelDefaults.models.map((m) => m.id).toSet(),
        hasLength(AiModelDefaults.models.length),
      );
    });

    test('every price is a positive whole number of micro-dollars', () {
      for (final m in AiModelDefaults.models) {
        for (final p in [m.prices, ?m.longPrompt?.prices]) {
          for (final v in [p.input, p.output, p.cacheWrite, p.cacheRead]) {
            expect(v, greaterThan(0), reason: m.id);
          }
          // A cache read is cheaper than a plain input token, a write dearer.
          expect(p.cacheRead, lessThan(p.input), reason: m.id);
          expect(p.cacheWrite, greaterThan(p.input), reason: m.id);
        }
      }
    });

    test('an unknown or missing id resolves to the default', () {
      expect(AiModelDefaults.resolve(null), AiModelDefaults.defaultModel);
      expect(
        AiModelDefaults.resolve('no-such-model'),
        AiModelDefaults.defaultModel,
      );
      final best = AiModelDefaults.models.last;
      expect(AiModelDefaults.resolve(best.id), best);
    });

    test('the advanced model is Opus 5.6 at its list prices', () {
      final opus = AiModelDefaults.byId('claude-opus-5-6')!;
      expect(opus.tier, AiTier.advanced);
      expect(opus.tier.label, 'Advanced');
      expect(opus.longPrompt, isNull);
      expect(
        opus.prices,
        const ModelPrices(
          input: 4000000,
          output: 20000000,
          cacheWrite: 5000000,
          cacheRead: 200000,
        ),
      );
      expect(AiModelDefaults.defaultModel.id, isNot(opus.id));
    });

    test('the scan below catches model ids old and new, and prices', () {
      for (final line in [
        "const m = 'claude-sonnet-5-6';",
        "const m = 'claude-3-5-sonnet-20241022';",
        "const m = 'claude-3-opus-latest';",
        "const m = 'claude-2.1';",
        "const m = 'claude-instant-1.2';",
        'const inputPrice = 3000000;',
        'final pricePerMillion = 15_000_000;',
        r'// Sonnet costs $3 per million tokens in',
        'const p = ModelPrices(input: 1, output: 1, cacheWrite: 1, '
            'cacheRead: 1);',
      ]) {
        expect(_modelIdOrPrice(line), isTrue, reason: line);
      }
      for (final line in [
        "'Prices must be above \\\$0 and at most '",
        'final million = BigInt.from(1000000);',
        "label: 'Claude settings'",
        'int get stopMicros => stopAtCents * 10000;',
      ]) {
        expect(_modelIdOrPrice(line), isFalse, reason: line);
      }
      // A constructor call spread over several lines is still one.
      for (final source in [
        'const p = ModelPrices(input: 1, output: 1, cacheWrite: 1, '
            'cacheRead: 1);',
        'final p = ModelPrices(\n  input: 3000000,\n  output: 15000000,\n'
            '  cacheWrite: 3750000,\n  cacheRead: 300000,\n);',
        'return ModelPrices (\n  input: a,\n);',
      ]) {
        expect(_constructsPrices(source), isTrue, reason: source);
      }
      for (final source in [
        'final p = list.copyWith(input: 2);',
        'final p = ModelPrices.fromJson(json);',
        'final ModelPrices p = effectivePrices(model);',
      ]) {
        expect(_constructsPrices(source), isFalse, reason: source);
      }
    });

    test('no other file in lib/ names a model id or writes down a price', () {
      final offenders = <String>[];
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final path = f.path.replaceAll(r'\', '/');
        if (path.endsWith('domain/models/ai_model_defaults.dart')) continue;
        final source = f.readAsStringSync();
        for (final (i, line) in source.split('\n').indexed) {
          if (_modelIdOrPrice(line)) offenders.add('$path:${i + 1}: $line');
        }
        // The whole file, so a call spread over several lines is caught.
        if (_constructsPrices(source)) {
          offenders.add('$path: builds ModelPrices( itself');
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('stored AI settings', () {
    test('settings saved before these fields existed load the defaults', () {
      final old = const AppSettings(userName: 'Alex Doe').toJson()
        ..remove('aiModelId')
        ..remove('aiWarnAtCents')
        ..remove('aiStopAtCents')
        ..remove('aiMaxOutputTokens')
        ..remove('aiTimeoutSeconds')
        ..remove('aiPriceOverrides');
      final s = AppSettings.fromJson(old);
      expect(s.userName, 'Alex Doe');
      expect(s.aiModelId, isNull);
      expect(s.aiWarnAtCents, 4000);
      expect(s.aiStopAtCents, 5000);
      expect(s.aiMaxOutputTokens, defaultAiMaxOutputTokens);
      expect(s.aiTimeoutSeconds, defaultAiTimeoutSeconds);
      expect(s.aiPriceOverrides, isEmpty);
    });

    test('chosen values survive a save and a load', () {
      final model = AiModelDefaults.models.first;
      const prices = ModelPrices(
        input: 110000,
        output: 550000,
        cacheWrite: 137500,
        cacheRead: 11000,
      );
      final saved = AppSettings(
        aiModelId: model.id,
        aiWarnAtCents: 1500,
        aiStopAtCents: 2500,
        aiMaxOutputTokens: 2000,
        aiTimeoutSeconds: 120,
        aiPriceOverrides: {model.id: prices},
      );
      final loaded = AppSettings.fromJson(saved.toJson());
      expect(loaded.aiModelId, model.id);
      expect(loaded.aiWarnAtCents, 1500);
      expect(loaded.aiStopAtCents, 2500);
      expect(loaded.aiMaxOutputTokens, 2000);
      expect(loaded.aiTimeoutSeconds, 120);
      expect(loaded.aiPriceOverrides, {model.id: prices});
    });

    test('bad stored values fall back one by one, keeping everything else', () {
      final json =
          const AppSettings(userName: 'Alex Doe', aiEnabled: true).toJson()
            ..['aiModelId'] = 'retired-model'
            ..['aiStopAtCents'] =
                900000 // above the $50 cap
            ..['aiWarnAtCents'] = 'lots'
            ..['aiMaxOutputTokens'] = -1
            ..['aiTimeoutSeconds'] = 1.5
            ..['aiPriceOverrides'] = {
              AiModelDefaults.models.first.id: {'input': 'x'},
              'unknown-model': {
                'input': 1,
                'output': 1,
                'cacheWrite': 1,
                'cacheRead': 1,
              },
              AiModelDefaults.models.last.id: {
                'input': 9000000,
                'output': 45000000,
                'cacheWrite': 11250000,
                'cacheRead': 225000,
              },
            };
      final s = AppSettings.fromJson(json);
      expect(s.userName, 'Alex Doe');
      expect(s.aiEnabled, isTrue);
      expect(s.aiModelId, isNull);
      expect(s.aiStopAtCents, 5000);
      expect(s.aiWarnAtCents, 4000);
      expect(s.aiMaxOutputTokens, defaultAiMaxOutputTokens);
      expect(s.aiTimeoutSeconds, defaultAiTimeoutSeconds);
      expect(s.aiPriceOverrides.keys, [AiModelDefaults.models.last.id]);
    });

    test('a whole override map of the wrong type is ignored', () {
      for (final bad in [
        <int>[1, 2],
        'prices',
        42,
        true,
      ]) {
        final json = const AppSettings().toJson()..['aiPriceOverrides'] = bad;
        expect(AppSettings.fromJson(json).aiPriceOverrides, isEmpty);
      }
    });
  });

  group('AiLimits', () {
    test('keeps a warn amount below the stop amount', () {
      final l = AiLimits.of(warnAtCents: 1000, stopAtCents: 2000);
      expect((l.warnAtCents, l.stopAtCents), (1000, 2000));
      expect(l.stopMicros, 20000000);
      expect(l.warnMicros, 10000000);
    });

    test('a stored warn amount at or above the stop amount is moved '
        'below it', () {
      expect(
        AiLimits.of(warnAtCents: 5000, stopAtCents: 5000).warnAtCents,
        4000,
      );
      // The default $40 doesn't fit under $20: 80% of the stop amount.
      expect(
        AiLimits.of(warnAtCents: 4000, stopAtCents: 2000).warnAtCents,
        1600,
      );
    });

    test('a stop amount above \$50 is held at \$50', () {
      expect(
        AiLimits.of(warnAtCents: 4000, stopAtCents: 7000).stopAtCents,
        aiStopCapCents,
      );
    });

    test(r'no constructor can build warn 0 or a stop above $50', () {
      final l = AiLimits(warnAtCents: 0, stopAtCents: 900000);
      expect((l.warnAtCents, l.stopAtCents), (4000, aiStopCapCents));
      final upside = AiLimits(warnAtCents: 3000, stopAtCents: 2000);
      expect(upside.warnAtCents, lessThan(upside.stopAtCents));
      expect(
        (AiLimits.defaults.warnAtCents, AiLimits.defaults.stopAtCents),
        (defaultAiWarnAtCents, defaultAiStopAtCents),
      );
    });
  });

  group('typed amounts', () {
    test('the stop amount takes dollars up to \$50', () {
      expect(parseStopAmount('50').cents, 5000);
      expect(parseStopAmount(r' $42.50 ').cents, 4250);
      expect(parseStopAmount('1').cents, 100);
      final over = parseStopAmount('50.01');
      expect(over.cents, isNull);
      expect(over.error, r'At most $50.00');
      expect(parseStopAmount('0.50').error, r'At least $1.00');
      expect(parseStopAmount('fifty').error, contains('like 50 or 42.50'));
      expect(parseStopAmount('').error, contains('like 50 or 42.50'));
    });

    test('the warn amount must be below the stop amount', () {
      expect(parseWarnAmount('40', stopCents: 5000).cents, 4000);
      final same = parseWarnAmount('50', stopCents: 5000);
      expect(same.cents, isNull);
      expect(same.error, r'Below the stop amount ($50.00)');
      expect(
        parseWarnAmount('30', stopCents: 2500).error,
        r'Below the stop amount ($25.00)',
      );
      expect(parseWarnAmount('0', stopCents: 5000).error, r'At least $0.01');
    });

    test('reply length and timeout are whole numbers in range', () {
      expect(parseMaxOutputTokens('4000'), 4000);
      expect(parseMaxOutputTokens('4,000'), 4000);
      expect(parseMaxOutputTokens('${aiMaxOutputTokensRange.max + 1}'), isNull);
      expect(parseMaxOutputTokens('${aiMaxOutputTokensRange.min - 1}'), isNull);
      expect(parseMaxOutputTokens('12.5'), isNull);
      expect(parseTimeoutSeconds('90'), 90);
      expect(parseTimeoutSeconds('${aiTimeoutSecondsRange.max + 1}'), isNull);
      expect(parseTimeoutSeconds('${aiTimeoutSecondsRange.min - 1}'), isNull);
    });

    test('a price per million takes up to six decimals', () {
      expect(parsePricePerMillion('3'), 3000000);
      expect(parsePricePerMillion(r'$0.125'), 125000);
      expect(parsePricePerMillion('0.000001'), 1);
      expect(parsePricePerMillion('0.0000001'), isNull);
      expect(parsePricePerMillion('0'), isNull);
      expect(parsePricePerMillion('1000'), 1000000000);
      expect(parsePricePerMillion('1000.01'), isNull);
      expect(parsePricePerMillion('-1'), isNull);
    });

    test('a price correction can only raise the built-in price', () {
      expect(parsePriceCorrection('12', listMicros: 10000000).micros, 12000000);
      expect(parsePriceCorrection('10', listMicros: 10000000).micros, 10000000);
      final low = parsePriceCorrection('1', listMicros: 10000000);
      expect(low.micros, isNull);
      expect(
        low.error,
        r"Can't be lower than the built-in price ($10.00). Corrections can "
        'only raise a price.',
      );
      expect(
        parsePriceCorrection('0.005', listMicros: 10000).error,
        contains(r'($0.01)'),
      );
      expect(
        parsePriceCorrection('abc', listMicros: 10000).error,
        contains('up to 6 decimals'),
      );
    });
  });

  group('after a failed save, the stricter value stays in force', () {
    final economy = AiModelDefaults.models.first;
    final list = economy.prices;
    const stored = AppSettings(
      aiEnabled: true,
      aiWarnAtCents: 3000,
      aiStopAtCents: 4000,
      aiMaxOutputTokens: 4000,
      aiTimeoutSeconds: 60,
    );

    test('AI off wins over on, whichever was stored', () {
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(aiEnabled: false),
        ).aiEnabled,
        isFalse,
      );
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiEnabled: false),
          attempted: stored,
        ).aiEnabled,
        isFalse,
      );
    });

    test('the lower stop and warn amounts win, the warning below the stop', () {
      final lower = stricterAiSettings(
        stored: stored,
        attempted: stored.copyWith(aiStopAtCents: 2000, aiWarnAtCents: 1500),
      );
      expect((lower.aiWarnAtCents, lower.aiStopAtCents), (1500, 2000));
      final higher = stricterAiSettings(
        stored: stored,
        attempted: stored.copyWith(aiStopAtCents: 5000, aiWarnAtCents: 4500),
      );
      expect((higher.aiWarnAtCents, higher.aiStopAtCents), (3000, 4000));
      // A lower stop with a higher warning: each keeps its lower value.
      final mixed = stricterAiSettings(
        stored: stored,
        attempted: stored.copyWith(aiStopAtCents: 3500, aiWarnAtCents: 3400),
      );
      expect((mixed.aiWarnAtCents, mixed.aiStopAtCents), (3000, 3500));
      expect(mixed.aiWarnAtCents, lessThan(mixed.aiStopAtCents));
    });

    test('the shorter max reply wins; timeout and model stay as stored', () {
      final shorter = stricterAiSettings(
        stored: stored,
        attempted: stored.copyWith(
          aiMaxOutputTokens: 1000,
          aiTimeoutSeconds: 20,
          aiModelId: economy.id,
        ),
      );
      expect(shorter.aiMaxOutputTokens, 1000);
      expect(shorter.aiTimeoutSeconds, 60);
      expect(shorter.aiModelId, isNull);
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(aiMaxOutputTokens: 9000),
        ).aiMaxOutputTokens,
        4000,
      );
    });

    test('the higher price wins, one price at a time', () {
      final raisedInput = list.copyWith(input: list.input * 2);
      final raisedOutput = list.copyWith(output: list.output * 2);
      // A raise that failed holds.
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(
            aiPriceOverrides: {economy.id: raisedInput},
          ),
        ).aiPriceOverrides[economy.id],
        raisedInput,
      );
      // A Reset that failed keeps the stored correction.
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiPriceOverrides: {economy.id: raisedInput}),
          attempted: stored,
        ).aiPriceOverrides[economy.id],
        raisedInput,
      );
      // Two corrections: each price takes the higher one.
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiPriceOverrides: {economy.id: raisedInput}),
          attempted: stored.copyWith(
            aiPriceOverrides: {economy.id: raisedOutput},
          ),
        ).aiPriceOverrides[economy.id],
        list.copyWith(input: list.input * 2, output: list.output * 2),
      );
    });

    test('a set billing stop wins over a cleared one', () {
      final stoppedAt = DateTime.utc(2027, 1, 9, 10);
      final laterStop = DateTime.utc(2027, 1, 9, 11);
      // Turning AI on (which clears the stop) failed: the stop stays.
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiBillingStoppedAt: stoppedAt),
          attempted: stored,
        ).aiBillingStoppedAt,
        stoppedAt,
      );
      // Recording a stop failed: it holds.
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(aiBillingStoppedAt: laterStop),
        ).aiBillingStoppedAt,
        laterStop,
      );
      // Both set: the stored stamp is kept.
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiBillingStoppedAt: stoppedAt),
          attempted: stored.copyWith(aiBillingStoppedAt: laterStop),
        ).aiBillingStoppedAt,
        stoppedAt,
      );
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored,
        ).aiBillingStoppedAt,
        isNull,
      );
    });

    test('consent counts only when both the stored and the attempted '
        'settings have it', () {
      final consentAt = DateTime.utc(2027, 1, 9, 10);
      // Giving consent failed: it isn't given.
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(aiConsentAt: consentAt),
        ).aiConsentAt,
        isNull,
      );
      // Taking consent back failed: it stays taken back.
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiConsentAt: consentAt),
          attempted: stored,
        ).aiConsentAt,
        isNull,
      );
      expect(
        stricterAiSettings(
          stored: stored.copyWith(aiConsentAt: consentAt),
          attempted: stored.copyWith(aiConsentAt: consentAt),
        ).aiConsentAt,
        consentAt,
      );
    });

    test('settings that aren\'t about AI are the attempted ones', () {
      expect(
        stricterAiSettings(
          stored: stored,
          attempted: stored.copyWith(use24h: !stored.use24h),
        ).use24h,
        !stored.use24h,
      );
    });

    group('rolling back one failed change', () {
      test('only what the change made moves', () {
        // The stop was lowered (and failed); the timeout was changed by
        // someone else meanwhile.
        final attempted = stored.copyWith(aiStopAtCents: 2000);
        final now = settingsAfterFailedAiSave(
          before: stored,
          attempted: attempted,
          current: attempted.copyWith(aiTimeoutSeconds: 90, use24h: true),
          stored: stored,
        );
        expect(now.aiStopAtCents, 2000);
        expect(now.aiTimeoutSeconds, 90);
        expect(now.use24h, isTrue);
      });

      test('a looser value goes back to the stored one, not to the value '
          'before an earlier unsaved change', () {
        // A lowered the stop to 30 and failed while held; B, started from
        // A's value, raises it to 45 and fails: the stored 40 is in force.
        final a = stored.copyWith(aiStopAtCents: 3000, aiWarnAtCents: 2000);
        final b = a.copyWith(aiStopAtCents: 4500);
        final now = settingsAfterFailedAiSave(
          before: a,
          attempted: b,
          current: b,
          stored: stored,
        );
        expect(now.aiStopAtCents, 4000);
        expect(now.aiWarnAtCents, 2000);
      });

      test('a value changed again since is left alone', () {
        final attempted = stored.copyWith(aiStopAtCents: 4500);
        final later = attempted.copyWith(aiStopAtCents: 1000);
        expect(
          settingsAfterFailedAiSave(
            before: stored,
            attempted: attempted,
            current: later,
            stored: stored,
          ).aiStopAtCents,
          1000,
        );
      });

      test('a failed turn-on keeps AI off and the billing stop set', () {
        final stoppedAt = DateTime.utc(2027, 1, 9, 10);
        final off = stored.copyWith(
          aiEnabled: false,
          aiBillingStoppedAt: stoppedAt,
        );
        final turnedOn = stored.copyWith(aiEnabled: true);
        final now = settingsAfterFailedAiSave(
          before: off,
          attempted: turnedOn,
          current: turnedOn,
          stored: off,
        );
        expect(now.aiEnabled, isFalse);
        expect(now.aiBillingStoppedAt, stoppedAt);
      });

      test('a failed consent save leaves consent not given', () {
        final given = stored.copyWith(aiConsentAt: DateTime.utc(2027, 1, 9));
        expect(
          settingsAfterFailedAiSave(
            before: stored,
            attempted: given,
            current: given,
            stored: stored,
          ).aiConsentAt,
          isNull,
        );
      });

      test('a failed Reset keeps the stored correction', () {
        final raised = list.copyWith(input: list.input * 2);
        final withCorrection = stored.copyWith(
          aiPriceOverrides: {economy.id: raised},
        );
        expect(
          settingsAfterFailedAiSave(
            before: withCorrection,
            attempted: stored,
            current: stored,
            stored: withCorrection,
          ).aiPriceOverrides,
          {economy.id: raised},
        );
      });
    });
  });
}

/// A model id in any of Anthropic's forms (claude-sonnet-5-6,
/// claude-3-5-sonnet-20241022, claude-2.1, claude-instant-1.2), a
/// ModelPrices built from literals on one line, or a price written down: a
/// line that talks about a price or "per million" and holds a dollar
/// amount or a number of four digits or more.
bool _modelIdOrPrice(String line) {
  final id = RegExp(
    r'claude-(?:(?:haiku|sonnet|opus|fable|mythos)-[0-9]|[0-9]+(?:[-.][0-9]+)*'
    r'(?:-|\b)|instant\b)',
    caseSensitive: false,
  );
  final literalPrices = RegExp(r'ModelPrices\(\s*input:\s*[0-9]');
  final aboutPrice = RegExp(r'price|per[ _-]?million', caseSensitive: false);
  final amount = RegExp(
    r'\$(?:[1-9][0-9,]*(?:\.[0-9]+)?|0\.[0-9]+)|\b[0-9][0-9_]{3,}\b',
  );
  return id.hasMatch(line) ||
      literalPrices.hasMatch(line) ||
      (aboutPrice.hasMatch(line) && amount.hasMatch(line));
}

/// Whether [source] (a whole file) calls the `ModelPrices` constructor,
/// on one line or spread over several. Outside the one place, prices are
/// derived from the defaults with `copyWith`, never built anew.
bool _constructsPrices(String source) =>
    RegExp(r'\bModelPrices\s*\(').hasMatch(source);
