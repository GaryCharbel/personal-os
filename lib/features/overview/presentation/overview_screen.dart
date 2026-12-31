import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../capture/presentation/quick_capture_dialog.dart';
import '../../tasks/application/task_actions.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../application/briefing.dart';
import '../application/overview.dart';
import '../application/schedule.dart';

/// The home screen: what's happening today at a glance.
class OverviewScreen extends ConsumerStatefulWidget {
  const OverviewScreen({super.key});

  @override
  ConsumerState<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends ConsumerState<OverviewScreen>
    with TaskDetailsHost {
  @override
  void initState() {
    super.initState();
    initTaskDetails();
  }

  @override
  void dispose() {
    disposeTaskDetails();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    final now = ref.watch(nowProvider);
    final formats = ref.watch(dateFormatsProvider);
    final name = ref.watch(settingsProvider.select((s) => s.userName));
    // First name only ("Good morning, Alex."); the default name ("You")
    // would read oddly in a greeting.
    final greeting = greetingWithName(now, name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: greeting,
          info:
              'Today at a glance. Numbers follow the Work/Personal view. '
              'Type in the capture field and press Enter to add anything.',
          actions: [
            Pill(
              key: const Key('overview-date'),
              icon: Icons.calendar_today_rounded,
              label: formats.longDate(now),
              // In the page header, straight on the page.
              onCard: false,
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.xxl,
            ),
            children: const [
              _CaptureField(),
              SizedBox(height: Insets.lg),
              _Briefing(),
              SizedBox(height: Insets.lg),
              _TodayTiles(),
              SizedBox(height: Insets.lg),
              _TodaySchedule(),
              SizedBox(height: Insets.lg),
              _PriorityTasks(),
              SizedBox(height: Insets.lg),
              _Upcoming(),
            ],
          ),
        ),
      ],
    );
  }
}

/// Today in a few spoken-style sentences, built on this computer: tasks
/// left and overdue, events, the next reminder, the top priority.
class _Briefing extends ConsumerWidget {
  const _Briefing();

  /// Figures and times stand out in the plain words (titles are bold
  /// whole, as the builder marks them).
  static final _figure = RegExp(r'\d[\d:]*(?:\s?[AP]M)?');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final briefing = ref.watch(todayBriefingProvider);
    return SectionCard(
      key: const Key('overview-briefing'),
      title: 'Today’s briefing',
      info:
          'Built on this computer from today’s tasks, events and reminders '
          'in the current Work/Personal view. Nothing is sent anywhere: it '
          'works offline and with the assistant off. Notes are never part '
          'of it.',
      trailing: IconChip(icon: Icons.auto_awesome_rounded, color: g.accent),
      child: briefing.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 48, child: LoadingState()),
        error: (e, _) =>
            _BriefingError(error: e, onRetry: () => retryTodayBriefing(ref)),
        data: (b) {
          final base = context.text.bodyLarge?.copyWith(
            color: g.textPrimary,
            fontWeight: FontWeight.w500,
            height: 1.45,
          );
          final strong = base?.copyWith(fontWeight: FontWeight.w800);
          final spans = <TextSpan>[];
          for (final (i, line) in b.parts.indexed) {
            if (i > 0) spans.add(const TextSpan(text: ' '));
            for (final part in line) {
              if (part.title) {
                spans.add(TextSpan(text: part.text, style: strong));
                continue;
              }
              final text = part.text;
              var at = 0;
              for (final m in _figure.allMatches(text)) {
                if (m.start > at) {
                  spans.add(TextSpan(text: text.substring(at, m.start)));
                }
                spans.add(TextSpan(text: m[0], style: strong));
                at = m.end;
              }
              if (at < text.length) {
                spans.add(TextSpan(text: text.substring(at)));
              }
            }
          }
          return Text.rich(
            key: const Key('overview-briefing-text'),
            // Whole: titles are already shortened, and the page scrolls.
            TextSpan(style: base, children: spans),
          );
        },
      ),
    );
  }
}

