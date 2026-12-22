import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/habit_stats.dart';
import '../application/habits.dart';

/// How many weeks the weekly statistics show.
const habitChartWeeks = 8;

/// A habit's last 8 weeks, a bar a week: how many times it was done, of
/// how many it's meant to be (the bar's full height), and the average.
class HabitWeeksChart extends ConsumerWidget {
  const HabitWeeksChart({
    super.key,
    required this.habit,
    required this.done,
    this.fill = false,
  });

  final Habit habit;
  final Set<String> done;

  /// Whether the card is given its height (it stands next to another card
  /// and is made as tall): the bars take what's left of it.
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final formats = ref.watch(dateFormatsProvider);
    final archived = isArchived(habit);
    final counts = weekCounts(
      habit,
      done,
      today,
      weeks: habitChartWeeks,
      weekStart: weekStart,
    );
    final bars = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in counts.indexed) ...[
          if (i > 0) const SizedBox(width: Insets.sm),
          Expanded(
            child: _Bar(
              key: ValueKey('habit-week-${habit.id}-${dayKey(c.start)}'),
              count: c,
              label: formats.shortDate(c.start),
              color: Color(habit.color | 0xFF000000),
              // (an archived habit's weeks end with the week it was put
              // away: none of them is this week)
              current: !archived && i == counts.length - 1,
            ),
          ),
        ],
      ],
    );
    final average = Text(
      averageLabel(counts, archived: archived),
      key: const Key('habit-week-average'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.text.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: g.textPrimary,
      ),
    );
    return SectionCard(
      key: const Key('habit-weeks'),
      title: 'Weekly statistics',
      info: archived
          ? 'Its last 8 weeks up to the week it was archived: how many '
                'times it was done each week, of how many it’s meant to be (a '
                'full bar reached it). The average leaves out the week it was '
                'archived.'
          : 'The last 8 weeks: how many times it was done each week, of how '
                'many it’s meant to be (a full bar reached it). The average '
                'leaves out this week, which is still open.',
      fill: fill,
      child: SizedBox(
        height: fill ? null : 200,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: bars),
            const SizedBox(height: Insets.md),
            average,
          ],
        ),
      ),
    );
  }
}

/// One week: its count and target over a bar that fills up to the target,
/// and the day the week starts.
class _Bar extends StatelessWidget {
  const _Bar({
    super.key,
    required this.count,
    required this.label,
    required this.color,
    required this.current,
  });

  final WeekCount count;
  final String label;
  final Color color;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = count;
    final ratio = c.target <= 0 ? 0.0 : (c.done / c.target).clamp(0.0, 1.0);
    final message = 'Week of $label: ${c.done} of ${c.target}';
    final radius = BorderRadius.circular(Radii.sm);
    return Tooltip(
      message: message,
      child: Semantics(
        label: message,
        child: ExcludeSemantics(
          child: Column(
            children: [
              // The count, with what it's out of: "3/7".
              Text.rich(
                TextSpan(
                  text: '${c.done}',
                  children: [
                    TextSpan(
                      text: '/${c.target}',
                      style: context.text.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: g.textSecondary,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: context.text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: c.done == 0 ? g.textSecondary : g.textPrimary,
                ),
              ),
              const SizedBox(height: Insets.xs),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 44),
                  child: Container(
                    // (the full height is the week's target)
                    decoration: BoxDecoration(
                      color: g.textSecondary.withValues(alpha: 0.14),
                      borderRadius: radius,
                    ),
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      heightFactor: ratio,
                      widthFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: radius,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: context.text.labelSmall?.copyWith(
                  fontWeight: current ? FontWeight.w800 : FontWeight.w700,
                  color: current ? g.accent : g.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
