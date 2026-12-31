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
import '../../../domain/services/focus_totals.dart';
import '../../focus/presentation/focus_shares.dart';
import '../../habits/application/habit_stats.dart';
import '../../habits/application/habits.dart';
import '../../projects/application/projects.dart';
import '../application/analytics.dart';
import '../application/breakdowns.dart';

/// Statistics from what is stored: the tasks finished per day over the last
/// 7 days, 30 days or 12 weeks, how the habits were kept up, how far the
/// active projects are and where the focus time went, in the current
/// Work/Personal view.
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final chartHeight = chartHeightFor(constraints.maxHeight);
        return ListView(
          key: const Key('analytics-body'),
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl,
          ),
          children: [
            // (the habit and project cards below have their own loading and
            // error states: a failing task query doesn't hide them)
            ...days.when(
              skipLoadingOnReload: true,
              loading: () => [
                SizedBox(
                  height: chartHeight + 160,
                  child: const LoadingState(),
                ),
              ],
              error: (e, _) => [
                ErrorState(
                  key: const Key('analytics-error'),
                  error: e,
                  what: 'Couldn’t count your finished tasks.',
                  onRetry: () => ref.invalidate(completedInPeriodProvider),
                ),
              ],
              data: (days) => [
                _Tiles(summary: completionSummary(days)),
                const SizedBox(height: Insets.lg),
                _PerDayCard(days: days, chartHeight: chartHeight),
              ],
            ),
            const SizedBox(height: Insets.lg),
            // Side by side, as tall as each other.
            const IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _HabitsCard()),
                  SizedBox(width: Insets.lg),
                  Expanded(child: _ProjectsCard()),
                ],
              ),
            ),
            const SizedBox(height: Insets.lg),
            const _FocusCard(),
          ],
        );
      },
    );
  }
}

/// The chart's height in a page body [available] pixels tall: what is left
/// below the tiles and the card's header (about 260 px with normal text)
/// and a glimpse of the cards below it (about 120 px: a card's title and
/// its figure, so it shows the page goes on), from 170 up to 440. A tall
/// window gets the full 440.
double chartHeightFor(double available) =>
    (available - 260 - 120).clamp(170.0, 440.0);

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