/// The briefing's error in one short row (the page's other cards say
/// more): what happened and Try again; the details on hover.
class _BriefingError extends StatelessWidget {
  const _BriefingError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Row(
      key: const Key('overview-briefing-error'),
      children: [
        Tooltip(
          message:
              '$error\n\nYour data is stored locally and is safe. If it '
              'keeps failing, restore the latest backup from Settings → Data.',
          child: Icon(
            Icons.error_outline_rounded,
            size: 20,
            color: AppPalette.dangerText(isDark: g.isDark),
          ),
        ),
        const SizedBox(width: Insets.md),
        Expanded(
          child: Text(
            "Couldn't put together today's briefing. Your data is safe: "
            'try again.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodyMedium?.copyWith(
              color: g.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: Insets.md),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}

/// The prominent quick capture input: type, Enter, confirm in the box.
class _CaptureField extends StatefulWidget {
  const _CaptureField();

  @override
  State<_CaptureField> createState() => _CaptureFieldState();
}

class _CaptureFieldState extends State<_CaptureField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final added = await showQuickCapture(
      context,
      initialText: _controller.text,
    );
    // Cancelled (or a box was already open): keep what was typed.
    if (added && mounted) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return GlassSurface(
      padding: const EdgeInsets.symmetric(
        horizontal: Insets.lg,
        vertical: Insets.sm,
      ),
      radius: Radii.lg,
      child: Row(
        children: [
          Icon(Icons.bolt_rounded, color: g.accent, size: 26),
          const SizedBox(width: Insets.md),
          Expanded(
            child: TextField(
              key: const Key('overview-capture'),
              controller: _controller,
              style: context.text.titleMedium,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _open(),
              decoration: const InputDecoration(
                hintText:
                    'Capture anything: “Finish the landing page tomorrow at '
                    '3 PM”',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
            ),
          ),
          Tooltip(
            message:
                'Opens the capture box to check and confirm '
                '(Ctrl+Space anywhere)',
            child: TextButton(onPressed: _open, child: const Text('Capture')),
          ),
        ],
      ),
    );
  }
}

/// Completed, remaining, overdue, next reminder, today's completion.
class _TodayTiles extends ConsumerWidget {
  const _TodayTiles();

  static const _completed = 'Completed today';
  static const _remaining = 'Remaining today';
  static const _overdue = 'Overdue';
  static const _next = 'Next reminder';
  static const _work = 'Today’s work';
  static const _labels = [_completed, _remaining, _overdue, _next, _work];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(todayStatsProvider);
    final next = ref.watch(nextReminderProvider).value;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    return stats.when(
      skipLoadingOnReload: true,
      loading: () => const SizedBox(height: 120, child: LoadingState()),
      error: (e, _) => ErrorState(
        error: e,
        what: "Couldn't work out today's numbers.",
        onRetry: () => retryTodayStats(ref),
      ),
      data: (s) {
        final tiles = [
          StatTile(
            key: const Key('tile-completed'),
            label: _completed,
            value: '${s.completed}',
            icon: Icons.check_circle_rounded,
            color: AppPalette.success,
          ),
          StatTile(
            key: const Key('tile-remaining'),
            label: _remaining,
            value: '${s.remaining}',
            icon: Icons.radio_button_unchecked_rounded,
          ),
          StatTile(
            key: const Key('tile-overdue'),
            label: _overdue,
            value: '${s.overdue}',
            icon: Icons.error_outline_rounded,
            color: s.overdue > 0 ? AppPalette.danger : null,
          ),
          StatTile(
            key: const Key('tile-next-reminder'),
            label: _next,
            value: next == null
                ? 'None'
                : formats.due(next.at, hasTime: true, now: today),
            footnote: next?.title,
            icon: Icons.notifications_active_rounded,
          ),
          Tooltip(
            message:
                'Completed today, out of everything due today, overdue or '
                'on My Day (My Day’s own progress counts only its list)',
            child: StatTile(
              key: const Key('tile-percent'),
              label: _work,
              value: '${s.percent}%',
              footnote: s.completed + s.remaining + s.overdue == 0
                  ? 'Nothing due today'
                  : '${s.completed} of ${s.completed + s.remaining + s.overdue}',
              icon: Icons.donut_large_rounded,
            ),
          ),
        ];
        // As many per row as fit (no horizontal scroll at 1100x700); each
        // row fills the width (a shorter last row stretches) and its tiles
        // share one height.
        return LayoutBuilder(
          builder: (context, c) {
            const gap = Insets.md;
            // As many as fit, then balanced (5 tiles: 3+2, never 4+1).
            // With enlarged text, a tile at least wide enough for the
            // longest label (a tile cuts its label short with "…"); at
            // normal size, the 220 px rule as before.
            final fit =
                (MediaQuery.textScalerOf(context).scale(1) <= 1
                        ? c.maxWidth / 220
                        : (c.maxWidth + gap) /
                              (math.max(
                                    220.0,
                                    StatTile.minWidthFor(context, _labels),
                                  ) +
                                  gap))
                    .floor()
                    .clamp(1, tiles.length);
            final rows = (tiles.length / fit).ceil();
            final perRow = (tiles.length / rows).ceil();
            return Column(
              key: const Key('today-tiles'),
              children: [
                for (var i = 0; i < tiles.length; i += perRow) ...[
                  if (i > 0) const SizedBox(height: gap),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (j, t)
                            in tiles.skip(i).take(perRow).indexed) ...[
                          if (j > 0) const SizedBox(width: gap),
                          Expanded(child: t),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// Today in time order: timed tasks and reminders, all-day deadlines on
/// top, past items dimmed, a line at the current time.
class _TodaySchedule extends ConsumerWidget {
  const _TodaySchedule();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = ref.watch(todayScheduleProvider);
    final now = ref.watch(nowProvider);
    return SectionCard(
      key: const Key('today-schedule'),
      title: 'Today’s schedule',
      info:
          'Tasks due today (at their time, or all day) and reminders going '
          'off today (a repeating reminder shows its next time). Click a '
          'task to open it. Meetings join when the calendar arrives.',
      child: schedule.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 80, child: LoadingState()),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load today's schedule.",
          onRetry: () => retryTodaySchedule(ref),
        ),
        data: (entries) {
          if (entries.isEmpty) {
            return const EmptyState(
              key: Key('schedule-empty'),
              compact: true,
              icon: Icons.event_available_rounded,
              title: 'Nothing scheduled today',
              message: 'Tasks with a time today and reminders show up here.',
            );
          }
          // The "now" line goes before the first timed entry still ahead.
          final nowIndex = entries.indexWhere(
            (e) => e.at != null && !e.at!.isBefore(now),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i == nowIndex) _NowLine(now: now),
                _ScheduleRow(entry: entries[i], now: now),
              ],
              if (nowIndex == -1 && entries.any((e) => e.at != null))
                _NowLine(now: now),
            ],
          );
        },
      ),
    );
  }
}

class _ScheduleRow extends ConsumerWidget {
  const _ScheduleRow({required this.entry, required this.now});
  final ScheduleEntry entry;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final at = entry.at;
    final past = entry.done || (at != null && at.isBefore(now));
    final isTask = entry.kind == ScheduleKind.task;
    // A reminder whose time passed without going off (app was closed).
    final missed = !isTask && !entry.done && at != null && at.isBefore(now);
    final taskId = entry.taskId;
    final timeText = at == null ? 'All day' : formats.time(at);
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Insets.sm),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                timeText,
                style: context.text.bodySmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: past ? g.textSecondary : g.textPrimary,
                ),
              ),
            ),
          ),
          Icon(
            isTask
                ? (entry.done
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded)
                : Icons.notifications_rounded,
            size: 18,
            color: past ? g.textSecondary : g.accent,
          ),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: Text(
              entry.title,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: past ? g.textSecondary : g.textPrimary,
                decoration: entry.done && isTask
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
          if (!isTask)
            Text(
              missed ? 'Missed' : 'Reminder',
              style: context.text.labelSmall?.copyWith(
                color: missed
                    ? AppPalette.warningText(isDark: g.isDark)
                    : g.textSecondary,
                fontWeight: missed ? FontWeight.w800 : null,
              ),
            ),
        ],
      ),
    );
    // One line for screen readers: "Task, 3:00 PM, Write report, done".
    final spoken = [
      isTask ? 'Task' : (missed ? 'Missed reminder' : 'Reminder'),
      timeText,
      entry.title,
      if (entry.done) 'done',
    ].join(', ');
    final labelled = Semantics(
      label: spoken,
      excludeSemantics: true,
      button: taskId != null,
      child: row,
    );
    if (taskId == null) return labelled;
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.sm),
      onTap: () => ref.read(selectedTaskProvider.notifier).select(taskId),
      child: labelled,
    );
  }
}

