/// The limits on what JARVIS may spend and send, their defaults and ranges,
/// and how typed and stored values are read. A stored value the app can't
/// use falls back to its default on its own, so one odd value never costs
/// the user every other setting.
library;

import 'ai_model_defaults.dart';

/// The most the stop amount can be set to: $50 a month. It can be lowered,
/// never raised above this.
const aiStopCapCents = 5000;

/// The least the stop amount can be set to: $1.
const aiMinStopCents = 100;

const defaultAiWarnAtCents = 4000;
const defaultAiStopAtCents = aiStopCapCents;

/// How many tokens a reply may use (thinking included).
const aiMaxOutputTokensRange = (min: 256, max: 64000);
const defaultAiMaxOutputTokens = 8192;

/// How long to wait for Anthropic before giving up, in seconds.
const aiTimeoutSecondsRange = (min: 10, max: 600);
const defaultAiTimeoutSeconds = 60;

/// The monthly amounts in force: a warning from [warnAtCents], requests
/// refused past [stopAtCents]. The warn amount is always below the stop
/// amount, and the stop amount at most [aiStopCapCents].
class AiLimits {
  /// Unchecked, so private: every public way in goes through [AiLimits.of].
  const AiLimits._({required this.warnAtCents, required this.stopAtCents});

  /// The limits from [warnAtCents] and [stopAtCents], held in range the
  /// same way as [AiLimits.of]: no caller can build a warning at zero or
  /// a stop amount above [aiStopCapCents].
  factory AiLimits({required int warnAtCents, required int stopAtCents}) =
      AiLimits.of;

  /// The defaults: a warning at $40, requests stopped at $50.
  static const defaults = AiLimits._(
    warnAtCents: defaultAiWarnAtCents,
    stopAtCents: defaultAiStopAtCents,
  );

  /// The limits from two stored amounts: a stop amount out of range is
  /// held within it, and a warn amount that isn't below it moves to the
  /// default (or 80% of the stop amount when the default isn't below it
  /// either).
  factory AiLimits.of({required int warnAtCents, required int stopAtCents}) {
    final stop = stopAtCents.clamp(aiMinStopCents, aiStopCapCents);
    final warn = warnAtCents > 0 && warnAtCents < stop
        ? warnAtCents
        : defaultAiWarnAtCents < stop
        ? defaultAiWarnAtCents
        : stop * 4 ~/ 5;
    return AiLimits._(warnAtCents: warn, stopAtCents: stop);
  }

  final int warnAtCents;
  final int stopAtCents;

  int get warnMicros => warnAtCents * 10000;
  int get stopMicros => stopAtCents * 10000;
}

// ============================================================ typed values

/// A typed amount: [cents] when it's usable, otherwise [error] says what
/// to type instead.
typedef AmountInput = ({int? cents, String? error});

const _notAnAmount = r'Type an amount in dollars, like 50 or 42.50';

/// The stop amount typed in dollars: from $1 to $50.
AmountInput parseStopAmount(String text) {
  final cents = _units(text, decimals: 2);
  if (cents == null) return (cents: null, error: _notAnAmount);
  if (cents > aiStopCapCents) {
    return (cents: null, error: 'At most ${_dollars(aiStopCapCents)}');
  }
  if (cents < aiMinStopCents) {
    return (cents: null, error: 'At least ${_dollars(aiMinStopCents)}');
  }
  return (cents: cents, error: null);
}

/// The warn amount typed in dollars: above zero and below [stopCents].
AmountInput parseWarnAmount(String text, {required int stopCents}) {
  final cents = _units(text, decimals: 2);
  if (cents == null) return (cents: null, error: _notAnAmount);
  if (cents < 1) return (cents: null, error: r'At least $0.01');
  if (cents >= stopCents) {
    return (
      cents: null,
      error: 'Below the stop amount (${_dollars(stopCents)})',
    );
  }
  return (cents: cents, error: null);
}

/// A typed reply length in tokens, or null unless it's a whole number in
/// [aiMaxOutputTokensRange].
int? parseMaxOutputTokens(String text) {
  final n = _units(text, decimals: 0);
  if (n == null ||
      n < aiMaxOutputTokensRange.min ||
      n > aiMaxOutputTokensRange.max) {
    return null;
  }
  return n;
}

/// A typed timeout in seconds, or null unless it's a whole number in
/// [aiTimeoutSecondsRange].
int? parseTimeoutSeconds(String text) {
  final n = _units(text, decimals: 0);
  if (n == null ||
      n < aiTimeoutSecondsRange.min ||
      n > aiTimeoutSecondsRange.max) {
    return null;
  }
  return n;
}