/// The bold figure at the top of a breakdown card, with what it is.
class _Headline extends StatelessWidget {
  const _Headline({super.key, required this.value, required this.caption});

  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    // (the caption under the figure, in both cards and at any text size)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: context.text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: g.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          caption,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// A quiet line under a list ("+2 more habits, 40% on average").
class _Footnote extends StatelessWidget {
  const _Footnote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Insets.sm, left: Insets.sm),
    child: Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

/// What a breakdown card shows while its numbers load.
class _CardLoading extends StatelessWidget {
  const _CardLoading({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 120, child: LoadingState());
}

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// "last full week" or "last 4 full weeks".
String _lastFullWeeks(int weeks) =>
    weeks == 1 ? 'last full week' : 'last $weeks full weeks';

/// Each habit kept up over the period, best first, and their average.
class _HabitsCard extends ConsumerWidget {
  const _HabitsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final env = ref.watch(environmentFilterProvider).environment;
    final formats = ref.watch(dateFormatsProvider);
    final data = ref.watch(analyticsHabitsProvider);
    final weeks = _lastFullWeeks(fullWeeksIn(period));
    return SectionCard(
      key: const Key('analytics-habits'),
      title: 'Habits',
      fill: true,
      info:
          'Each habit’s scheduled days done in ${period.phrase}, of its '
          'scheduled days since it was added (today counts once it’s '
          'done); for 30 days that is the Habits page’s “last 30 days”. A '
          'habit done a number of times a week counts the weeks that '
          'reached its number, in the $weeks. An archived habit counts up to '
          'the day it was archived, inside the period (its own page counts '
          'back from that day). The figure at the top is the average of the '
          'habits’ shares. Tab to the list and use Up and Down.',
      child: data.when(
        skipLoadingOnReload: true,
        loading: () => const _CardLoading(key: Key('analytics-habits-loading')),
        error: (e, _) => ErrorState(
          key: const Key('analytics-habits-error'),
          error: e,
          what: 'Couldn’t count your habits.',
          onRetry: () => ref
            ..invalidate(habitsListProvider)
            ..invalidate(habitDoneDaysProvider),
        ),
        data: (c) {
          if (c.shown.isEmpty) {
            final (title, message) = c.notYet > 0
                ? (
                    'Nothing to count yet',
                    'A new habit shows here after its first scheduled day, '
                        'or after its first full week when it’s done a '
                        'number of times a week.',
                  )
                : c.outOfPeriod > 0
                ? (
                    'No habits to count in ${period.phrase}',
                    'Archived habits with nothing in ${period.phrase} '
                        'aren’t counted here.',
                  )
                : (
                    env == null
                        ? 'No habits yet'
                        : 'No ${env.label} habits yet',
                    'Habits you keep are counted here, each against its own '
                        'days.',
                  );
            return EmptyState(
              key: const Key('analytics-habits-empty'),
              compact: true,
              icon: Icons.repeat_rounded,
              title: title,
              message: message,
              action: FilledButton.icon(
                key: const Key('analytics-open-habits'),
                onPressed: () => context.go('/habits'),
                icon: const Icon(Icons.repeat_rounded, size: 18),
                label: const Text('Open Habits'),
              ),
            );
          }
          final counted = c.shown.length + c.moreCount;
          final span = dayRangeLabel(c.fullWeeks, formats);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Headline(
                key: const Key('analytics-habits-overall'),
                value: rateLabel(c.overall),
                caption: 'on average, of ${_plural(counted, 'habit')}',
              ),
              const SizedBox(height: Insets.sm),
              MeterList(
                key: const Key('analytics-habits-list'),
                semanticLabel: 'Habits kept up in ${period.phrase}',
                rows: [
                  for (final r in c.shown)
                    MeterRow(
                      id: r.habit.id,
                      label: r.habit.name,
                      value: rateLabel(r.rate),
                      fraction: r.rate,
                      detail:
                          '${r.done} of '
                          '${_plural(r.of, r.inWeeks ? 'week' : 'day')}',
                      note: r.inWeeks ? '${_capitalised(weeks)}, $span' : null,
                      color: Color(r.habit.color | 0xFF000000),
                      tag: isArchived(r.habit) ? 'Archived' : null,
                      tooltip: _habitTip(r, period, weeks, span),
                    ),
                ],
              ),
              if (c.moreCount > 0)
                _Footnote(
                  key: const Key('analytics-habits-more'),
                  '+${_plural(c.moreCount, 'more habit')}, '
                  '${rateLabel(c.moreRate)} on average',
                ),
              if (c.notYet > 0)
                _Footnote(
                  key: const Key('analytics-habits-not-yet'),
                  '${_plural(c.notYet, 'habit')} with nothing to count yet',
                ),
            ],
          );
        },
      ),
    );
  }

  static String _habitTip(
    HabitRate r,
    AnalyticsPeriod period,
    String weeks,
    String span,
  ) {
    final name = r.habit.name;
    final share = rateLabel(r.rate);
    final archived = isArchived(r.habit)
        ? ', up to the day it was archived'
        : '';
    if (r.inWeeks) {
      return '$name: reached its number in ${r.done} of '
          '${_plural(r.of, 'full week')}, in the $weeks ($span$archived): '
          '$share';
    }
    return '$name: ${r.done} of ${_plural(r.of, 'scheduled day')} done in '
        '${period.phrase}$archived ($share)';
  }
}

