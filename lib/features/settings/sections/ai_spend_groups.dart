import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/repositories/ai_usage_repository.dart';
import '../../../domain/models/ai_limits.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/services/ai_cost.dart';
import '../../assistant/application/ai_budget.dart';
import '../../assistant/application/ai_settings.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

/// Settings › AI below the key: which model JARVIS uses, the monthly warn
/// and stop amounts with this month's spend, the reply length and timeout,
/// and (folded away) the prices the spend is worked out with. Every
/// control waits for the Use AI switch; the spend shows either way.
class AiSpendGroups extends ConsumerStatefulWidget {
  const AiSpendGroups({super.key});

  @override
  ConsumerState<AiSpendGroups> createState() => _AiSpendGroupsState();
}

class _AiSpendGroupsState extends ConsumerState<AiSpendGroups> {
  /// Whether the Prices area is unfolded.
  bool _showPrices = false;

  final _warnFocus = FocusNode(debugLabel: 'ai-warn-at');
  final _pricesToggleFocus = FocusNode(debugLabel: 'ai-prices-toggle');

  @override
  void dispose() {
    _warnFocus.dispose();
    _pricesToggleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final enabled = s.aiEnabled;
    final model = ref.watch(aiModelProvider);
    final limits = ref.watch(aiLimitsProvider);
    // What the store holds, for the fields to say when the value in force
    // (kept after a failed save) isn't saved yet.
    final stored = ref.watch(storedSettingsProvider);
    final storedLimits = AiLimits.of(
      warnAtCents: stored.aiWarnAtCents,
      stopAtCents: stored.aiStopAtCents,
    );
    final actions = AiSettingsActions.of(context);
    final options = [
      for (final m in AiModelDefaults.models)
        _ModelOption(
          key: Key('ai-model-${m.id}'),
          model: m,
          prices: effectivePrices(m, s.aiPriceOverrides),
          longPrices: _longPrices(m, s.aiPriceOverrides),
          selected: m.id == model.id,
          onTap: enabled ? () => actions.setModel(m.id) : null,
        ),
    ];
    return Column(
      children: [
        SettingsGroup(
          key: const Key('ai-model-group'),
          title: 'Model',
          info:
              'The Claude model JARVIS sends every request to, from the '
              'cheapest (Economy) to the strongest (Best); Balanced is the '
              'default. Hover a model for its prices per million tokens.',
          children: [
            // All side by side when they fit, else two to a row, else one
            // under another: never a row with a lone model at its end.
            LayoutBuilder(
              builder: (context, box) {
                final each = MediaQuery.textScalerOf(context).scale(190);
                final perRow = [
                  options.length,
                  2,
                  1,
                ].firstWhere((n) => n == 1 || box.maxWidth >= each * n);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var r = 0; r < options.length; r += perRow) ...[
                      if (r > 0) const SizedBox(height: Insets.sm),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = r; i < r + perRow; i++) ...[
                            if (i > r) const SizedBox(width: Insets.sm),
                            Expanded(
                              child: i < options.length
                                  ? options[i]
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          key: const Key('ai-limit-group'),
          title: 'Monthly limit',
          info:
              'Counted from the 1st of each month, in your local time. '
              'Requests still running count at the most they could cost. '
              'Anthropic’s bill is the final word and may differ slightly.',
          children: [
            SettingRow(
              label: 'This month so far',
              control: _MonthSpendMeter(
                limits: limits,
                // The next control: Warn at, or (while AI is off and the
                // fields wait) the Prices toggle.
                onMoving: () =>
                    (enabled ? _warnFocus : _pricesToggleFocus).requestFocus(),
              ),
            ),
            SettingRow(
              label: 'Warn at',
              help:
                  'A warning shows once this month’s AI spend reaches this '
                  'amount. It must be below Stop at.',
              control: _CommitField<int>(
                fieldKey: const Key('ai-warn-at'),
                focusNode: _warnFocus,
                label: 'Warn at',
                enabled: enabled,
                current: limits.warnAtCents,
                stored: storedLimits.warnAtCents,
                format: _dollarsText,
                parse: (t) =>
                    parseWarnAmount(t, stopCents: limits.stopAtCents).cents,
                error: (t) =>
                    parseWarnAmount(t, stopCents: limits.stopAtCents).error,
                onCommit: actions.setWarnAt,
                prefix: r'$',
              ),
            ),
            SettingRow(
              label: 'Stop at',
              help:
                  'No request that could take this month’s AI spend past '
                  'this amount is sent. At most '
                  '${formatUsd(aiStopCapCents)}; it can be lowered.',
              control: _CommitField<int>(
                fieldKey: const Key('ai-stop-at'),
                label: 'Stop at',
                enabled: enabled,
                current: limits.stopAtCents,
                stored: storedLimits.stopAtCents,
                format: _dollarsText,
                parse: (t) => parseStopAmount(t).cents,
                error: (t) => parseStopAmount(t).error,
                onCommit: actions.setStopAt,
                prefix: r'$',
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Requests',
          children: [
            SettingRow(
              label: 'Max reply length',
              help:
                  'The most tokens one reply may use, thinking included, '
                  'from ${aiMaxOutputTokensRange.min} to '
                  '${aiMaxOutputTokensRange.max}. Each request is checked '
                  'against the limit as if it used all of them.',
              control: _CommitField<int>(
                fieldKey: const Key('ai-max-output'),
                label: 'Max reply length',
                enabled: enabled,
                current: s.aiMaxOutputTokens,
                stored: stored.aiMaxOutputTokens,
                format: (v) => '$v',
                parse: parseMaxOutputTokens,
                error: (t) => parseMaxOutputTokens(t) == null
                    ? 'Whole tokens, ${aiMaxOutputTokensRange.min} to '
                          '${aiMaxOutputTokensRange.max}'
                    : null,
                onCommit: actions.setMaxOutputTokens,
                suffix: 'tokens',
              ),
            ),
            SettingRow(
              label: 'Timeout',
              help:
                  'How long to wait for Anthropic before giving up, from '
                  '${aiTimeoutSecondsRange.min} to '
                  '${aiTimeoutSecondsRange.max} seconds.',
              control: _CommitField<int>(
                fieldKey: const Key('ai-timeout'),
                label: 'Timeout',
                enabled: enabled,
                current: s.aiTimeoutSeconds,
                stored: stored.aiTimeoutSeconds,
                format: (v) => '$v',
                parse: parseTimeoutSeconds,
                error: (t) => parseTimeoutSeconds(t) == null
                    ? 'Whole seconds, ${aiTimeoutSecondsRange.min} to '
                          '${aiTimeoutSecondsRange.max}'
                    : null,
                onCommit: actions.setTimeout,
                suffix: 'sec',
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Prices',
          info:
              'Anthropic’s list prices per million tokens, checked on '
              '${AiModelDefaults.checkedOn}. If Anthropic raises a price, '
              'correct it here and this month’s figures use it from then '
              'on. A correction can only raise a price, so a typing slip '
              'never lets spend look lower; Reset goes back to the list '
              'price.',
          trailing: TextButton.icon(
            key: const Key('ai-prices-toggle'),
            focusNode: _pricesToggleFocus,
            onPressed: () => setState(() => _showPrices = !_showPrices),
            icon: Icon(
              _showPrices
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              size: 18,
            ),
            label: Text(_showPrices ? 'Hide' : 'Show'),
          ),
          children: [
            if (!_showPrices)
              Text(
                s.aiPriceOverrides.isEmpty
                    ? 'Anthropic’s list prices'
                    : 'Corrected for ${s.aiPriceOverrides.length} of '
                          '${AiModelDefaults.models.length} models',
                key: const Key('ai-prices-summary'),
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.glass.textPrimary,
                ),
              )
            else
              for (final m in AiModelDefaults.models)
                _PriceEditor(
                  key: Key('ai-prices-${m.id}'),
                  model: m,
                  prices: effectivePrices(m, s.aiPriceOverrides),
                  storedPrices: effectivePrices(m, stored.aiPriceOverrides),
                  longPrices: _longPrices(m, s.aiPriceOverrides),
                  corrected: s.aiPriceOverrides.containsKey(m.id),
                  enabled: enabled,
                  onSave: (p) => actions.setPrices(m.id, p),
                  onReset: () => actions.resetPrices(m.id),
                ),
          ],
        ),
      ],
    );
  }
}

/// [model]'s long-prompt prices with [overrides] applied, or null when it
/// has no long-prompt card.
ModelPrices? _longPrices(AiModel model, Map<String, ModelPrices> overrides) {
  final long = model.longPrompt;
  return long == null
      ? null
      : pricesForPrompt(model, long.aboveTokens + 1, overrides);
}

/// [cents] as typed into an amount field: "50.00".
String _dollarsText(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

/// A model to pick: its name and tier, with its prices in the tooltip.
class _ModelOption extends StatelessWidget {
  const _ModelOption({
    super.key,
    required this.model,
    required this.prices,
    required this.longPrices,
    required this.selected,
    required this.onTap,
  });

  final AiModel model;
  final ModelPrices prices;

  /// The long-prompt prices in force, for the models that have them.
  final ModelPrices? longPrices;
  final bool selected;

  /// Null while AI is off.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final on = onTap != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.md),
      side: BorderSide(
        color: selected ? g.accent : g.border,
        width: selected ? 2 : 1,
      ),
    );
    final long = model.longPrompt;
    final longP = longPrices;
    final tip = StringBuffer(
      '${model.tier.label}: ${formatPerMillion(prices.input)} per million '
      'tokens in, ${formatPerMillion(prices.output)} out. Cache writes '
      '${formatPerMillion(prices.cacheWrite)}, cache reads '
      '${formatPerMillion(prices.cacheRead)}.',
    );
    if (long != null && longP != null) {
      tip.write(
        ' Prompts over ${_thousands(long.aboveTokens)} tokens: '
        '${formatPerMillion(longP.input)} in, '
        '${formatPerMillion(longP.output)} out.',
      );
    }
    if (!on) tip.write(' Turn on Use AI to change the model.');
    final text = on ? g.textPrimary : g.textSecondary;
    return Tooltip(
      message: tip.toString(),
      child: Semantics(
        button: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        enabled: on,
        label: '${model.name}, ${model.tier.label}',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: selected ? g.accent.withValues(alpha: 0.16) : g.surface,
          shape: shape,
          child: InkWell(
            onTap: onTap,
            customBorder: shape,
            child: FocusRing(
              shape: shape,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Insets.md,
                  vertical: Insets.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 18,
                      color: selected ? g.accent : g.textSecondary,
                    ),
                    const SizedBox(width: Insets.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            model.name,
                            style: context.text.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: text,
                            ),
                          ),
                          Text(
                            model.tier.label,
                            style: context.text.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: g.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _thousands(int n) {
  final s = '$n';
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

/// "$12.34 of $50.00" in bold over a meter that turns amber at the warn
/// amount and red at the stop amount.
class _MonthSpendMeter extends ConsumerWidget {
  const _MonthSpendMeter({required this.limits, required this.onMoving});

  final AiLimits limits;

  /// See [_FutureSpendNote.onMoving].
  final VoidCallback onMoving;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final spend = ref.watch(monthSpendProvider);
    return switch (spend) {
      AsyncData(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _meter(context, value),
          if (value.carriedMicros > 0)
            _RestoredSpendNote(micros: value.carriedMicros),
          _FutureSpendNote(onMoving: onMoving),
        ],
      ),
      AsyncError() => Row(
        key: const Key('ai-month-error'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_rounded,
            size: 18,
            color: AppPalette.dangerText(isDark: g.isDark),
          ),
          const SizedBox(width: Insets.sm),
          Flexible(
            child: Text(
              'Couldn’t add up this month’s spend. Restart Personal OS; '
              'until then, requests are still checked against the limit.',
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: g.textPrimary,
              ),
            ),
          ),
        ],
      ),
      _ => const SizedBox(
        key: Key('ai-month-loading'),
        width: 120,
        height: 40,
        child: LoadingState(),
      ),
    };
  }

  Widget _meter(BuildContext context, MonthSpend spend) {
    final g = context.glass;
    final micros = spend.totalMicros;
    final used = centsUp(micros);
    final ratio = (micros / limits.stopMicros).clamp(0.0, 1.0);
    final stopped = micros >= limits.stopMicros;
    final warned = micros >= limits.warnMicros;
    final color = stopped
        ? AppPalette.dangerText(isDark: g.isDark)
        : warned
        ? AppPalette.warningText(isDark: g.isDark)
        : g.accent;
    // Words as well as colour, so the state never rests on colour alone.
    final status = stopped
        ? 'Limit reached'
        : warned
        ? 'Warning reached'
        : null;
    final label = '${formatUsd(used)} of ${formatUsd(limits.stopAtCents)}';
    return Semantics(
      key: const Key('ai-month-meter-semantics'),
      label: 'This month so far: $label${status == null ? '' : '. $status'}',
      excludeSemantics: true,
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(260),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Insets.sm,
              runSpacing: Insets.xs,
              children: [
                Text.rich(
                  key: const Key('ai-month-spend'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: formatUsd(used),
                        style: context.text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: g.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: ' of ${formatUsd(limits.stopAtCents)}',
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: g.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (status != null)
                  Row(
                    key: const Key('ai-month-status'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        stopped ? Icons.block_rounded : Icons.warning_rounded,
                        size: 16,
                        color: color,
                      ),
                      const SizedBox(width: Insets.xs),
                      Text(
                        status,
                        style: context.text.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: Insets.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.sm),
              child: LinearProgressIndicator(
                key: const Key('ai-month-meter'),
                value: ratio,
                minHeight: 8,
                color: color,
                backgroundColor: g.textSecondary.withValues(alpha: 0.18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Under the meter, only when the spend in force includes [micros] the
/// database no longer holds (a backup was restored, another database file
/// opened, or usage rows went missing): the meter counts it, and this says
/// why. The amount stays as new spend settles; it resets with the month.
class _RestoredSpendNote extends StatelessWidget {
  const _RestoredSpendNote({required this.micros});

  final int micros;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(260),
      child: Padding(
        padding: const EdgeInsets.only(top: Insets.sm),
        child: Tooltip(
          message:
              'Personal OS keeps this month’s spend outside the database '
              'too. Restoring an older backup or opening another database '
              'file takes rows away, but never lowers the month: what they '
              'held still counts, and new spend adds to it. This only '
              'resets when the new month starts.',
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.history_rounded,
                  size: 16,
                  color: g.textSecondary,
                ),
              ),
              const SizedBox(width: Insets.xs),
              Expanded(
                child: Text(
                  'Includes ${formatUsd(centsUp(micros))} counted earlier '
                  'this month that the database no longer holds.',
                  key: const Key('ai-restored-spend'),
                  style: context.text.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: g.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Under the meter, only when some of the spend is dated after today (the
/// PC's clock was ahead): how much, and a button that dates it now after
/// asking. While the amount loads or can't be read, nothing shows: the
/// meter above already counts it either way.
class _FutureSpendNote extends ConsumerStatefulWidget {
  const _FutureSpendNote({required this.onMoving});

  /// Gives the keyboard to the control after the button, which goes away
  /// once the spend is moved.
  final VoidCallback onMoving;

  @override
  ConsumerState<_FutureSpendNote> createState() => _FutureSpendNoteState();
}

class _FutureSpendNoteState extends ConsumerState<_FutureSpendNote> {
  final _buttonFocus = FocusNode(debugLabel: 'ai-future-move');

  @override
  void dispose() {
    _buttonFocus.dispose();
    super.dispose();
  }

  Future<void> _move(int micros) async {
    final actions = AiSettingsActions.of(context);
    final amount = formatUsd(centsUp(micros));
    final ok = await confirmAction(
      context,
      title: 'Move this spend to today?',
      message:
          'The $amount recorded with a date after today gets today’s date. '
          'It still counts this month and stops counting from next month.',
      confirmLabel: 'Move to today',
      destructive: false,
    );
    if (!ok || !mounted) return;
    // The button goes once the dates change: the keyboard moves on to
    // the next control in the group now, and comes back if the move fails.
    widget.onMoving();
    final moved = await actions.moveFutureSpendToToday(micros);
    if (!moved && mounted) _buttonFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final micros = ref.watch(futureSpendProvider).value ?? 0;
    if (micros <= 0) return const SizedBox.shrink();
    final g = context.glass;
    final warn = AppPalette.warningText(isDark: g.isDark);
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(260),
      child: Padding(
        padding: const EdgeInsets.only(top: Insets.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.schedule_rounded, size: 16, color: warn),
                ),
                const SizedBox(width: Insets.xs),
                Expanded(
                  child: Text(
                    'Includes ${formatUsd(centsUp(micros))} recorded with a '
                    'date after today (the PC clock was ahead).',
                    key: const Key('ai-future-spend'),
                    style: context.text.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: g.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            Tooltip(
              message:
                  'Gives that spend today’s date. It still counts this month '
                  'and stops counting from next month, instead of counting '
                  'in every month until the date it was recorded with.',
              child: TextButton.icon(
                key: const Key('ai-future-move'),
                focusNode: _buttonFocus,
                onPressed: () => _move(micros),
                icon: const Icon(Icons.event_available_rounded, size: 18),
                label: const Text('Move to today'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One model's four prices, each saved on its own, with Reset once any is
/// corrected.
class _PriceEditor extends StatelessWidget {
  const _PriceEditor({
    super.key,
    required this.model,
    required this.prices,
    required this.storedPrices,
    required this.longPrices,
    required this.corrected,
    required this.enabled,
    required this.onSave,
    required this.onReset,
  });

  final AiModel model;
  final ModelPrices prices;

  /// The prices the store holds, which differ from [prices] while a raise
  /// whose save failed is kept in force.
  final ModelPrices storedPrices;

  /// The long-prompt prices in force, for the models that have them.
  final ModelPrices? longPrices;
  final bool corrected;
  final bool enabled;
  final Future<bool> Function(ModelPrices prices) onSave;
  final Future<bool> Function() onReset;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final long = model.longPrompt;
    final longP = longPrices;
    Widget field(
      String label,
      String part,
      int value,
      int stored,
      int list,
      ModelPrices Function(int v) change,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: context.text.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: g.textSecondary,
          ),
        ),
        const SizedBox(height: Insets.xs),
        _CommitField<int>(
          fieldKey: Key('ai-price-${model.id}-$part'),
          label: '${model.name} $label price per million tokens',
          enabled: enabled,
          current: value,
          stored: stored,
          format: (v) => formatPerMillion(v).substring(1).replaceAll(',', ''),
          parse: (t) => parsePriceCorrection(t, listMicros: list).micros,
          error: (t) => parsePriceCorrection(t, listMicros: list).error,
          onCommit: (v) => onSave(change(v)),
          prefix: r'$',
          suffix: '/ 1M',
          width: 150,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Insets.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Insets.sm,
            runSpacing: Insets.xs,
            children: [
              Text(
                model.name,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: g.textPrimary,
                ),
              ),
              if (long != null && longP != null)
                Tooltip(
                  message:
                      'Prompts over ${_thousands(long.aboveTokens)} tokens '
                      'pay the long-prompt prices '
                      '(${formatPerMillion(longP.input)} in, '
                      '${formatPerMillion(longP.output)} out). A correction '
                      'raises them in proportion.',
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 15,
                    color: g.textSecondary,
                  ),
                ),
              Pill(
                label: corrected ? 'Corrected' : 'List price',
                color: corrected ? AppPalette.warning : g.textSecondary,
                textColor: corrected
                    ? AppPalette.warningText(isDark: g.isDark)
                    : null,
              ),
              TextButton.icon(
                key: Key('ai-prices-reset-${model.id}'),
                onPressed: enabled && corrected ? onReset : null,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: Insets.xs),
          Wrap(
            spacing: Insets.sm,
            runSpacing: Insets.sm,
            children: [
              field(
                'Input',
                'input',
                prices.input,
                storedPrices.input,
                model.prices.input,
                (v) => prices.copyWith(input: v),
              ),
              field(
                'Output',
                'output',
                prices.output,
                storedPrices.output,
                model.prices.output,
                (v) => prices.copyWith(output: v),
              ),
              field(
                'Cache write',
                'cache-write',
                prices.cacheWrite,
                storedPrices.cacheWrite,
                model.prices.cacheWrite,
                (v) => prices.copyWith(cacheWrite: v),
              ),
              field(
                'Cache read',
                'cache-read',
                prices.cacheRead,
                storedPrices.cacheRead,
                model.prices.cacheRead,
                (v) => prices.copyWith(cacheRead: v),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A field that saves when Enter is pressed or it loses focus, and only a
/// value [parse] accepts that differs from [current]. [error] says what's
/// wrong with the text as it's typed. A change of [current] made elsewhere
/// (a Reset) shows here, unless the field holds an edit of its own.
class _CommitField<T> extends StatefulWidget {
  const _CommitField({
    required this.fieldKey,
    required this.label,
    required this.enabled,
    required this.current,
    required this.stored,
    required this.format,
    required this.parse,
    required this.error,
    required this.onCommit,
    this.focusNode,
    this.prefix,
    this.suffix,
    this.width = 170,
  });

  final Key fieldKey;

  /// The field's focus node, when the screen moves the keyboard to it;
  /// otherwise the field has its own.
  final FocusNode? focusNode;

  /// What a screen reader calls the field.
  final String label;
  final bool enabled;
  final T current;

  /// The value the store holds: when [current] is a value kept after its
  /// save failed (a tightening), the field says it isn't saved yet until
  /// this catches up.
  final T stored;
  final String Function(T value) format;
  final T? Function(String text) parse;
  final String? Function(String text) error;
  final Future<bool> Function(T value) onCommit;
  final String? prefix;
  final String? suffix;

  /// The field's width at normal text size; it grows with the text.
  final double width;

  @override
  State<_CommitField<T>> createState() => _CommitFieldState<T>();
}

class _CommitFieldState<T> extends State<_CommitField<T>> {
  late final _controller = TextEditingController(
    text: widget.format(widget.current),
  );
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  String? _error;

  /// The value last handed to onCommit, until [current] catches up: a
  /// second commit of it (Enter, then leaving the field) isn't sent again.
  T? _sent;

  /// The value whose save just failed: the field keeps showing it, and
  /// Enter (or leaving the field) sends it again until a save succeeds.
  T? _unsaved;

  /// [current] when [_unsaved] was sent: the stored value the setting went
  /// back to when its save failed.
  T? _unsavedOver;

  /// Whether a save is on its way. Meanwhile [current] moves to the value
  /// sent and, if the save fails, back again: the result decides what the
  /// field shows, not those moves.
  bool _saving = false;

  static const _notSaved = 'Not saved. Press Enter to try again.';
  static const _inForceNotSaved =
      'In force now, not saved yet. Press Enter to save.';

  /// What the field says about [_unsaved]: in force but not saved (the
  /// stricter value was kept), or not saved and not in force.
  String? get _unsavedMark {
    final unsaved = _unsaved;
    if (unsaved == null) return null;
    if (unsaved != widget.current) return _notSaved;
    return unsaved == widget.stored ? null : _inForceNotSaved;
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(_CommitField<T> old) {
    super.didUpdateWidget(old);
    // Another save wrote the value kept in force: nothing left to save.
    if (!_saving &&
        _unsaved != null &&
        widget.current == _unsaved &&
        widget.stored == _unsaved) {
      _unsaved = null;
      _unsavedOver = null;
    }
    if (old.current == widget.current || _saving) return;
    // The setting went back to the stored value after the failed save:
    // the field keeps the unsaved value and its mark.
    if (_unsaved != null && widget.current == _unsavedOver) return;
    _sent = null;
    if (widget.current != _unsaved) {
      _unsaved = null;
      _unsavedOver = null;
    }
    // Shows the new value unless the field holds an edit of its own (text
    // that isn't the value it showed before).
    if (!_focus.hasFocus || widget.parse(_controller.text) == old.current) {
      _controller.text = widget.format(widget.current);
      _error = null;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    if (widget.focusNode == null) _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  Future<void> _commit() async {
    if (!widget.enabled || !mounted) return;
    final text = _controller.text;
    final error = widget.error(text);
    setState(() => _error = error);
    if (error != null) return;
    final value = widget.parse(text);
    if (value == null || value == _sent) return;
    if (value == widget.current && value != _unsaved) return;
    _sent = value;
    final over = widget.current;
    _saving = true;
    final bool saved;
    try {
      saved = await widget.onCommit(value);
    } finally {
      _saving = false;
    }
    if (!mounted) return;
    if (saved) {
      _unsaved = null;
      _unsavedOver = null;
      return;
    }
    // The action has shown why and left the stricter of the stored and
    // the typed value in force; the field keeps the typed value, says
    // which, and lets the next Enter try again.
    setState(() {
      _sent = null;
      _unsaved = value;
      _unsavedOver = over;
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: MediaQuery.textScalerOf(context).scale(widget.width),
    child: Semantics(
      label: widget.label,
      child: TextField(
        key: widget.fieldKey,
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$ ]')),
        ],
        textInputAction: TextInputAction.done,
        onChanged: (t) => setState(() => _error = widget.error(t)),
        onSubmitted: (_) => _commit(),
        // Enter saves and leaves the keyboard here, for the next change.
        onEditingComplete: () {},
        // Grey while AI is off, so it reads as waiting for the switch.
        style: context.text.bodyMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: widget.enabled
              ? context.glass.textPrimary
              : context.glass.textSecondary,
        ),
        decoration: InputDecoration(
          isDense: true,
          prefixText: widget.prefix,
          suffixText: widget.suffix,
          errorText: _error ?? _unsavedMark,
          // Room for the longest message (a refused price correction) in
          // the narrow price fields, never cut short.
          errorMaxLines: 6,
        ),
      ),
    ),
  );
}
