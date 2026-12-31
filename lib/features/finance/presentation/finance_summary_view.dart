import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/charts.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/finance.dart';
import '../application/finance_summary.dart';
import '../application/finance_summary_providers.dart';
import 'finance_trend_chart.dart';
import 'transaction_editor.dart';

/// The Finance page's Summary view: the last 3, 6 or 12 months ending
/// with this month, per side and currency (never converted, Work and
/// Personal never added together): income, expenses and net, a month by
/// month chart and where the money went. Follows the Work/Personal view.
///
/// Keys: 1, 2 and 3 pick 3, 6 or 12 months; N (or Ctrl+N) adds a
/// transaction on today. Page Up, Page Down and Home, which move the
/// Month view's month, do nothing here.
class FinanceSummaryView extends ConsumerStatefulWidget {
  const FinanceSummaryView({super.key, this.viewSwitch});

  /// The page's view switch, shown with the header's actions.
  final Widget? viewSwitch;

  @override
  ConsumerState<FinanceSummaryView> createState() => _FinanceSummaryViewState();
}

class _FinanceSummaryViewState extends ConsumerState<FinanceSummaryView> {
  void _add() => showTransactionEditor(context, day: ref.read(todayProvider));

  @override
  Widget build(BuildContext context) {
    final period = ref.watch(financeSummaryPeriodProvider);
    final setPeriod = ref.read(financeSummaryPeriodProvider.notifier).set;
    final window = ref.watch(financeSummaryWindowProvider);
    final side = ref.watch(environmentFilterProvider).environment;
    final month = DateFormat('MMMM yyyy');
    final span =
        '${month.format(window.fromMonth)} – '
        '${month.format(addMonths(window.fromMonth, window.months - 1))}';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): _add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _add,
        for (final (i, p) in SummaryPeriod.values.indexed)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
          ): () =>
              setPeriod(p),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          key: const Key('finance-summary-view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: side == null ? 'Finance' : 'Finance · ${side.label}',
              info:
                  'Income, expenses and net over the last months, ending with '
                  'this month. Each currency is added up on its own and never '
                  'converted, and Work and Personal are never added together: '
                  'viewing both, each side has its own figures. Categories '
                  'written with different capitals count as one. 1, 2 and 3 '
                  'pick 3, 6 or 12 months; N adds a transaction.',
              actions: [
                Tooltip(
                  message: 'New transaction (N)',
                  child: FilledButton.icon(
                    key: const Key('finance-new'),
                    onPressed: _add,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New transaction'),
                  ),
                ),
                ?widget.viewSwitch,
              ],
              // The period and its switch on one line while they fit;
              // with large text the switch goes under the period.
              bottom: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Insets.md,
                  runSpacing: Insets.sm,
                  children: [
                    Text(
                      span,
                      key: const Key('finance-period-label'),
                      style: context.text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SegmentToggle<SummaryPeriod>(
                      key: const Key('finance-period'),
                      value: period,
                      options: [
                        for (final (i, p) in SummaryPeriod.values.indexed)
                          SegmentOption(
                            p,
                            p.label,
                            tooltip: 'The last ${p.label} (${i + 1})',
                          ),
                      ],
                      onChanged: setPeriod,
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: _Body(period: period)),
          ],
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.period});

  final SummaryPeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(financePeriodSummaryProvider);
    void retry() => ref.invalidate(financePeriodSummaryProvider);

    if (summary.hasError) {
      return ErrorState(
        key: const Key('summary-error'),
        error: summaryErrorText(summary.error!, period: period),
        what: 'Couldn’t put the summary together.',
        // A backup holds the same entries: it wouldn't add up either.
        backupAdvice: !isTotalTooLarge(summary.error!),
        onRetry: retry,
      );
    }
    final sides = summary.value;
    if (sides == null) return const LoadingState();
    final phrase = 'the last ${period.label}';
    if (sides.every((s) => !s.hasEntries)) {
      return ListView(
        key: const Key('finance-summary'),
        padding: const EdgeInsets.fromLTRB(
          Insets.xxl,
          0,
          Insets.xxl,
          Insets.xxl,
        ),
        children: [
          GlassCard(
            child: EmptyState(
              key: const Key('summary-empty'),
              compact: true,
              icon: Icons.insights_rounded,
              title: 'Nothing in $phrase',
              message: period == SummaryPeriod.twelve
                  ? 'To add what came in or went out, press N.'
                  : 'To add what came in or went out, press N. Press 3 to '
                        'look back 12 months.',
            ),
          ),
        ],
      );
    }
    return ListView(
      key: const Key('finance-summary'),
      padding: const EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.xxl),
      children: [
        for (final s in sides)
          if (!s.hasEntries) ...[
            GlassCard(
              child: EmptyState(
                key: ValueKey('summary-side-empty-${s.environment.name}'),
                compact: true,
                icon: Icons.account_balance_wallet_outlined,
                title: 'Nothing on ${s.environment.label} in $phrase',
                message:
                    'Entries added on the ${s.environment.label} side show '
                    'here.',
              ),
            ),
            const SizedBox(height: Insets.lg),
          ] else
            for (final b in s.currencies) ...[
              _CurrencyCard(
                environment: s.environment,
                block: b,
                phrase: phrase,
              ),
              const SizedBox(height: Insets.lg),
            ],
      ],
    );
  }
}

