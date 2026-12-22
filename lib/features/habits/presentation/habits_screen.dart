import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/habit_actions.dart';
import '../application/habit_stats.dart';
import '../application/habits.dart';
import 'habit_editor.dart';
import 'habit_heatmap.dart' show DashedOutline;
import 'habit_tiles.dart';

/// Every habit with this week's days to tick and its streak, under a
/// summary of them all. Follows the Work/Personal view.
class HabitsScreen extends ConsumerWidget {
  const HabitsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final page = ref.watch(habitsPageProvider);
    final showArchived = ref.watch(showArchivedHabitsProvider);
    void add() => showHabitEditor(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): add,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Habits',
              info:
                  'Your habits, each with this week’s days and its streak. '
                  'Tick a day when you’ve done it (today, or an earlier day '
                  'of this week). A streak counts the scheduled days done in '
                  'a row, or the weeks that reached their number; today and '
                  'this week still being open don’t break it. Click a '
                  'habit’s name for its history. Archive a habit you’ve '
                  'stopped: its history is kept, and archived habits are '
                  'hidden until you show them. Follows the Work/Personal '
                  'view. Add one with N.',
              actions: [
                IconButton(
                  key: const Key('habits-show-archived'),
                  isSelected: showArchived,
                  tooltip: showArchived
                      ? 'Hide archived habits'
                      : 'Show archived habits',
                  icon: const Icon(Icons.inventory_2_outlined, size: 20),
                  selectedIcon: const Icon(Icons.inventory_2_rounded, size: 20),
                  // (on: a filled chip in the accent, plain to see; its
                  // border gives way to the focus outline when focused)
                  style: showArchived
                      ? IconButton.styleFrom(
                          backgroundColor: g.accent.withValues(alpha: 0.22),
                          foregroundColor: g.accent,
                        ).copyWith(
                          side: AppTheme.focusSide(
                            g,
                            BorderSide(color: g.accent.withValues(alpha: 0.7)),
                          ),
                        )
                      : null,
                  onPressed: () =>
                      ref.read(showArchivedHabitsProvider.notifier).toggle(),
                ),
                Tooltip(
                  message: 'New habit (N)',
                  child: FilledButton.icon(
                    key: const Key('habits-new'),
                    onPressed: add,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New habit'),
                  ),
                ),
              ],
            ),
            Expanded(
              child: page.when(
                skipLoadingOnReload: true,
                loading: () => const LoadingState(),
                error: (e, _) => ErrorState(
                  error: e,
                  what: "Couldn't load your habits.",
                  onRetry: () {
                    ref.invalidate(habitsListProvider);
                    ref.invalidate(habitDoneDaysProvider);
                  },
                ),
                data: (page) => page.active.isEmpty && page.archived.isEmpty
                    ? EmptyState(
                        key: const Key('habits-empty'),
                        icon: Icons.repeat_rounded,
                        title: page.archivedHidden > 0
                            ? 'Only archived habits'
                            : 'No habits yet',
                        message: page.archivedHidden > 0
                            ? 'Show them with the archive button above.'
                            : 'Add one with N: Gym, Reading, Sleep by 11…',
                      )
                    : ListView(
                        key: const Key('habits-list'),
                        padding: const EdgeInsets.fromLTRB(
                          Insets.xxl,
                          0,
                          Insets.xxl,
                          Insets.xxl,
                        ),
                        children: [
                          if (page.active.isNotEmpty) ...[
                            _Summary(habits: page.active),
                            const SizedBox(height: Insets.lg),
                            _ActiveCard(habits: page.active),
                          ],
                          if (page.archived.isNotEmpty) ...[
                            if (page.active.isNotEmpty)
                              const SizedBox(height: Insets.lg),
                            _ArchivedCard(habits: page.archived),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The habits in view in three figures: today, this week, and the longest
/// streak going.
class _Summary extends ConsumerWidget {
  const _Summary({required this.habits});

  final List<HabitEntry> habits;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final s = habitsSummary(habits, today, weekStart: weekStart);
    final left = s.dueToday - s.doneToday;
    final best = s.streakHabit;
    return HabitTileRow(
      key: const Key('habits-summary'),
      tiles: [
        Tooltip(
          message:
              'Of the habits due today, those done. A number of times a '
              'week is due until the week reaches it.',
          child: StatTile(
            key: const Key('habits-tile-today'),
            label: 'Done today',
            value: s.dueToday == 0 ? '–' : '${s.doneToday} of ${s.dueToday}',
            footnote: s.dueToday == 0
                ? 'Nothing due today'
                : left == 0
                ? 'All done'
                : '$left to go',
            icon: Icons.check_circle_rounded,
            color: AppPalette.success,
          ),
        ),
        Tooltip(
          message:
              'Times done this week, of the times meant across these '
              'habits (each counts up to its own number)',
          child: StatTile(
            key: const Key('habits-tile-week'),
            label: 'This week',
            value: percentLabel(s.weekDone, s.weekTarget),
            // (only habits a number of times a week, started this week:
            // nothing to be a share of yet)
            footnote: s.weekTarget == 0 && s.weekWaiting > 0
                ? 'Counts from ${s.weekWaiting == 1 ? 'its' : 'their'} '
                      'first whole week'
                : '${s.weekDone} of ${s.weekTarget} times',
            icon: Icons.date_range_rounded,
          ),
        ),
        Tooltip(
          message: 'The longest streak going among these habits',
          child: StatTile(
            key: const Key('habits-tile-streak'),
            label: 'Longest streak',
            value: best == null ? '–' : streakFigure(s.streak),
            footnote: best == null ? 'No streak yet' : '“${best.name}”',
            icon: Icons.local_fire_department_rounded,
            color: AppPalette.warning,
          ),
        ),
      ],
    );
  }
}

/// The active habits, a row each.
class _ActiveCard extends StatefulWidget {
  const _ActiveCard({required this.habits});

  final List<HabitEntry> habits;

  @override
  State<_ActiveCard> createState() => _ActiveCardState();
}

class _ActiveCardState extends State<_ActiveCard> {
  /// Each row's Archive button's focus, by habit id: archiving one hands
  /// the keyboard to the next row's.
  final _archiveFocus = <String, FocusNode>{};

  FocusNode _focusFor(String id) => _archiveFocus.putIfAbsent(
    id,
    () => FocusNode(debugLabel: 'archive habit $id'),
  );

  @override
  void didUpdateWidget(_ActiveCard old) {
    super.didUpdateWidget(old);
    final ids = {for (final e in widget.habits) e.habit.id};
    final gone = [
      for (final id in _archiveFocus.keys)
        if (!ids.contains(id)) id,
    ];
    if (gone.isEmpty) return;
    final nodes = [for (final id in gone) _archiveFocus.remove(id)!];
    // (after this frame: their buttons let go of them first)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final n in nodes) {
        n.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final n in _archiveFocus.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Archives [h]. When the keyboard was on its Archive button, it moves to
  /// the next row's Archive (the one before when it was the last; the page
  /// when none are left). A click leaves focus where it was: moving it would
  /// draw the focus outline on another habit's button.
  Future<void> _archive(Habit h) async {
    final hadFocus = _archiveFocus[h.id]?.hasFocus ?? false;
    final ids = [for (final e in widget.habits) e.habit.id];
    final i = ids.indexOf(h.id);
    final next = i + 1 < ids.length
        ? ids[i + 1]
        : i > 0
        ? ids[i - 1]
        : null;
    final page = Focus.maybeOf(context);
    final changed = await HabitActions.of(
      context,
    ).setArchived(h, archived: true);
    if (!changed || !hadFocus) return;
    final target = mounted && next != null ? _archiveFocus[next] : null;
    if (target != null && target.context != null) {
      target.requestFocus();
    } else if (page != null && page.context != null) {
      page.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      key: const Key('habits-active'),
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.sm,
        Insets.md,
        Insets.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in widget.habits)
            _HabitRow(
              habit: e.habit,
              done: e.done,
              archiveFocus: _focusFor(e.habit.id),
              onArchive: () => _archive(e.habit),
            ),
        ],
      ),
    );
  }
}

/// The archived habits, below the active ones: quieter, their days only
/// to look at, each with Unarchive and Delete.
class _ArchivedCard extends StatelessWidget {
  const _ArchivedCard({required this.habits});

  final List<HabitEntry> habits;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return GlassCard(
      key: const Key('habits-archived'),
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.md,
        Insets.md,
        Insets.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Tooltip(
                message:
                    'Off the list and out of the figures, with their history '
                    'kept. Unarchive one to tick its days again.',
                child: Text(
                  'Archived',
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: g.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: Insets.sm),
              Pill(label: '${habits.length}'),
            ],
          ),
          const SizedBox(height: Insets.xs),
          for (final e in habits) _HabitRow(habit: e.habit, done: e.done),
        ],
      ),
    );
  }
}

