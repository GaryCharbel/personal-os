import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/services/ai_cost.dart';

/// A made-up model with round prices, so the sums are easy to check by hand.
const _model = AiModel(
  id: 'sample-model',
  name: 'Sample model',
  tier: AiTier.balanced,
  prices: ModelPrices(
    input: 3000000, // $3 per million
    output: 15000000, // $15 per million
    cacheWrite: 3750000, // $3.75 per million
    cacheRead: 300000, // $0.30 per million
  ),
);

/// A made-up model with a second, dearer rate card above 1,000 tokens.
const _tiered = AiModel(
  id: 'sample-tiered',
  name: 'Sample tiered',
  tier: AiTier.economy,
  prices: ModelPrices(
    input: 1000000,
    output: 2000000,
    cacheWrite: 1250000,
    cacheRead: 100000,
  ),
  longPrompt: LongPromptPrices(
    aboveTokens: 1000,
    prices: ModelPrices(
      input: 5000000,
      output: 10000000,
      cacheWrite: 6250000,
      cacheRead: 500000,
    ),
  ),
);

void main() {
  group('responseCostMicros', () {
    test('a million of each kind costs the per-million prices', () {
      const usage = AiTokenUsage(
        input: 1000000,
        output: 1000000,
        cacheWrite: 1000000,
        cacheRead: 1000000,
      );
      expect(
        responseCostMicros(usage, _model),
        3000000 + 15000000 + 3750000 + 300000,
      );
    });

    test('no tokens cost nothing', () {
      expect(responseCostMicros(const AiTokenUsage(), _model), 0);
    });

    test('cache writes and reads are priced on their own', () {
      expect(
        responseCostMicros(const AiTokenUsage(cacheWrite: 2000), _model),
        7500, // 2,000 x $3.75 / 1M = $0.0075
      );
      expect(
        responseCostMicros(const AiTokenUsage(cacheRead: 2000), _model),
        600, // 2,000 x $0.30 / 1M
      );
    });

    test('a fraction of a micro-dollar rounds up, never down', () {
      // 1 input token at $3 per million is 3 micro-dollars exactly; one
      // cache read is 0.3 of one, which counts as a whole one.
      expect(responseCostMicros(const AiTokenUsage(input: 1), _model), 3);
      expect(responseCostMicros(const AiTokenUsage(cacheRead: 1), _model), 1);
      // 1 input + 1 cache read = 3.3 micro-dollars: 4.
      expect(
        responseCostMicros(const AiTokenUsage(input: 1, cacheRead: 1), _model),
        4,
      );
    });

    test('negative counts (a bad reply) count as none', () {
      expect(
        responseCostMicros(
          const AiTokenUsage(input: -5, output: 10, cacheRead: -1),
          _model,
        ),
        150, // only the 10 output tokens
      );
    });

    test('huge counts neither overflow nor go negative', () {
      const usage = AiTokenUsage(
        input: 9000000000000000000,
        output: 9000000000000000000,
        cacheWrite: 9000000000000000000,
        cacheRead: 9000000000000000000,
      );
      final cost = responseCostMicros(usage, _model);
      expect(cost, maxCostMicros);
      // A large but real count is exact.
      expect(
        responseCostMicros(const AiTokenUsage(output: 4000000000), _model),
        60000000000, // 4 billion x $15 / 1M = $60,000
      );
    });

    test('a correction can only raise a price: each of the four is the '
        'higher of the correction and the list price', () {
      // Input raised to $4, output typed far too low ($1 instead of $15),
      // cache write raised, cache read lowered.
      const overrides = {
        'sample-model': ModelPrices(
          input: 4000000,
          output: 1000000,
          cacheWrite: 5000000,
          cacheRead: 100000,
        ),
      };
      expect(
        effectivePrices(_model, overrides),
        const ModelPrices(
          input: 4000000,
          output: 15000000,
          cacheWrite: 5000000,
          cacheRead: 300000,
        ),
      );
      expect(
        responseCostMicros(
          const AiTokenUsage(input: 1000000, output: 1000000),
          _model,
          overrides: overrides,
        ),
        4000000 + 15000000,
      );
      // Another model's override changes nothing here.
      expect(
        responseCostMicros(
          const AiTokenUsage(input: 1000000),
          _model,
          overrides: {'another': overrides.values.first},
        ),
        3000000,
      );
    });

    test('a correction scales the long-prompt card by the same factor; one '
        'at or below the list price leaves it', () {
      const overrides = {
        'sample-tiered': ModelPrices(
          input: 2000000, // twice the list price
          output: 20000000, // ten times
          cacheWrite: 1250000, // the list price
          cacheRead: 50000, // below the list price
        ),
      };
      expect(
        pricesForPrompt(_tiered, 1001, overrides),
        const ModelPrices(
          input: 10000000, // $5 x 2
          output: 100000000, // $10 x 10
          cacheWrite: 6250000, // unchanged
          cacheRead: 500000, // never below the long list price
        ),
      );
      // 1,001 prompt tokens: the long card, scaled.
      expect(
        responseCostMicros(
          const AiTokenUsage(input: 1001, output: 1000),
          _tiered,
          overrides: overrides,
        ),
        // 1,001 x $10 / 1M = 10010; 1,000 x $100 / 1M = 100000.
        10010 + 100000,
      );
      // At the threshold or below, the normal card with the correction.
      expect(
        pricesForPrompt(_tiered, 1000, overrides),
        effectivePrices(_tiered, overrides),
      );
    });

    test(
      'a correction equal to the list price changes no long-prompt price',
      () {
        final overrides = {'sample-tiered': _tiered.prices};
        expect(
          pricesForPrompt(_tiered, 1001, overrides),
          _tiered.longPrompt!.prices,
        );
      },
    );

    test('a scaled long-prompt price rounds up to a whole micro-dollar', () {
      const odd = AiModel(
        id: 'sample-odd',
        name: 'Sample odd',
        tier: AiTier.economy,
        prices: ModelPrices(input: 3, output: 3, cacheWrite: 3, cacheRead: 3),
        longPrompt: LongPromptPrices(
          aboveTokens: 10,
          prices: ModelPrices(input: 7, output: 7, cacheWrite: 7, cacheRead: 7),
        ),
      );
      const overrides = {
        // 7 x 4 / 3 = 9.33 -> 10; 7 x 5 / 3 = 11.67 -> 12; 7 x 6 / 3 = 14.
        'sample-odd': ModelPrices(
          input: 4,
          output: 5,
          cacheWrite: 6,
          cacheRead: 3,
        ),
      };
      expect(
        pricesForPrompt(odd, 11, overrides),
        const ModelPrices(input: 10, output: 12, cacheWrite: 14, cacheRead: 7),
      );
    });

    test('the largest correction scales without overflowing', () {
      const tiny = AiModel(
        id: 'sample-tiny',
        name: 'Sample tiny',
        tier: AiTier.economy,
        prices: ModelPrices(input: 1, output: 1, cacheWrite: 1, cacheRead: 1),
        longPrompt: LongPromptPrices(
          aboveTokens: 10,
          prices: ModelPrices(
            input: ModelPrices.maxPerMillion,
            output: 1,
            cacheWrite: 1,
            cacheRead: 1,
          ),
        ),
      );
      const overrides = {
        'sample-tiny': ModelPrices(
          input: ModelPrices.maxPerMillion,
          output: 1,
          cacheWrite: 1,
          cacheRead: 1,
        ),
      };
      // $1,000 x 1,000,000,000 is past the largest cost: held there.
      expect(pricesForPrompt(tiny, 11, overrides).input, maxCostMicros);
    });

    test("doubling the economy model's input price doubles its long-prompt "
        'input price', () {
      final haiku = AiModelDefaults.models.first;
      final list = haiku.prices;
      final long = haiku.longPrompt!;
      final overrides = {haiku.id: list.copyWith(input: list.input * 2)};
      expect(
        pricesForPrompt(haiku, long.aboveTokens + 1, overrides).input,
        long.prices.input * 2,
      );
    });

    test('a prompt over the threshold pays the long-prompt card, cache '
        'tokens included in its length', () {
      // 1,000 tokens: the normal card.
      expect(
        responseCostMicros(const AiTokenUsage(input: 1000), _tiered),
        1000,
      );
      // 1,001 tokens, partly cache reads: every token at the long card.
      expect(
        responseCostMicros(
          const AiTokenUsage(input: 1, cacheRead: 1000, output: 1000),
          _tiered,
        ),
        5 + 500 + 10000,
      );
    });
  });

  group('worstCaseCostMicros', () {
    test('prices input at the dearer of input and cache write, plus the '
        'whole reply allowance', () {
      expect(
        worstCaseCostMicros(
          inputTokens: 1000000,
          maxOutputTokens: 1000,
          model: _model,
        ),
        3750000 + 15000,
      );
    });

    test('a tiered model is reserved at its dearer card', () {
      expect(
        worstCaseCostMicros(
          inputTokens: 10,
          maxOutputTokens: 10,
          model: _tiered,
        ),
        // 10 x $6.25 / 1M = 62.5 -> 63; 10 x $10 / 1M = 100.
        63 + 100,
      );
    });

    test('rounds up and never comes out below the actual cost', () {
      for (final (input, output) in [(1, 1), (7, 3), (999, 1001)]) {
        final worst = worstCaseCostMicros(
          inputTokens: input,
          maxOutputTokens: output,
          model: _model,
        );
        final actual = responseCostMicros(
          AiTokenUsage(input: input, output: output),
          _model,
        );
        expect(worst, greaterThanOrEqualTo(actual), reason: '$input/$output');
      }
    });

    test('stays at or above the actual cost however the prompt splits into '
        'input, cache writes and cache reads', () {
      for (final (input, write, read) in [
        (1000, 0, 0),
        (0, 1000, 0),
        (0, 0, 1000),
        (300, 300, 400),
        (1, 999, 1),
      ]) {
        final worst = worstCaseCostMicros(
          inputTokens: input + write + read,
          maxOutputTokens: 500,
          model: _model,
        );
        final actual = responseCostMicros(
          AiTokenUsage(
            input: input,
            cacheWrite: write,
            cacheRead: read,
            output: 500,
          ),
          _model,
        );
        expect(
          worst,
          greaterThanOrEqualTo(actual),
          reason: '$input/$write/$read',
        );
      }
    });

    test('stays an upper bound when a correction makes cache reads the '
        'dearest input price', () {
      const overrides = {
        'sample-model': ModelPrices(
          input: 3000000,
          output: 15000000,
          cacheWrite: 3750000,
          cacheRead: 9000000, // above input and cache write
        ),
      };
      final worst = worstCaseCostMicros(
        inputTokens: 1000,
        maxOutputTokens: 0,
        model: _model,
        overrides: overrides,
      );
      final actual = responseCostMicros(
        const AiTokenUsage(cacheRead: 1000),
        _model,
        overrides: overrides,
      );
      expect(actual, 9000);
      expect(worst, greaterThanOrEqualTo(actual));
    });

    test('a correction below the list price never lowers the worst case', () {
      const low = {
        'sample-model': ModelPrices(
          input: 300000,
          output: 1500000, // a tenth of the list price
          cacheWrite: 375000,
          cacheRead: 30000,
        ),
      };
      expect(
        worstCaseCostMicros(
          inputTokens: 1000000,
          maxOutputTokens: 1000,
          model: _model,
          overrides: low,
        ),
        3750000 + 15000,
      );
    });

    test('stays an upper bound when the economy model crosses 100,000 '
        'prompt tokens', () {
      final haiku = AiModelDefaults.models.first;
      expect(haiku.longPrompt?.aboveTokens, 100000);
      for (final (input, write, read) in [
        (100001, 0, 0),
        (1, 0, 100000),
        (50000, 50001, 0),
        (100000, 0, 0),
      ]) {
        final worst = worstCaseCostMicros(
          inputTokens: input + write + read,
          maxOutputTokens: 8192,
          model: haiku,
        );
        final actual = responseCostMicros(
          AiTokenUsage(
            input: input,
            cacheWrite: write,
            cacheRead: read,
            output: 8192,
          ),
          haiku,
        );
        expect(
          worst,
          greaterThanOrEqualTo(actual),
          reason: '$input/$write/$read',
        );
      }
    });
  });

  group('money on screen', () {
    test('micro-dollars become cents rounding up', () {
      expect(centsUp(0), 0);
      expect(centsUp(1), 1);
      expect(centsUp(10000), 1);
      expect(centsUp(10001), 2);
      expect(centsUp(-5), 0);
    });

    test('cents read as dollars with thousands marks', () {
      expect(formatUsd(0), r'$0.00');
      expect(formatUsd(5000), r'$50.00');
      expect(formatUsd(4250), r'$42.50');
      expect(formatUsd(123456789), r'$1,234,567.89');
    });

    test('per-million prices keep the decimals they need', () {
      expect(formatPerMillion(2000000), r'$2.00');
      expect(formatPerMillion(125000), r'$0.125');
      expect(formatPerMillion(10000), r'$0.01');
      expect(formatPerMillion(1), r'$0.000001');
      expect(formatPerMillion(40000000), r'$40.00');
    });
  });
}
