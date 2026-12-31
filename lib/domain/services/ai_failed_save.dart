/// What stays in force when saving an AI setting fails: the stricter of
/// the stored value and the one that couldn't be saved. A change that
/// tightens spending (AI off, a lower limit, a shorter reply, a higher
/// price correction) holds for the rest of the session and is written with
/// the next save that succeeds; one that loosens it goes back to the stored
/// value. After a restart the stored value loads, so nothing looser than
/// what was stored is ever in force.
library;

import '../models/ai_limits.dart';
import '../models/ai_model_defaults.dart';
import '../models/app_settings.dart';

/// [attempted] with each AI setting replaced by the stricter of it and
/// [stored]'s: AI off wins; the lower stop and warn amounts win (the warning
/// stays below the stop amount); the shorter max reply wins; the timeout
/// and the model stay as stored (neither changes what may be spent); for
/// each price the higher of the two corrections wins; a billing stop that
/// either has stays (the stored stamp first); and consent counts only when
/// both have it (the stored stamp). The other settings are [attempted]'s.
AppSettings stricterAiSettings({
  required AppSettings stored,
  required AppSettings attempted,
}) {
  final s = AiLimits.of(
    warnAtCents: stored.aiWarnAtCents,
    stopAtCents: stored.aiStopAtCents,
  );
  final a = AiLimits.of(
    warnAtCents: attempted.aiWarnAtCents,
    stopAtCents: attempted.aiStopAtCents,
  );
  final limits = AiLimits.of(
    warnAtCents: _min(s.warnAtCents, a.warnAtCents),
    stopAtCents: _min(s.stopAtCents, a.stopAtCents),
  );
  return attempted.copyWith(
    aiEnabled: stored.aiEnabled && attempted.aiEnabled,
    aiStopAtCents: limits.stopAtCents,
    aiWarnAtCents: limits.warnAtCents,
    aiMaxOutputTokens: _min(
      stored.aiMaxOutputTokens,
      attempted.aiMaxOutputTokens,
    ),
    aiTimeoutSeconds: stored.aiTimeoutSeconds,
    aiModelId: stored.aiModelId,
    aiPriceOverrides: _higherPrices(
      stored.aiPriceOverrides,
      attempted.aiPriceOverrides,
    ),
    aiBillingStoppedAt:
        stored.aiBillingStoppedAt ?? attempted.aiBillingStoppedAt,
    aiConsentAt: stored.aiConsentAt != null && attempted.aiConsentAt != null
        ? stored.aiConsentAt
        : null,
  );
}

/// The settings in force after the save of [attempted] (made from [before])
/// failed, when the settings are [current] now and [stored] is what the
/// store holds. Only the AI settings the failed change made, and that
/// nothing has changed again since, move: to the stricter of [stored]'s and
/// [attempted]'s ([stricterAiSettings]). Anything else changed meanwhile
/// (the theme, another save still on its way) is kept as it is now.
AppSettings settingsAfterFailedAiSave({
  required AppSettings before,
  required AppSettings attempted,
  required AppSettings current,
  required AppSettings stored,
}) {
  final strict = stricterAiSettings(stored: stored, attempted: attempted);
  T pick<T>(T Function(AppSettings s) field) {
    final made = field(attempted);
    final changed = field(before) != made && field(current) == made;
    return changed ? field(strict) : field(current);
  }

  final prices = {...current.aiPriceOverrides};
  final models = {
    ...before.aiPriceOverrides.keys,
    ...attempted.aiPriceOverrides.keys,
  };
  for (final id in models) {
    final made = attempted.aiPriceOverrides[id];
    if (before.aiPriceOverrides[id] == made ||
        current.aiPriceOverrides[id] != made) {
      continue;
    }
    final kept = strict.aiPriceOverrides[id];
    if (kept == null) {
      prices.remove(id);
    } else {
      prices[id] = kept;
    }
  }

  final limits = AiLimits.of(
    warnAtCents: pick((s) => s.aiWarnAtCents),
    stopAtCents: pick((s) => s.aiStopAtCents),
  );
  return current.copyWith(
    aiEnabled: pick((s) => s.aiEnabled),
    aiStopAtCents: limits.stopAtCents,
    aiWarnAtCents: limits.warnAtCents,
    aiMaxOutputTokens: pick((s) => s.aiMaxOutputTokens),
    aiTimeoutSeconds: pick((s) => s.aiTimeoutSeconds),
    aiModelId: pick((s) => s.aiModelId),
    aiPriceOverrides: prices,
    aiBillingStoppedAt: pick((s) => s.aiBillingStoppedAt),
    aiConsentAt: pick((s) => s.aiConsentAt),
  );
}

int _min(int a, int b) => a < b ? a : b;

/// For every model corrected in either map, the higher of the two prices
/// (a model left uncorrected counts at its list price), one price at a time.
Map<String, ModelPrices> _higherPrices(
  Map<String, ModelPrices> stored,
  Map<String, ModelPrices> attempted,
) {
  final out = <String, ModelPrices>{};
  for (final id in {...stored.keys, ...attempted.keys}) {
    final list = AiModelDefaults.byId(id)?.prices;
    final s = stored[id] ?? list;
    final a = attempted[id] ?? list;
    if (s == null || a == null) {
      // A model this version doesn't know: keep whichever correction exists.
      out[id] = (s ?? a)!;
      continue;
    }
    out[id] = s.copyWith(
      input: _max(s.input, a.input),
      output: _max(s.output, a.output),
      cacheWrite: _max(s.cacheWrite, a.cacheWrite),
      cacheRead: _max(s.cacheRead, a.cacheRead),
    );
  }
  return out;
}

int _max(int a, int b) => a > b ? a : b;