class _HabitRow extends ConsumerWidget {
  _HabitRow({
    required this.habit,
    required this.done,
    this.archiveFocus,
    this.onArchive,
  }) : super(key: ValueKey('habit-${habit.id}'));

  final Habit habit;
  final Set<String> done;

  /// The Archive button's focus (an active row).
  final FocusNode? archiveFocus;

  /// Archives it (an active row).
  final VoidCallback? onArchive;

  /// Brings an archived one back. The page keeps the keyboard (the row
  /// goes from where it was), so N and Tab carry on from there.
  Future<void> _unarchive(BuildContext context) async {
    final page = Focus.maybeOf(context);
    await HabitActions.of(context).setArchived(habit, archived: false);
    if (page != null && page.context != null) page.requestFocus();
  }

  /// Deletes it; asks first when it has days done (the Undo that follows
  /// is brief, and that history is what a habit is worth). The count is
  /// its "Days done": the days that count for it.
  Future<void> _delete(BuildContext context) async {
    final actions = HabitActions.of(context);
    final counted = countedDays(habit, done);
    if (counted.isNotEmpty) {
      final n = counted.length;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('habit-delete-confirm'),
          title: Text('Delete “${habit.name}”?'),
          content: Text(
            n == 1
                ? 'The day you ticked goes with it.'
                : 'The $n days you ticked go with it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep it'),
            ),
            FilledButton(
              key: const Key('habit-delete-yes'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await actions.delete(habit);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final h = habit;
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final allShown = ref.watch(environmentFilterProvider).environment == null;
    final formats = ref.watch(dateFormatsProvider);
    final archivedAt = h.archivedAt?.toLocal();
    final color = Color(h.color | 0xFF000000);
    final streak = streakOf(h, done, today, weekStart: weekStart);
    final thisWeek = doneThisWeek(h, done, today, weekStart: weekStart);
    final target = weekTarget(h);
    // The line under its name, and in full in its tooltip (the line is
    // short for "a number of times a week", so its count is never cut).
    List<String> line(String schedule) => [
      // (an archived one says so first: in a narrow window the line ends
      // early)
      if (archivedAt != null)
        'Archived on ${formats.shortDate(archivedAt)} ${archivedAt.year}',
      if (allShown) h.environment.label,
      schedule,
      if (archivedAt == null) '$thisWeek of $target this week',
    ];
    final details = line(scheduleLabel(h)).join(' · ');
    final shown = line(scheduleShort(h)).join(' · ');
    final start = today.startOfWeek(weekStart);

    final content = Row(
      children: [
        ExcludeSemantics(
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: Insets.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: 'Open its history',
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('habit-open-${h.id}'),
                    borderRadius: BorderRadius.circular(Radii.sm),
                    onTap: () => context.go(
                      Uri(
                        path: '/habits',
                        queryParameters: {'id': h.id},
                      ).toString(),
                    ),
                    child: Text(
                      h.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: g.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: details,
                waitDuration: const Duration(milliseconds: 500),
                child: Text(
                  shown,
                  key: ValueKey('habit-details-${h.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: Insets.md),
        for (var i = 0; i < 7; i++)
          _Day(
            habit: h,
            day: start.addDays(i),
            today: today,
            done: done,
            readOnly: archivedAt != null,
          ),
        const SizedBox(width: Insets.md),
        SizedBox(
          // (room for "26-week streak")
          width: 112,
          child: Tooltip(
            message: streak.inWeeks
                ? 'Weeks in a row that reached its number'
                : 'Scheduled days done in a row',
            child: Text(
              streakLabel(streak),
              key: ValueKey('habit-streak-${h.id}'),
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: streak.count == 0 ? g.textSecondary : g.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: archivedAt == null
                ? content
                // (quieter: it's out of the running)
                : Opacity(opacity: 0.7, child: content),
          ),
          const SizedBox(width: Insets.xs),
          if (archivedAt == null) ...[
            IconButton(
              key: ValueKey('habit-edit-${h.id}'),
              tooltip: 'Edit',
              // (compact: the room goes to the row's details line)
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: () => showHabitEditor(context, habit: h),
            ),
            IconButton(
              key: ValueKey('habit-archive-${h.id}'),
              focusNode: archiveFocus,
              tooltip: 'Archive (its history is kept)',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.archive_outlined, size: 20),
              onPressed: onArchive,
            ),
          ] else ...[
            // (where Edit is on an active row: the buttons line up)
            const SizedBox(width: 40),
            IconButton(
              key: ValueKey('habit-unarchive-${h.id}'),
              tooltip:
                  'Unarchive (the days since it was archived count as '
                  'missed again)',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.unarchive_outlined, size: 20),
              onPressed: () => _unarchive(context),
            ),
          ],
          IconButton(
            key: ValueKey('habit-delete-${h.id}'),
            tooltip: 'Delete',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: () => _delete(context),
          ),
        ],
      ),
    );
  }
}

/// One day of the week for one habit: its letter, and its tick when the
/// day has come and the habit is scheduled on it.
class _Day extends StatelessWidget {
  const _Day({
    required this.habit,
    required this.day,
    required this.today,
    required this.done,
    this.readOnly = false,
  });

  final Habit habit;
  final DateTime day;
  final DateTime today;
  final Set<String> done;

  /// Only to look at (an archived habit): no tick to click or Tab to.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final isToday = day.isSameDay(today);
    final future = day.startOfDay.isAfter(today.startOfDay);
    final scheduled = isScheduledOn(habit, day);
    final isDone = done.contains(dayKey(day));
    final name = DateFormat('EEEE d MMM').format(day);
    final color = Color(habit.color | 0xFF000000);
    final Widget mark;
    if (!scheduled && !isDone) {
      // Not one of its days.
      mark = Tooltip(
        message: '$name: not one of its days',
        child: Container(
          width: 8,
          height: 2,
          color: g.textSecondary.withValues(alpha: 0.5),
        ),
      );
    } else if (readOnly &&
        !isDone &&
        day.startOfDay.isAfter(habitEnd(habit, today))) {
      // After it was archived: nothing was asked of it (dashed, as on its
      // calendar).
      mark = Tooltip(
        message: '$name: after it was archived',
        child: SizedBox(
          key: ValueKey('habit-day-after-${habit.id}-${dayKey(day)}'),
          width: 20,
          height: 20,
          child: DashedOutline(
            radius: 10,
            color: g.textSecondary.withValues(alpha: 0.6),
          ),
        ),
      );
    } else if (future) {
      mark = Tooltip(
        message: '$name: still to come',
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: g.textSecondary.withValues(alpha: 0.35),
              width: 1.5,
            ),
          ),
        ),
      );
    } else if (readOnly) {
      // Only to look at: a tick drawn in the habit's colour on an empty
      // circle (not the filled one that can be clicked).
      mark = Tooltip(
        message:
            '$name: ${isDone ? 'done' : 'not done'} (read only: it’s '
            'archived)',
        child: Container(
          key: ValueKey('habit-day-seen-${habit.id}-${dayKey(day)}'),
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: color.withValues(alpha: isDone ? 0.8 : 0.5),
              width: 1.5,
            ),
          ),
          child: isDone
              ? Icon(Icons.check_rounded, size: 14, color: color)
              : null,
        ),
      );
    } else {
      mark = Tooltip(
        message: isDone ? '$name: done' : '$name: not done',
        child: AnimatedCheck(
          key: ValueKey('habit-day-${habit.id}-${dayKey(day)}'),
          size: 20,
          focusable: true,
          color: color,
          checked: isDone,
          semanticLabel: '${habit.name}, $name',
          onChanged: (v) =>
              HabitActions.of(context).setDone(habit, day, done: v),
        ),
      );
    }
    return SizedBox(
      width: 30,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Text(
              DateFormat('EEEEE').format(day),
              style: context.text.labelSmall?.copyWith(
                fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                color: isToday ? g.accent : g.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(height: 22, child: Center(child: mark)),
        ],
      ),
    );
  }
}
