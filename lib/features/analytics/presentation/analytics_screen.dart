import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/charts.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/analytics.dart';

/// Statistics from what is stored: for now, the tasks finished per day over
/// the last 7 days, 30 days or 12 weeks, in the current Work/Personal view.
class AnalyticsScreen extends ConsumerWidget {
  const AnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final set = ref.read(analyticsPeriodProvider.notifier).set;
    return CallbackShortcuts(
      bindings: {
        for (final (i, p) in AnalyticsPeriod.values.indexed)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
          ): () =>
              set(p),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Analytics',
              info:
                  'Counted from the tasks you have finished: archived ones '
                  'count, reopened or deleted ones don’t. A task counts '
                  'under its current Work/Personal side. Follows the '
                  'Work/Personal view. 1, 2 and 3 switch between 7 days, '
                  '30 days and 12 weeks. Hover a bar for its day, or Tab to '
                  'the chart and use Left and Right.',
              actions: [
                SegmentToggle<AnalyticsPeriod>(
                  key: const Key('analytics-period'),
                  value: period,
                  options: [
                    for (final (i, p) in AnalyticsPeriod.values.indexed)
                      SegmentOption(
                        p,
                        p.label,
                        tooltip: '${_capitalised(p.phrase)} (${i + 1})',
                      ),
                  ],
                  onChanged: set,
                ),
              ],
            ),
            const Expanded(child: _Body()),
          ],
        ),
      ),
    );
  }
}

String _capitalised(String s) => s[0].toUpperCase() + s.substring(1);

class _Body extends ConsumerWidget {
  const _Body();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(completedPerDayProvider);
    return days.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        key: const Key('analytics-error'),
        error: e,
        what: 'Couldn’t count your finished tasks.',
        onRetry: () => ref.invalidate(completedInPeriodProvider),
      ),
      data: (days) => LayoutBuilder(
        builder: (context, constraints) => ListView(
          key: const Key('analytics-body'),
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl,
          ),
          children: [
            _Tiles(summary: completionSummary(days)),
            const SizedBox(height: Insets.lg),
            _PerDayCard(
              days: days,
              chartHeight: chartHeightFor(constraints.maxHeight),
            ),
          ],
        ),
      ),
    );
  }
}

/// The chart's height in a page body [available] pixels tall: what is left
/// below the tiles and the card's header (about 260 px with normal text),
/// from 200 up to 440, so it fills a tall window and still fits 1100x700
/// without scrolling.
double chartHeightFor(double available) =>
    (available - 260).clamp(200.0, 440.0);

/// "Tue 17 Mar" (or "Tue Mar 17"), following the date settings.
String _dayName(DateTime day, DateFormats formats) =>
    '${DateFormat.E().format(day)} ${formats.shortDate(day)}';

/// Completed, daily average and best day.
class _Tiles extends ConsumerWidget {
  const _Tiles({required this.summary});

  final CompletionSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final formats = ref.watch(dateFormatsProvider);
    final best = summary.best;
    final tiles = [
      StatTile(
        key: const Key('analytics-completed'),
        label: 'Completed',
        value: '${summary.total}',
        footnote: _capitalised(period.phrase),
        icon: Icons.check_circle_rounded,
        color: AppPalette.success,
      ),
      Tooltip(
        message: 'Tasks finished, divided by the days in the period',
        child: StatTile(
          key: const Key('analytics-average'),
          label: 'Daily average',
          value: formatAverage(summary.average),
          footnote: 'Tasks a day',
          icon: Icons.speed_rounded,
        ),
      ),
      StatTile(
        key: const Key('analytics-best'),
        label: 'Best day',
        value: best == null ? '–' : '${best.count}',
        footnote: best == null
            ? 'Nothing finished yet'
            : _dayName(best.day, formats),
        icon: Icons.emoji_events_rounded,
        color: AppPalette.warning,
      ),
    ];
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, t) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: Insets.md),
            Expanded(child: t),
          ],
        ],
      ),
    );
  }
}

/// One bar per day of the period.
class _PerDayCard extends ConsumerWidget {
  const _PerDayCard({required this.days, required this.chartHeight});

  final List<DayCompletions> days;
  final double chartHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final env = ref.watch(environmentFilterProvider).environment;
    final today = ref.watch(todayProvider);
    final formats = ref.watch(dateFormatsProvider);
    final total = days.fold<int>(0, (s, d) => s + d.total);
    return SectionCard(
      key: const Key('analytics-per-day'),
      title: 'Completed per day',
      info:
          'One bar per day, today on the right. Hover a bar (or Tab to '
          'the chart and use Left and Right) for its date and how it '
          'splits between Work and Personal.',
      trailing: env == null
          ? null
          : Pill(
              key: const Key('analytics-env-pill'),
              label: '${env.label} only',
              color: chartInk(context, _colorFor(env, context)),
            ),
      child: total == 0
          ? EmptyState(
              key: const Key('analytics-empty'),
              compact: true,
              icon: Icons.insights_rounded,
              title: 'Nothing completed in ${period.phrase}',
              message: env == null
                  ? 'Tasks you finish are counted here, day by day.'
                  : 'Showing ${env.label} tasks only. Switch the view to All '
                        'to count everything, or finish a task to see it here.',
              action: FilledButton.icon(
                key: const Key('analytics-open-tasks'),
                onPressed: () => context.go('/tasks'),
                icon: const Icon(Icons.task_alt_rounded, size: 18),
                label: const Text('Open Tasks'),
              ),
            )
          : BarChart(
              key: const Key('analytics-per-day-chart'),
              height: chartHeight,
              color: _colorFor(env, context),
              semanticLabel:
                  'Tasks completed per day in ${period.phrase}: $total in all',
              bars: [
                for (final (i, d) in days.indexed)
                  ChartBar(
                    value: d.total,
                    tooltip: _tooltip(d, env, formats),
                    emphasis: d.day.isSameDay(today),
                    label: showsAxisLabel(i, days.length)
                        ? (days.length <= 7
                              ? DateFormat.E().format(d.day)
                              : formats.shortDate(d.day))
                        : null,
                  ),
              ],
            ),
    );
  }

  static String _tooltip(
    DayCompletions d,
    LifeEnvironment? env,
    DateFormats formats,
  ) {
    final head = '${_dayName(d.day, formats)}: ${d.total} completed';
    // The split only says something in the All view.
    if (env != null || d.total == 0) return head;
    return '$head (${d.work} Work, ${d.personal} Personal)';
  }

  static Color _colorFor(LifeEnvironment? env, BuildContext context) =>
      switch (env) {
        LifeEnvironment.work => AppPalette.blue,
        LifeEnvironment.personal => AppPalette.violet,
        null => context.glass.accent,
      };
}
