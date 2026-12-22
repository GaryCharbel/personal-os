import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/habit_actions.dart';
import '../application/habit_stats.dart';
import '../application/habits.dart';
import 'habit_editor.dart';
import 'habit_heatmap.dart';
import 'habit_tiles.dart';
import 'habit_weeks_chart.dart';

/// One habit's history: its streaks, how well it was kept up lately, its
/// calendar and its weeks.
class HabitDetailsScreen extends ConsumerStatefulWidget {
  const HabitDetailsScreen({super.key, required this.habitId});

  final String habitId;

  @override
  ConsumerState<HabitDetailsScreen> createState() => _HabitDetailsScreenState();
}

class _HabitDetailsScreenState extends ConsumerState<HabitDetailsScreen> {
  /// The calendar's key: it moves between two places as the window is
  /// resized (beside the weeks, or above them) and keeps its keyboard
  /// focus and cursor through the move. (One per habit: the screen is
  /// keyed by the habit's id.)
  final _calendarKey = GlobalKey(debugLabel: 'habit calendar');

  @override
  Widget build(BuildContext context) {
    final habitId = widget.habitId;
    final details = ref.watch(habitDetailsProvider(habitId));
    void goBack() => context.go('/habits');
    final back = IconButton(
      key: const Key('habit-back'),
      tooltip: 'All habits (Esc)',
      icon: const Icon(Icons.arrow_back_rounded),
      onPressed: goBack,
    );
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): goBack},
      child: Focus(
        autofocus: true,
        child: details.when(
          skipLoadingOnReload: true,
          loading: () => const LoadingState(),
          error: (e, _) => ErrorState(
            error: e,
            what: "Couldn't load this habit.",
            onRetry: () {
              ref.invalidate(habitProvider(habitId));
              ref.invalidate(habitDoneDaysProvider);
            },
          ),
          data: (entry) => entry == null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PageHeader(title: 'Habit', leading: back),
                    Expanded(
                      child: EmptyState(
                        key: const Key('habit-gone'),
                        icon: Icons.event_busy_rounded,
                        title: 'This habit no longer exists',
                        message:
                            'It was deleted. Add it again from Habits if '
                            'you still need it.',
                        action: FilledButton(
                          key: const Key('habit-gone-back'),
                          onPressed: goBack,
                          child: const Text('All habits'),
                        ),
                      ),
                    ),
                  ],
                )
              : _Details(
                  habit: entry.habit,
                  done: entry.done,
                  back: back,
                  calendarKey: _calendarKey,
                ),
        ),
      ),
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details({
    required this.habit,
    required this.done,
    required this.back,
    required this.calendarKey,
  });

  final Habit habit;
  final Set<String> done;
  final Widget back;
  final GlobalKey calendarKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final h = habit;
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final formats = ref.watch(dateFormatsProvider);
    final color = Color(h.color | 0xFF000000);
    final archivedAt = h.archivedAt?.toLocal();
    final ticking = archivedAt == null
        ? 'Click a day on the calendar to tick it or take the tick back (or '
              'Tab to the calendar, move with the arrow keys and press '
              'Enter).'
        : 'It’s archived: its days are only to look at until you unarchive '
              'it.';
    final streak = streakOf(h, done, today, weekStart: weekStart);
    final best = bestStreakOf(h, done, today, weekStart: weekStart);
    final recent = recentCompletion(h, done, today, weekStart: weekStart);
    // (a tick left on a day that's no longer one of its days isn't one)
    final counted = countedDays(h, done);
    final first = counted.isEmpty
        ? null
        : parseDayKey(counted.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
    final streakHint = streak.inWeeks
        ? 'Weeks in a row that reached its number (this week counts once '
              'it does)'
        : 'Scheduled days done in a row (today counts once it’s done)';

    final tiles = [
      Tooltip(
        message: streakHint,
        child: StatTile(
          key: const Key('habit-tile-streak'),
          label: 'Current streak',
          value: streakFigure(streak),
          icon: Icons.local_fire_department_rounded,
          color: streak.count > 0 ? AppPalette.warning : null,
        ),
      ),
      Tooltip(
        message: 'The longest it was ever kept up',
        child: StatTile(
          key: const Key('habit-tile-best'),
          label: 'Best streak',
          value: streakFigure(best),
          icon: Icons.emoji_events_rounded,
          color: color,
        ),
      ),
      Tooltip(
        message: recent.inWeeks
            ? 'Of the last 4 full weeks, those that reached its number'
            : 'Of its scheduled days in the last 30 days, those done '
                  '(today counts once it’s done)',
        child: StatTile(
          key: const Key('habit-tile-recent'),
          label: recent.inWeeks ? 'Last 4 weeks' : 'Last 30 days',
          value: recent.of == 0 ? '–' : '${recent.done} of ${recent.of}',
          footnote: recent.of == 0
              ? (recent.inWeeks ? 'No full week yet' : 'Nothing scheduled yet')
              : recent.inWeeks
              ? 'weeks on target'
              : '${percentLabel(recent.done, recent.of)} of scheduled days',
          icon: Icons.insights_rounded,
          color: AppPalette.success,
        ),
      ),
      Tooltip(
        message: 'The days it was done, of those that count for it',
        child: StatTile(
          key: const Key('habit-tile-total'),
          label: 'Days done',
          value: '${counted.length}',
          footnote: first == null
              ? 'Not ticked yet'
              : 'Since ${formats.shortDate(first)} ${first.year}',
          icon: Icons.check_circle_rounded,
        ),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: h.name,
          leading: back,
          info:
              'How this habit has gone: its streaks, the last 30 days (or 4 '
              'weeks), a calendar of the last 26 weeks and its last 8 weeks. '
              '$ticking Esc goes back to all habits.',
          actions: [
            _ArchiveButton(habit: h),
            // (an archived habit is unarchived before it's changed)
            if (archivedAt == null)
              Tooltip(
                message: 'Change its name, colour or schedule',
                child: OutlinedButton.icon(
                  key: const Key('habit-details-edit'),
                  onPressed: () => showHabitEditor(context, habit: h),
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('Edit'),
                ),
              ),
          ],
        ),
        Expanded(
          child: ListView(
            key: const Key('habit-details'),
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.xxl,
            ),
            children: [
              Row(
                children: [
                  ExcludeSemantics(
                    child: Container(
                      key: const Key('habit-details-dot'),
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: Insets.sm),
                  Expanded(
                    child: Text(
                      '${h.environment.label} · ${scheduleLabel(h)}',
                      key: const Key('habit-details-schedule'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              if (archivedAt != null) ...[
                const SizedBox(height: Insets.sm),
                Row(
                  key: const Key('habit-details-archived'),
                  children: [
                    const Icon(
                      Icons.inventory_2_rounded,
                      size: 16,
                      color: AppPalette.warning,
                    ),
                    const SizedBox(width: Insets.sm),
                    Expanded(
                      child: Text(
                        'Archived on ${formats.shortDate(archivedAt)} '
                        '${archivedAt.year}: off the list and out of the '
                        'figures. Unarchive it to tick its days again.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: g.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: Insets.lg),
              HabitTileRow(tiles: tiles),
              const SizedBox(height: Insets.lg),
              // Side by side when there's room for the weeks next to the
              // calendar; otherwise one under the other.
              LayoutBuilder(
                builder: (context, c) {
                  const calendar = heatmapSideWidth + 2 * Insets.lg;
                  if (c.maxWidth < calendar + Insets.lg + 360) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        HabitHeatmap(key: calendarKey, habit: h, done: done),
                        const SizedBox(height: Insets.lg),
                        HabitWeeksChart(habit: h, done: done),
                      ],
                    );
                  }
                  // A table row: the calendar is as tall as it comes out
                  // (its legend may wrap, the text may be larger), and
                  // the weeks are made as tall as it.
                  return Table(
                    columnWidths: const {
                      0: FixedColumnWidth(calendar),
                      1: FixedColumnWidth(Insets.lg),
                      2: FlexColumnWidth(),
                    },
                    children: [
                      TableRow(
                        children: [
                          HabitHeatmap(key: calendarKey, habit: h, done: done),
                          const SizedBox.shrink(),
                          TableCell(
                            verticalAlignment: TableCellVerticalAlignment.fill,
                            child: HabitWeeksChart(
                              habit: h,
                              done: done,
                              fill: true,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Archive, or Unarchive for an archived habit: one button that changes
/// its words, so the keyboard stays on it. A second click while the first
/// is saving, or straight after it (a double click), is ignored: two quick
/// clicks don't archive and then unarchive.
class _ArchiveButton extends StatefulWidget {
  const _ArchiveButton({required this.habit});

  final Habit habit;

  @override
  State<_ArchiveButton> createState() => _ArchiveButtonState();
}

class _ArchiveButtonState extends State<_ArchiveButton> {
  bool _busy = false;

  /// Running for a double click's length after a change: a click meanwhile
  /// is the second half of a double click.
  Timer? _settling;

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_busy || _settling != null) return;
    _busy = true;
    try {
      await HabitActions.of(
        context,
      ).setArchived(widget.habit, archived: !isArchived(widget.habit));
    } finally {
      _busy = false;
      if (mounted) {
        _settling = Timer(kDoubleTapTimeout, () => _settling = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final archived = isArchived(widget.habit);
    return Tooltip(
      message: archived
          ? 'Back on the list, to tick its days again. The days since it '
                'was archived count as missed again.'
          : 'Archive it: off the list and out of the figures, with its '
                'history kept',
      child: OutlinedButton.icon(
        key: const Key('habit-details-archive'),
        onPressed: _toggle,
        icon: Icon(
          archived ? Icons.unarchive_outlined : Icons.archive_outlined,
          size: 18,
        ),
        label: Text(archived ? 'Unarchive' : 'Archive'),
      ),
    );
  }
}
