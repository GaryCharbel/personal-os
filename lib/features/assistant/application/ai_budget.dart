import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/repositories/ai_usage_repository.dart';
import '../../../domain/models/ai_limits.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/services/budget_guard.dart';

/// The model JARVIS uses: the one chosen in Settings › AI, or the default.
final aiModelProvider = Provider<AiModel>(
  (ref) => AiModelDefaults.resolve(
    ref.watch(settingsProvider.select((s) => s.aiModelId)),
  ),
);

/// The monthly warn and stop amounts in force.
final aiLimitsProvider = Provider<AiLimits>((ref) {
  final warn = ref.watch(settingsProvider.select((s) => s.aiWarnAtCents));
  final stop = ref.watch(settingsProvider.select((s) => s.aiStopAtCents));
  return AiLimits.of(warnAtCents: warn, stopAtCents: stop);
});

/// The calendar month the spend counts toward; moves on at local
/// midnight on the 1st.
final aiSpendMonthProvider = Provider<(DateTime, DateTime)>(
  (ref) => spendMonth(ref.watch(todayProvider)),
);

/// This month's AI spend, settled and reserved, kept current: everything
/// from the start of the month on, so a clock moved back hides nothing.
final monthSpendProvider = StreamProvider<MonthSpend>((ref) {
  final (from, _) = ref.watch(aiSpendMonthProvider);
  return ref.watch(aiUsageRepositoryProvider).watchMonthSpend(from);
});