/// The active projects, most open tasks first.
class _ProjectsCard extends ConsumerWidget {
  const _ProjectsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final env = ref.watch(environmentFilterProvider).environment;
    final data = ref.watch(analyticsProjectsProvider);
    return SectionCard(
      key: const Key('analytics-projects'),
      title: 'Projects',
      fill: true,
      info:
          'Active projects, most open tasks first: their tasks done of all '
          'their tasks, as on the Projects page (archived and deleted tasks '
          'left out). “+N done” counts their tasks finished in '
          '${period.phrase}, including ones archived since, as the chart '
          'above does. Tab to the list and use Up and Down.',
      child: data.when(
        skipLoadingOnReload: true,
        loading: () =>
            const _CardLoading(key: Key('analytics-projects-loading')),
        error: (e, _) => ErrorState(
          key: const Key('analytics-projects-error'),
          error: e,
          what: 'Couldn’t count your projects’ tasks.',
          onRetry: () => ref
            ..invalidate(projectsListProvider)
            ..invalidate(projectProgressProvider)
            ..invalidate(projectDoneInPeriodProvider),
        ),
        data: (p) {
          if (p.shown.isEmpty) {
            return EmptyState(
              key: const Key('analytics-projects-empty'),
              compact: true,
              icon: Icons.folder_open_rounded,
              title: env == null
                  ? 'No active projects'
                  : 'No active ${env.label} projects',
              message:
                  'Projects set to Active are shown here with how many of '
                  'their tasks are done.',
              action: FilledButton.icon(
                key: const Key('analytics-open-projects'),
                onPressed: () => context.go('/projects'),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('Open Projects'),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Headline(
                key: const Key('analytics-projects-overall'),
                value: '${p.done} of ${p.total}',
                caption: 'tasks done, in ${_plural(p.count, 'active project')}',
              ),
              const SizedBox(height: Insets.sm),
              MeterList(
                key: const Key('analytics-projects-list'),
                semanticLabel: 'Active projects, most open tasks first',
                rows: [
                  for (final r in p.shown)
                    MeterRow(
                      id: r.project.id,
                      label: r.project.name,
                      value: r.total == 0
                          ? 'No tasks'
                          : '${r.done} of ${r.total}',
                      fraction: r.total == 0 ? 0 : r.done / r.total,
                      detail: r.total == 0
                          ? null
                          : percentLabel(r.done, r.total),
                      // (the period the count is for, which while a new
                      // period loads is still the old one)
                      note: r.doneInPeriod > 0
                          ? '+${r.doneInPeriod} done in ${p.period.label}'
                          : null,
                      color: Color(r.project.color | 0xFF000000),
                      tooltip: _projectTip(r, p.period),
                    ),
                ],
              ),
              if (p.moreCount > 0)
                _Footnote(
                  key: const Key('analytics-projects-more'),
                  '+${_plural(p.moreCount, 'more active project')}: '
                  '${p.moreDone} of ${_plural(p.moreTotal, 'task')} done',
                ),
            ],
          );
        },
      ),
    );
  }

  static String _projectTip(ProjectRow r, AnalyticsPeriod period) {
    final name = r.project.name;
    final recent =
        '${r.doneInPeriod} done in ${period.phrase} (archived ones '
        'included)';
    if (r.total == 0) return '$name: no tasks yet; $recent';
    return '$name: ${r.done} of ${_plural(r.total, 'task')} done '
        '(${percentLabel(r.done, r.total)}), ${r.open} open; $recent';
  }
}