/// One currency on one side over the period: its figures, its months and
/// its largest spending categories.
class _CurrencyCard extends StatelessWidget {
  const _CurrencyCard({
    required this.environment,
    required this.block,
    required this.phrase,
  });

  final LifeEnvironment environment;
  final CurrencyBlock block;

  /// "the last 6 months".
  final String phrase;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final f = block.figures;
    final code = f.currency;
    final id = '${environment.name}-$code';
    final negative = f.net < 0;
    Widget tile(String what, int minor, IconData icon, Color color) => StatTile(
      key: ValueKey('summary-${what.toLowerCase()}-$id'),
      label: what,
      value: formatAmount(minor, code),
      icon: icon,
      color: color,
      shrinkFigure: true,
      valueColor: what == 'Net' && negative
          ? AppPalette.dangerText(isDark: g.isDark)
          : null,
    );
    final heading = context.text.titleSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: g.textPrimary,
    );
    final trend = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Month by month', style: heading),
        const SizedBox(height: Insets.sm),
        FinanceTrendChart(
          key: ValueKey('summary-trend-$id'),
          months: block.months,
          currency: code,
          semanticLabel: trendDescription(environment, code, block.months),
        ),
      ],
    );
    final categories = block.categories;
    final spending = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Top spending', style: heading),
        const SizedBox(height: Insets.sm),
        if (categories == null)
          Padding(
            key: ValueKey('summary-no-spending-$id'),
            padding: const EdgeInsets.symmetric(vertical: Insets.sm),
            child: Text(
              'Nothing spent in $code in $phrase.',
              style: context.text.bodyMedium?.copyWith(
                color: g.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          MeterList(
            key: ValueKey('summary-categories-$id'),
            color: AppPalette.danger,
            semanticLabel:
                'Top spending categories, ${environment.label}, $code',
            rows: [
              for (final c in categories.items)
                _categoryRow(c, code, categories.totalMinor),
            ],
          ),
      ],
    );
    return SectionCard(
      key: ValueKey('summary-block-$id'),
      title: '${environment.label} · $code',
      info:
          'Over $phrase, in $code on the ${environment.label} side only: '
          'other currencies and the other side have their own figures. '
          'Income bars are solid, expense bars outlined, the line is the '
          'net. Tab to the chart, then Left and Right for each month. Top '
          'spending: the largest categories and their share of what was '
          'spent; the rest are added up under Other. A category whose '
          'total is zero or below is counted in Expenses but left out of '
          'Top spending, so the shares are of the spending listed.',
      trailing: Pill(
        label: environment.label,
        color: AppPalette.environment(environment),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Three across while each has room for a large figure;
          // otherwise one under the other (large text).
          LayoutBuilder(
            builder: (context, constraints) {
              final tiles = [
                tile(
                  'Income',
                  f.income,
                  Icons.north_east_rounded,
                  AppPalette.success,
                ),
                tile(
                  'Expenses',
                  f.expenses,
                  Icons.south_east_rounded,
                  AppPalette.danger,
                ),
                tile(
                  'Net',
                  f.net,
                  Icons.balance_rounded,
                  negative ? AppPalette.danger : AppPalette.blue,
                ),
              ];
              final across =
                  constraints.maxWidth / 3 >=
                  MediaQuery.textScalerOf(context).scale(220);
              if (!across) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, t) in tiles.indexed) ...[
                      if (i > 0) const SizedBox(height: Insets.md),
                      t,
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  for (final (i, t) in tiles.indexed) ...[
                    if (i > 0) const SizedBox(width: Insets.md),
                    Expanded(child: t),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: Insets.lg),
          // Side by side while both have room; otherwise one under the
          // other (a small window, large text).
          LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(900);
              if (!wide) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    trend,
                    const SizedBox(height: Insets.lg),
                    spending,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: trend),
                  const SizedBox(width: Insets.xl),
                  Expanded(flex: 2, child: spending),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  static MeterRow _categoryRow(CategoryShare c, String code, int total) {
    final label = switch (c.kind) {
      CategoryKind.named => c.category!,
      CategoryKind.uncategorised => 'No category',
      CategoryKind.other =>
        'Other (${c.folded} ${c.folded == 1 ? 'category' : 'categories'})',
    };
    final amount = formatAmount(c.totalMinor, code);
    final share = shareText(c.basisPoints);
    return MeterRow(
      id: '${c.kind.name}-${c.category}',
      label: label,
      value: amount,
      detail: share,
      fraction: c.basisPoints / 10000,
      tooltip:
          '$label: $amount, $share of the ${formatAmount(total, code)} '
          'spent',
    );
  }
}