/// A typed price per million tokens in dollars, as micro-dollars: up to six
/// decimals, above zero, at most [ModelPrices.maxPerMillion]. Null
/// otherwise.
int? parsePricePerMillion(String text) {
  final micros = _units(text, decimals: 6);
  return micros != null && ModelPrices.isValid(micros) ? micros : null;
}

/// A typed price correction: [micros] when it's usable, otherwise [error]
/// says what to type instead.
typedef PriceInput = ({int? micros, String? error});

/// A typed correction to a price whose built-in (list) price is
/// [listMicros]: a usable price ([parsePricePerMillion]) no lower than the
/// list price, since a correction can only raise a price.
PriceInput parsePriceCorrection(String text, {required int listMicros}) {
  final micros = parsePricePerMillion(text);
  if (micros == null) {
    return (micros: null, error: r'Above $0, at most $1,000, up to 6 decimals');
  }
  if (micros < listMicros) {
    return (
      micros: null,
      error:
          "Can't be lower than the built-in price "
          '(${_perMillion(listMicros)}). Corrections can only raise a price.',
    );
  }
  return (micros: micros, error: null);
}

/// [micros] per million as dollars with the decimals it needs, at least
/// two: "$10.00", "$0.125".
String _perMillion(int micros) {
  var fraction = (micros % 1000000).toString().padLeft(6, '0');
  while (fraction.length > 2 && fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  return '\$${micros ~/ 1000000}.$fraction';
}

final _amount = RegExp(
  r'^\$?\s*([0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)?(?:\.([0-9]*))?$',
);

/// [text] (an optional "$", thousands commas, a point) in units of
/// 10^-[decimals]: "42.5" with two decimals is 4250. Null when it isn't a
/// plain non-negative number with at most [decimals] decimals, or is too
/// long to be a sensible amount.
int? _units(String text, {required int decimals}) {
  final m = _amount.firstMatch(text.trim());
  if (m == null) return null;
  final whole = (m.group(1) ?? '').replaceAll(',', '');
  final fraction = m.group(2) ?? '';
  if (whole.isEmpty && fraction.isEmpty) return null;
  if (fraction.length > decimals) return null;
  if (whole.length > 12) return null;
  return int.parse(
    '${whole.isEmpty ? '0' : whole}${fraction.padRight(decimals, '0')}',
  );
}

/// [cents] as "$50.00".
String _dollars(int cents) =>
    '\$${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

// ============================================================ stored values

/// A whole number read tolerantly: an int, a whole double, or digits
/// stored as text. Null for anything else.
int? _whole(Object? value) => switch (value) {
  final int n => n,
  final double d when d.isFinite && d == d.truncateToDouble() => d.toInt(),
  final String t when RegExp(r'^[0-9]{1,12}$').hasMatch(t.trim()) => int.parse(
    t.trim(),
  ),
  _ => null,
};

int _inRange(Object? value, int min, int max, int fallback) {
  final n = _whole(value);
  return n != null && n >= min && n <= max ? n : fallback;
}

/// The stored model: an id the app offers, otherwise null (the default).
String? aiModelIdFromJson(Object? value) =>
    value is String ? AiModelDefaults.byId(value)?.id : null;

/// The stored warn amount: 1 cent to just under the cap, otherwise the
/// default. (Whether it's below the stop amount is [AiLimits.of]'s job.)
int aiWarnAtCentsFromJson(Object? value) =>
    _inRange(value, 1, aiStopCapCents - 1, defaultAiWarnAtCents);

/// The stored stop amount: [aiMinStopCents] to [aiStopCapCents], otherwise
/// the default.
int aiStopAtCentsFromJson(Object? value) =>
    _inRange(value, aiMinStopCents, aiStopCapCents, defaultAiStopAtCents);

int aiMaxOutputTokensFromJson(Object? value) => _inRange(
  value,
  aiMaxOutputTokensRange.min,
  aiMaxOutputTokensRange.max,
  defaultAiMaxOutputTokens,
);

int aiTimeoutSecondsFromJson(Object? value) => _inRange(
  value,
  aiTimeoutSecondsRange.min,
  aiTimeoutSecondsRange.max,
  defaultAiTimeoutSeconds,
);

/// The stored price corrections: only those for models the app offers,
/// with four usable prices each. Anything else is dropped.
Map<String, ModelPrices> aiPriceOverridesFromJson(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final e in value.entries)
      if (e.key is String && AiModelDefaults.byId(e.key as String) != null)
        e.key as String: ?ModelPrices.fromJson(e.value),
  };
}

Map<String, Object> aiPriceOverridesToJson(Map<String, ModelPrices> value) => {
  for (final e in value.entries) e.key: e.value.toJson(),
};