class _NowLine extends ConsumerWidget {
  const _NowLine({required this.now});
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    return Padding(
      key: const Key('schedule-now'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 78 + Insets.sm,
            child: Text(
              'Now ${formats.time(now)}',
              style: context.text.labelSmall?.copyWith(
                color: g.accent,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Expanded(child: Container(height: 2, color: g.accent)),
        ],
      ),
    );
  }
}

/// Today's most important open tasks, each one actionable in place.
class _PriorityTasks extends ConsumerWidget {
  const _PriorityTasks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(priorityTasksProvider);
    return SectionCard(
      key: const Key('priority-tasks'),
      title: 'Priority tasks',
      info:
          'Today’s most important open tasks (overdue, due today or on My '
          'Day), highest priority first. Complete, change the priority or '
          'the deadline right here; click a title to open it.',
      child: tasks.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 80, child: LoadingState()),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load today's tasks.",
          onRetry: () => retryTodaySchedule(ref),
        ),
        data: (list) => list.isEmpty
            ? const EmptyState(
                key: Key('priority-empty'),
                compact: true,
                icon: Icons.task_alt_rounded,
                title: 'Nothing pressing today',
                message:
                    'Overdue tasks, tasks due today and My Day '
                    'picks show up here.',
              )
            : Column(children: [for (final t in list) _PriorityRow(task: t)]),
      ),
    );
  }
}

