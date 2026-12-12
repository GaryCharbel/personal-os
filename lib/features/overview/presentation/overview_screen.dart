import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../capture/presentation/quick_capture_dialog.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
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
    final name = ref.watch(settingsProvider.select((s) => s.userName)).trim();
    // First name only ("Good morning, Gary."); the default name ("You")
    // would read oddly in a greeting.
    final first = name.split(RegExp(r'\s+')).first;
    final greeting = first.isEmpty || first == 'You'
        ? '${greetingFor(now)}.'
        : '${greetingFor(now)}, $first.';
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
              _TodayTiles(),
              SizedBox(height: Insets.lg),
              _TodaySchedule(),
            ],
          ),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(todayStatsProvider);
    final next = ref.watch(nextReminderProvider).value;
    final formats = ref.watch(dateFormatsProvider);
    return stats.when(
      skipLoadingOnReload: true,
      loading: () => const SizedBox(height: 120, child: LoadingState()),
      error: (e, _) => ErrorState(
        error: e,
        what: "Couldn't work out today's numbers.",
        onRetry: () => ref.invalidate(todayStatsProvider),
      ),
      data: (s) {
        final tiles = [
          StatTile(
            key: const Key('tile-completed'),
            label: 'Completed today',
            value: '${s.completed}',
            icon: Icons.check_circle_rounded,
            color: AppPalette.success,
          ),
          StatTile(
            key: const Key('tile-remaining'),
            label: 'Remaining today',
            value: '${s.remaining}',
            icon: Icons.radio_button_unchecked_rounded,
          ),
          StatTile(
            key: const Key('tile-overdue'),
            label: 'Overdue',
            value: '${s.overdue}',
            icon: Icons.error_outline_rounded,
            color: s.overdue > 0 ? AppPalette.danger : null,
          ),
          StatTile(
            key: const Key('tile-next-reminder'),
            label: 'Next reminder',
            value: next == null ? 'None' : formats.due(next.at, hasTime: true),
            footnote: next?.title,
            icon: Icons.notifications_active_rounded,
          ),
          Tooltip(
            message:
                'Completed today, out of everything due today, overdue or '
                'on My Day (My Day’s own progress counts only its list)',
            child: StatTile(
              key: const Key('tile-percent'),
              label: 'Today’s work',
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
            final fit = (c.maxWidth / 220).floor().clamp(1, tiles.length);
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
                color: missed ? AppPalette.warning : g.textSecondary,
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
