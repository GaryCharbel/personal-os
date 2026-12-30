/// What a request to Claude costs, in whole micro-dollars (millionths of a
/// dollar), from token counts and a model's prices. Integer arithmetic
/// only; every fraction of a micro-dollar rounds up, so the app's figure
/// is never below what Anthropic bills for the same counts and prices.
library;

import '../models/ai_model_defaults.dart';

/// The most a single cost is ever reported as (fifteen digits, like the
/// largest amount Finance keeps): far above any real bill, well inside an
/// `int` and SQLite, so totals of many of them don't overflow.
const maxCostMicros = 999999999999999;

/// The tokens a response used, as the API reports them.
class AiTokenUsage {
  const AiTokenUsage({
    this.input = 0,
    this.output = 0,
    this.cacheWrite = 0,
    this.cacheRead = 0,
  });

  final int input;
  final int output;
  final int cacheWrite;
  final int cacheRead;

  /// The prompt's length as Anthropic counts it for long-prompt prices:
  /// every input token, cache writes and reads included.
  int get promptTokens =>
      _plus(_plus(_n(input), _n(cacheWrite)), _n(cacheRead));
}

/// [model]'s own prices, or the user's correction from [overrides].
ModelPrices effectivePrices(
  AiModel model, [
  Map<String, ModelPrices> overrides = const {},
]) => overrides[model.id] ?? model.prices;

/// The rate card a request with [promptTokens] pays: the long-prompt card
/// above its threshold, otherwise [effectivePrices]. (A correction applies
/// to the normal card; the long-prompt card stays Anthropic's.)
ModelPrices pricesForPrompt(
  AiModel model,
  int promptTokens, [
  Map<String, ModelPrices> overrides = const {},
]) {
  final long = model.longPrompt;
  if (long != null && promptTokens > long.aboveTokens) return long.prices;
  return effectivePrices(model, overrides);
}

/// What a response with [usage] costs on [model], rounded up to a whole
/// micro-dollar and capped at [maxCostMicros]. Negative counts (a broken
/// reply) count as none.
int responseCostMicros(
  AiTokenUsage usage,
  AiModel model, {
  Map<String, ModelPrices> overrides = const {},
}) {
  final p = pricesForPrompt(model, usage.promptTokens, overrides);
  return _costOf([
    (usage.input, p.input),
    (usage.output, p.output),
    (usage.cacheWrite, p.cacheWrite),
    (usage.cacheRead, p.cacheRead),
  ]);
}

/// The most a request can cost before it's sent: [inputTokens] (the
/// caller's estimate of the whole prompt, on the high side) each at the
/// dearer of a plain input token and a cache write, plus the whole
/// [maxOutputTokens] allowance. A model with a long-prompt card is
/// reserved at the dearer card, so a low estimate can't slip under it.
int worstCaseCostMicros({
  required int inputTokens,
  required int maxOutputTokens,
  required AiModel model,
  Map<String, ModelPrices> overrides = const {},
}) {
  final normal = effectivePrices(model, overrides);
  final long = model.longPrompt?.prices;
  int dearest(int Function(ModelPrices p) price) {
    final a = price(normal);
    final b = long == null ? 0 : price(long);
    return a > b ? a : b;
  }

  final inputPrice = dearest(
    (p) => p.input > p.cacheWrite ? p.input : p.cacheWrite,
  );
  return _costOf([
    (inputTokens, inputPrice),
    (maxOutputTokens, dearest((p) => p.output)),
  ]);
}

/// The sum of tokens x price-per-million over [parts], divided by a
/// million and rounded up once. BigInt keeps huge counts from overflowing.
int _costOf(List<(int tokens, int perMillion)> parts) {
  var total = BigInt.zero;
  for (final (tokens, price) in parts) {
    total += BigInt.from(_n(tokens)) * BigInt.from(_n(price));
  }
  final million = BigInt.from(1000000);
  final micros = (total + million - BigInt.one) ~/ million;
  return micros > BigInt.from(maxCostMicros) ? maxCostMicros : micros.toInt();
}

int _n(int v) => v < 0 ? 0 : v;

/// [a] + [b] for non-negative values, held at [maxCostMicros] rather than
/// wrapping around.
int _plus(int a, int b) => a > maxCostMicros - b ? maxCostMicros : a + b;

// ============================================================== on screen

/// [micros] in whole cents, rounding any part of a cent up: a hundredth of
/// a cent spent shows as $0.01, never $0.00.
int centsUp(int micros) => micros <= 0 ? 0 : (micros + 9999) ~/ 10000;

/// [cents] as dollars: "$1,234.56".
String formatUsd(int cents) {
  final negative = cents < 0;
  final abs = cents.abs();
  final whole = (abs ~/ 100).toString();
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(',');
    grouped.write(whole[i]);
  }
  final fraction = (abs % 100).toString().padLeft(2, '0');
  return '${negative ? '-' : ''}\$$grouped.$fraction';
}

/// A price per million tokens ([micros] micro-dollars) with the decimals
/// it needs, at least two: "$2.00", "$0.125", "$0.01".
String formatPerMillion(int micros) {
  final whole = micros ~/ 1000000;
  var fraction = (micros % 1000000).toString().padLeft(6, '0');
  while (fraction.length > 2 && fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  return '${formatUsd(whole * 100).split('.').first}.$fraction';
}