/// Focus time in the period: the total, how it splits between Work and
/// Personal, and the tasks and projects it went to, as on the Focus
/// page's history.
class _FocusCard extends ConsumerWidget {
  const _FocusCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(analyticsPeriodProvider);
    final side = ref.watch(environmentFilterProvider).environment;
    final data = ref.watch(focusInPeriodProvider);
    return SectionCard(
      key: const Key('analytics-focus'),
      title: 'Time focused',
      info:
          'Finished focus sessions that started in ${period.phrase}, in the '
          'current Work/Personal view, added up as on the Focus page’s '
          'history. A session crossing midnight counts whole for the day it '
          'started, so one started just before the period isn’t counted. It '
          'keeps the side and project it started with, even if its task has '
          'moved since. Once a task or project is deleted for good, its time '
          'shows under “No task” or “No project”. Every figure is cut to '
          'whole minutes, so figures can add up to a little less than the '
          'total.',
      child: data.when(
        skipLoadingOnReload: true,
        loading: () => const _CardLoading(key: Key('analytics-focus-loading')),
        error: (e, _) => ErrorState(
          key: const Key('analytics-focus-error'),
          error: e,
          what: 'Couldn’t add up your focus time.',
          onRetry: () => ref.invalidate(focusInPeriodProvider),
        ),
        data: (t) => t.isEmpty
            ? EmptyState(
                key: const Key('analytics-focus-empty'),
                compact: true,
                icon: Icons.history_toggle_off_rounded,
                title: 'No focus time in ${period.phrase}',
                message: side == null
                    ? 'Focus sessions you finish are added up here, by task '
                          'and by project.'
                    : 'Showing ${side.label} sessions only. Switch the view '
                          'to All to count everything.',
                action: FilledButton.icon(
                  key: const Key('analytics-open-focus'),
                  onPressed: () => context.go('/focus'),
                  icon: const Icon(Icons.center_focus_strong_rounded, size: 18),
                  label: const Text('Open Focus'),
                ),
              )
            : _FocusTotals(totals: t, side: side, period: period),
      ),
    );
  }
}

/// The total (with its split when both sides are shown), then the tasks
/// and projects, side by side where there's room.
class _FocusTotals extends StatelessWidget {
  const _FocusTotals({
    required this.totals,
    required this.side,
    required this.period,
  });

  final FocusTotals totals;

  /// The one side shown; null shows both.
  final LifeEnvironment? side;
  final AnalyticsPeriod period;

  @override
  Widget build(BuildContext context) {
    Widget tile(
      String id,
      String label,
      Duration d,
      IconData icon,
      Color? c, {
      String? footnote,
    }) => StatTile(
      key: Key('analytics-focus-$id'),
      label: label,
      value: formatMinutes(d.inMinutes),
      icon: icon,
      color: c,
      footnote: footnote,
      shrinkFigure: true,
    );
    final side = this.side;
    final tiles = [
      tile(
        'total',
        side == null ? 'Focused' : 'Focused · ${side.label}',
        totals.total,
        Icons.center_focus_strong_rounded,
        side == null ? null : AppPalette.environment(side),
        footnote: _capitalised(period.phrase),
      ),
      // One side's view leaves the other out: its "0m" would be untrue.
      if (side == null) ...[
        tile(
          'work',
          'Work',
          totals.work,
          Icons.work_rounded,
          AppPalette.environment(LifeEnvironment.work),
        ),
        tile(
          'personal',
          'Personal',
          totals.personal,
          Icons.home_rounded,
          AppPalette.environment(LifeEnvironment.personal),
        ),
      ],
    ];
    final tasks = FocusSharesList(
      key: const Key('analytics-focus-tasks'),
      title: 'By task',
      icon: Icons.task_alt_rounded,
      none: 'No task',
      deleted: '(deleted task)',
      shares: totals.byTask,
    );
    final projects = FocusSharesList(
      key: const Key('analytics-focus-projects'),
      title: 'By project',
      icon: Icons.folder_rounded,
      none: 'No project',
      deleted: '(deleted project)',
      shares: totals.byProject,
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Larger text needs the room sooner.
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, t) in tiles.indexed) ...[
                    if (i > 0) const SizedBox(width: Insets.md),
                    Expanded(child: t),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Insets.lg),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: tasks),
                  const SizedBox(width: Insets.xl),
                  Expanded(child: projects),
                ],
              )
            else ...[
              tasks,
              const SizedBox(height: Insets.lg),
              projects,
            ],
          ],
        );
      },
    );
  }
}
