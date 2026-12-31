/// The one place the app names Claude models and their prices: the rest
/// of the app asks [AiModelDefaults], and Settings › AI lets the user pick
/// a model and correct a price without an update. A test scans every other
/// file in `lib/` for a model id in Anthropic's old and new forms, a call
/// of the `ModelPrices` constructor (on one line or several), and a line
/// about a price or "per million" that holds an amount. It can't catch a
/// price written any other way, so keep them here.
library;

/// What a model costs per million tokens, in micro-dollars (millionths of
/// a dollar): $0.125 is 125000. Whole numbers only, so money never passes
/// through a `double`.
class ModelPrices {
  const ModelPrices({
    required this.input,
    required this.output,
    required this.cacheWrite,
    required this.cacheRead,
  });

  /// Plain input tokens.
  final int input;

  /// Output tokens (thinking included).
  final int output;

  /// Input tokens written to the prompt cache (the five-minute cache, the
  /// API's default).
  final int cacheWrite;

  /// Input tokens read back from the prompt cache.
  final int cacheRead;

  /// The dearest price accepted per million tokens: $1,000. Anything
  /// above is taken for a typing slip.
  static const maxPerMillion = 1000000000;

  /// Whether [micros] is a price the app accepts: above zero, at most
  /// [maxPerMillion].
  static bool isValid(int micros) => micros > 0 && micros <= maxPerMillion;

  ModelPrices copyWith({
    int? input,
    int? output,
    int? cacheWrite,
    int? cacheRead,
  }) => ModelPrices(
    input: input ?? this.input,
    output: output ?? this.output,
    cacheWrite: cacheWrite ?? this.cacheWrite,
    cacheRead: cacheRead ?? this.cacheRead,
  );

  Map<String, int> toJson() => {
    'input': input,
    'output': output,
    'cacheWrite': cacheWrite,
    'cacheRead': cacheRead,
  };

  /// Prices read from settings, or null unless all four are whole numbers
  /// the app accepts ([isValid]).
  static ModelPrices? fromJson(Object? json) {
    if (json is! Map) return null;
    int? read(String key) => switch (json[key]) {
      final int n when isValid(n) => n,
      _ => null,
    };
    final input = read('input');
    final output = read('output');
    final cacheWrite = read('cacheWrite');
    final cacheRead = read('cacheRead');
    if (input == null ||
        output == null ||
        cacheWrite == null ||
        cacheRead == null) {
      return null;
    }
    return ModelPrices(
      input: input,
      output: output,
      cacheWrite: cacheWrite,
      cacheRead: cacheRead,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ModelPrices &&
      other.input == input &&
      other.output == output &&
      other.cacheWrite == cacheWrite &&
      other.cacheRead == cacheRead;

  @override
  int get hashCode => Object.hash(input, output, cacheWrite, cacheRead);

  @override
  String toString() =>
      'ModelPrices(input: $input, output: $output, '
      'cacheWrite: $cacheWrite, cacheRead: $cacheRead)';
}

/// How much model a request gets, from cheapest to strongest.
enum AiTier {
  economy('Economy'),
  balanced('Balanced'),
  advanced('Advanced'),
  best('Best');

  const AiTier(this.label);
  final String label;
}

/// A second rate card for long prompts: a request whose prompt (input,
/// cache writes and cache reads together) is over [aboveTokens] pays
/// [prices] for every token of it.
class LongPromptPrices {
  const LongPromptPrices({required this.aboveTokens, required this.prices});
  final int aboveTokens;
  final ModelPrices prices;
}

/// A Claude model JARVIS can use.
class AiModel {
  const AiModel({
    required this.id,
    required this.name,
    required this.tier,
    required this.prices,
    this.longPrompt,
  });

  /// The id sent to the API.
  final String id;

  /// The name shown in Settings.
  final String name;
  final AiTier tier;

  /// Anthropic's list prices. A user's correction can only raise them.
  final ModelPrices prices;

  /// Dearer prices for long prompts, for the models that have them.
  final LongPromptPrices? longPrompt;
}

/// The models offered in Settings › AI, with Anthropic's list prices.
///
/// Checked on 2026-12-31 against Anthropic's models overview
/// (platform.claude.com/docs/en/models/overview) and pricing page
/// (platform.claude.com/docs/en/about-claude/pricing). Prices change:
/// they can be corrected in Settings › AI without an update.
abstract final class AiModelDefaults {
  /// When the ids and prices below were last checked.
  static const checkedOn = '2026-12-31';

  static const _economy = AiModel(
    id: 'claude-haiku-5-5',
    name: 'Claude Haiku 5.5',
    tier: AiTier.economy,
    prices: ModelPrices(
      input: 100000, // $0.10
      output: 500000, // $0.50
      cacheWrite: 125000, // $0.125
      cacheRead: 10000, // $0.01
    ),
    longPrompt: LongPromptPrices(
      aboveTokens: 100000,
      prices: ModelPrices(
        input: 500000, // $0.50
        output: 2500000, // $2.50
        cacheWrite: 625000, // $0.625
        cacheRead: 50000, // $0.05
      ),
    ),
  );

  static const _balanced = AiModel(
    id: 'claude-sonnet-5-6',
    name: 'Claude Sonnet 5.6',
    tier: AiTier.balanced,
    prices: ModelPrices(
      input: 2000000, // $2
      output: 10000000, // $10
      cacheWrite: 2500000, // $2.50
      cacheRead: 100000, // $0.10
    ),
  );

  static const _advanced = AiModel(
    id: 'claude-opus-5-6',
    name: 'Claude Opus 5.6',
    tier: AiTier.advanced,
    prices: ModelPrices(
      input: 4000000, // $4
      output: 20000000, // $20
      cacheWrite: 5000000, // $5
      cacheRead: 200000, // $0.20
    ),
  );

  static const _best = AiModel(
    id: 'claude-fable-5-2',
    name: 'Claude Fable 5.2',
    tier: AiTier.best,
    prices: ModelPrices(
      input: 8000000, // $8
      output: 40000000, // $40
      cacheWrite: 10000000, // $10
      cacheRead: 200000, // $0.20
    ),
  );

  /// From cheapest to strongest.
  static const models = <AiModel>[_economy, _balanced, _advanced, _best];

  /// The model used until another is chosen: the balanced one.
  static const defaultModel = _balanced;

  /// The model with [id], or null when the app doesn't offer it.
  static AiModel? byId(String? id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// The model with [id], or [defaultModel] when there's none (no choice
  /// yet, or one the app no longer offers).
  static AiModel resolve(String? id) => byId(id) ?? defaultModel;
}