class _PriorityRow extends ConsumerWidget {
  const _PriorityRow({required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final actions = TaskActions.of(context);
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    final today = DateTime(now.year, now.month, now.day);
    final due = task.dueAt;
    final overdue = groupFor(task, now) == TaskGroup.overdue;

    // Moving keeps the time of day of a timed task (3 PM stays 3 PM).
    Future<void> moveTo(DateTime? day) {
      final at = due?.toLocal();
      if (day == null) return actions.setDueMany([task], null);
      if (task.hasDueTime && at != null) {
        return actions.setDueMany(
          [task],
          DateTime(day.year, day.month, day.day, at.hour, at.minute),
          hasTime: true,
        );
      }
      return actions.setDueMany([task], day);
    }

    Future<void> pickDue() async {
      final picked = await showDatePicker(
        context: context,
        initialDate: due?.toLocal() ?? today,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (picked != null) await moveTo(picked);
    }

    return Padding(
      key: ValueKey('priority-${task.id}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          IconButton(
            key: ValueKey('priority-complete-${task.id}'),
            tooltip: 'Complete',
            onPressed: () => actions.toggleComplete(context, task),
            icon: Icon(Icons.radio_button_unchecked_rounded, color: g.accent),
          ),
          PopupMenuButton<Priority>(
            key: ValueKey('priority-level-${task.id}'),
            tooltip: 'Priority: ${task.priority.label}. Click to change',
            initialValue: task.priority,
            onSelected: (p) => actions.setPriorityMany([task], p),
            itemBuilder: (_) => [
              for (final p in Priority.values)
                PopupMenuItem(
                  value: p,
                  child: Row(
                    children: [
                      PriorityDot(priority: p),
                      const SizedBox(width: Insets.sm),
                      Text(p.label),
                    ],
                  ),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: PriorityDot(priority: task.priority),
            ),
          ),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.sm),
              onTap: () =>
                  ref.read(selectedTaskProvider.notifier).select(task.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  task.title,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: Insets.sm),
          if (task.recurrence != null)
            // A quick move would restart the whole series: change it in
            // the task's details, where that's explained.
            Tooltip(
              message: 'Repeating task: change its deadline in its details',
              child: InkWell(
                key: ValueKey('priority-due-${task.id}'),
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () =>
                    ref.read(selectedTaskProvider.notifier).select(task.id),
                child: Pill(
                  icon: Icons.repeat_rounded,
                  label: due == null
                      ? 'No date'
                      : formats.due(due, hasTime: task.hasDueTime, now: now),
                  color: overdue ? AppPalette.danger : null,
                ),
              ),
            )
          else
            PopupMenuButton<String>(
              key: ValueKey('priority-due-${task.id}'),
              tooltip: 'Change the deadline',
              onSelected: (v) => switch (v) {
                // Calendar days, not 24h steps (right across clock changes).
                'today' => moveTo(today),
                'tomorrow' => moveTo(today.addDays(1)),
                'week' => moveTo(today.addDays(7)),
                'none' => moveTo(null),
                _ => pickDue(),
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'today', child: Text('Today')),
                PopupMenuItem(value: 'tomorrow', child: Text('Tomorrow')),
                PopupMenuItem(value: 'week', child: Text('In a week')),
                PopupMenuItem(value: 'pick', child: Text('Pick a date…')),
                PopupMenuDivider(),
                PopupMenuItem(value: 'none', child: Text('No date')),
              ],
              child: Pill(
                icon: Icons.event_rounded,
                label: due == null
                    ? 'No date'
                    : formats.due(due, hasTime: task.hasDueTime, now: now),
                color: overdue ? AppPalette.danger : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// The next 7 days of deadlines, by day (the top few per day; the rest in
/// Tasks).
class _Upcoming extends ConsumerWidget {
  const _Upcoming();

  static const _perDay = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final days = ref.watch(upcomingProvider);
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    return SectionCard(
      key: const Key('upcoming'),
      title: 'Next 7 days',
      info:
          'Open tasks due over the coming week, by day. Events join when '
          'the calendar arrives.',
      child: days.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 80, child: LoadingState()),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load the coming week.",
          onRetry: () => ref.invalidate(upcomingProvider),
        ),
        data: (list) => list.isEmpty
            ? const EmptyState(
                key: Key('upcoming-empty'),
                compact: true,
                icon: Icons.date_range_rounded,
                title: 'Nothing due this week',
                message: 'Tasks due in the next 7 days show up here.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in list) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: Insets.sm, bottom: 2),
                      child: Text(
                        formats.relativeDay(d.day, now: now),
                        style: context.text.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: g.accent,
                        ),
                      ),
                    ),
                    for (final t in d.tasks.take(_Upcoming._perDay))
                      InkWell(
                        key: ValueKey('upcoming-${t.id}'),
                        borderRadius: BorderRadius.circular(Radii.sm),
                        onTap: () => ref
                            .read(selectedTaskProvider.notifier)
                            .select(t.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: Insets.sm,
                          ),
                          child: Row(
                            children: [
                              PriorityDot(priority: t.priority),
                              const SizedBox(width: Insets.sm),
                              Expanded(
                                child: Text(
                                  t.title,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (t.hasDueTime && t.dueAt != null)
                                Text(
                                  formats.time(t.dueAt!),
                                  style: context.text.bodySmall?.copyWith(
                                    color: g.textSecondary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (d.tasks.length > _Upcoming._perDay)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: ValueKey('upcoming-more-${d.day.day}'),
                          onPressed: () => context.go('/tasks'),
                          child: Text(
                            '+${d.tasks.length - _Upcoming._perDay} more in Tasks',
                          ),
                        ),
                      ),
                  ],
                ],
              ),
      ),
    );
  }
}
