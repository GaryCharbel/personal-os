import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../domain/services/time_blocks.dart';
import '../../my_day/application/my_day.dart';
import '../application/planner_actions.dart';
import '../application/time_block_plan.dart';
import 'planner_widgets.dart';

/// Opens "Time blocks" for [day] in the Work/Personal view [environment]:
/// that day's planned tasks laid into the working hours around the
/// calendar's events, each block ticked, added only with Add to calendar.
/// When it closes the keyboard goes back to what opened it.
Future<void> showTimeBlocksSheet(
  BuildContext context, {
  required DateTime day,
  required LifeEnvironment? environment,
}) {
  // A plain toast behind the sheet has said its piece; one with Undo
  // stays, so it can still be used once the sheet closes.
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  return showAppDialog<void>(
    context: context,
    // A click outside doesn't throw away the choice of blocks.
    barrierDismissible: false,
    builder: (_) => TimeBlocksSheet(
      day: day,
      environment: environment,
      actions: PlannerActions.of(context),
    ),
  );
}

class TimeBlocksSheet extends ConsumerStatefulWidget {
  const TimeBlocksSheet({
    super.key,
    required this.day,
    required this.environment,
    required this.actions,
  });

  /// The day the blocks are for: the day it was opened on, even after
  /// midnight.
  final DateTime day;

  /// The Work/Personal view whose planned tasks get blocks (null: both).
  /// The events of both sides are busy time either way.
  final LifeEnvironment? environment;
  final PlannerActions actions;

  @override
  ConsumerState<TimeBlocksSheet> createState() => _TimeBlocksSheetState();
}

class _TimeBlocksSheetState extends ConsumerState<TimeBlocksSheet> {
  final _scroll = ScrollController();
  final _cancelFocus = FocusNode(debugLabel: 'time blocks cancel');

  /// The tasks whose block was unticked: left out when adding.
  final _unticked = <String>{};
  bool _saving = false;

  late final MyDayKey _key = (
    day: dayKey(widget.day),
    environment: widget.environment,
  );

  @override
  void dispose() {
    _scroll.dispose();
    _cancelFocus.dispose();
    super.dispose();
  }

  List<SuggestedBlock> _ticked(TimeBlockPlan plan) => [
    for (final b in plan.blocks)
      if (!_unticked.contains(b.task.id)) b,
  ];

  void _toggle(String taskId) => setState(() {
    if (!_unticked.remove(taskId)) _unticked.add(taskId);
  });

  Future<void> _add() async {
    if (_saving) return;
    final plan = ref.read(timeBlockPlanProvider(_key)).value;
    if (plan == null) return;
    final ticked = _ticked(plan);
    if (ticked.isEmpty) return;
    setState(() => _saving = true);
    var added = false;
    try {
      added = await widget.actions.addTimeBlocks(ticked, widget.day);
    } finally {
      if (mounted) {
        if (added) {
          Navigator.of(context).pop();
        } else {
          setState(() => _saving = false);
        }
      }
    }
  }

  /// Closes without adding; asks first when a tick was changed.
  Future<void> _leave() async {
    if (_saving) return;
    if (_unticked.isNotEmpty && !await _confirmLeave()) return;
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _confirmLeave() async {
    final leave = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('blocks-discard'),
        title: const Text('Close without adding?'),
        content: const Text(
          'You changed which blocks to add. Nothing has been added to the '
          'calendar yet.',
        ),
        actions: [
          TextButton(
            key: const Key('blocks-discard-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Close'),
          ),
          // Going on choosing is the main choice, and Enter's.
          FilledButton(
            key: const Key('blocks-keep'),
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep choosing'),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  /// Enter adds the ticked blocks from anywhere in the sheet but Cancel
  /// (whose own Enter closes it); Escape closes.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      _leave();
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !_cancelFocus.hasFocus) {
      _add();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(timeBlockPlanProvider(_key));
    final today = ref.watch(todayProvider);
    final formats = ref.watch(dateFormatsProvider);
    final past = dayKey(today) == _key.day
        ? null
        : formats.longDate(widget.day);
    final data = plan.value;
    final ticked = data == null ? 0 : _ticked(data).length;
    final nothingToAdd = data != null && data.blocks.isEmpty;
    return PopScope(
      // Escape and Cancel go through [_leave].
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: AlertDialog(
          key: const Key('blocks-sheet'),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  past == null ? 'Time blocks for today' : 'Time blocks, $past',
                  key: const Key('blocks-title'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message:
                    'Your tasks keep their plan order; a shorter one fills a '
                    'gap that a longer one before it doesn’t fit. Blocks go '
                    'into your working hours (Settings › General), around '
                    'the events on your calendar, from now on. Nothing is '
                    'added until you press Add to calendar, and added '
                    'blocks have no reminder.',
                child: Icon(
                  Icons.info_outline_rounded,
                  key: const Key('blocks-info'),
                  size: 18,
                  color: context.glass.textSecondary,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 640,
            // The list scrolls at small sizes: the bar shows that it does.
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.only(right: Insets.lg),
                child: plan.when(
                  skipLoadingOnReload: true,
                  loading: () => const SizedBox(
                    key: Key('blocks-loading'),
                    height: 160,
                    child: LoadingState(),
                  ),
                  error: (e, _) => ErrorState(
                    key: const Key('blocks-error'),
                    error: e,
                    what:
                        "Couldn't load today's plan and calendar, so no "
                        'blocks can be suggested.',
                    onRetry: () {
                      ref.invalidate(myDayTasksForProvider(_key));
                      ref.invalidate(dayEventsProvider(_key.day));
                    },
                  ),
                  data: (p) => _body(context, p, formats),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('blocks-cancel'),
              focusNode: _cancelFocus,
              // With nothing to add, the way out has the keyboard.
              autofocus: nothingToAdd || plan.hasError,
              onPressed: _leave,
              child: Text(nothingToAdd ? 'Close' : 'Cancel'),
            ),
            // Not offered while there is nothing that could be added.
            if (!nothingToAdd)
              Tooltip(
                message: ticked == 0
                    ? 'Tick at least one block to add'
                    : 'Add the ticked blocks to the calendar (Enter)',
                child: FilledButton.icon(
                  key: const Key('blocks-add'),
                  onPressed: _saving || ticked == 0 ? null : _add,
                  icon: const Icon(Icons.event_available_rounded, size: 18),
                  label: Text(
                    ticked == 0 ? 'Add to calendar' : 'Add $ticked to calendar',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, TimeBlockPlan p, DateFormats formats) {
    if (p.planned == 0 && p.done > 0) {
      return const EmptyState(
        key: Key('blocks-all-done'),
        compact: true,
        icon: Icons.check_circle_outline_rounded,
        title: 'Everything on today’s list is done.',
      );
    }
    if (p.planned == 0) {
      return const EmptyState(
        key: Key('blocks-no-tasks'),
        compact: true,
        icon: Icons.wb_sunny_outlined,
        title: 'Pick today’s tasks first',
        message:
            'Add tasks to today’s list (Plan today, or on My Day), then '
            'come back for their time blocks.',
      );
    }
    final g = context.glass;
    final hours =
        '${formats.time(_wall(p.hours.start))} – '
        '${formats.time(_wall(p.hours.end))}';
    final blocks = p.blocks.length;
    final firstBlock = p.day.whereType<BlockEntry>().firstOrNull?.task.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlannerSectionTitle(
          key: const Key('blocks-day-title'),
          title: 'Suggested blocks',
          icon: Icons.view_timeline_rounded,
          count: blocks,
          trailing: Tooltip(
            message: 'Your working hours. Change them in Settings › General.',
            child: Text(
              hours,
              key: const Key('blocks-hours'),
              style: context.text.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: g.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(height: Insets.sm),
        for (final o in p.allDay)
          _EventRow(
            key: ValueKey('blocks-allday-${o.event.id}'),
            occurrence: o,
            title: p.titleOf(o.event),
            hidden: p.hides(o.event),
            allDay: true,
          ),
        if (blocks == 0)
          EmptyState(
            key: const Key('blocks-none'),
            compact: true,
            icon: _allBlocked(p)
                ? Icons.event_available_rounded
                : p.onlyWaiting
                ? Icons.hourglass_empty_rounded
                : Icons.event_busy_rounded,
            title: _allBlocked(p)
                ? 'Every task is on the calendar already'
                : p.onlyWaiting
                ? 'Today’s tasks are all waiting on someone'
                : p.leftOut.any((l) => l.reason == LeftOutReason.workdayOver)
                ? 'Your workday is over'
                : 'Nothing can be placed today',
          ),
        for (final e in p.day)
          switch (e) {
            BlockEntry(:final block, :final task) => _BlockRow(
              key: ValueKey('blocks-block-${task.id}'),
              block: block,
              task: task,
              ticked: !_unticked.contains(task.id),
              // The list has the keyboard first: its first block.
              autofocus: task.id == firstBlock,
              onToggle: () => _toggle(task.id),
            ),
            EventEntry(:final occurrence) => _EventRow(
              key: ValueKey(
                'blocks-event-${occurrence.event.id}-'
                '${occurrence.start.millisecondsSinceEpoch}',
              ),
              occurrence: occurrence,
              title: p.titleOf(occurrence.event),
              hidden: p.hides(occurrence.event),
            ),
          },
        if (p.leftOut.isNotEmpty) ...[
          const SizedBox(height: Insets.lg),
          PlannerSectionTitle(
            key: const Key('blocks-left-out-title'),
            title: 'Not placed',
            icon: Icons.playlist_remove_rounded,
            count: p.leftOut.length,
            color: AppPalette.warning,
          ),
          const SizedBox(height: Insets.sm),
          for (final l in p.leftOut)
            _LeftOutRow(key: ValueKey('blocks-left-out-${l.task.id}'), item: l),
        ],
        if (p.conflicts.isNotEmpty) ...[
          const SizedBox(height: Insets.lg),
          PlannerSectionTitle(
            key: const Key('blocks-conflicts-title'),
            title: 'Overlapping events',
            icon: Icons.warning_amber_rounded,
            count: p.conflicts.length,
            color: AppPalette.warning,
            info:
                'Events on your calendar that overlap each other in your '
                'working hours, from now on. Nothing is changed; move one '
                'on the calendar if they clash.',
          ),
          const SizedBox(height: Insets.sm),
          for (final (i, c) in p.conflicts.indexed)
            _ConflictRow(key: ValueKey('blocks-conflict-$i'), conflict: c),
        ],
      ],
    );
  }

  /// Whether every planned task already has an event that day.
  static bool _allBlocked(TimeBlockPlan p) =>
      p.leftOut.isNotEmpty &&
      p.leftOut.every((l) => l.reason == LeftOutReason.alreadyOnCalendar);

  DateTime _wall(int minutes) => DateTime(
    widget.day.year,
    widget.day.month,
    widget.day.day,
    minutes ~/ 60,
    minutes % 60,
  );
}

/// "9:00 AM – 10:30 AM" in the app's 12/24-hour format.
String _range(DateFormats f, DateTime start, DateTime end) =>
    '${f.time(start)} – ${f.time(end)}';

/// One suggested block: its tick, its time in bold, the task and its
/// length (or that the length is the default). The whole card ticks and
/// unticks; keyboard focus outlines it. Read out as one sentence.
class _BlockRow extends ConsumerStatefulWidget {
  const _BlockRow({
    super.key,
    required this.block,
    required this.task,
    required this.ticked,
    required this.autofocus,
    required this.onToggle,
  });

  final SuggestedBlock block;
  final Task task;
  final bool ticked;
  final bool autofocus;
  final VoidCallback onToggle;

  @override
  ConsumerState<_BlockRow> createState() => _BlockRowState();
}

class _BlockRowState extends ConsumerState<_BlockRow> {
  late final _focus = FocusNode(debugLabel: 'block ${widget.task.id}');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final f = ref.watch(dateFormatsProvider);
    final b = widget.block;
    final on = widget.ticked;
    final time = _range(f, b.start, b.end);
    final length = b.fromEstimate
        ? formatMinutes(b.minutes)
        : '${b.minutes} min by default';
    final sentence =
        '${f.time(b.start)} to ${f.time(b.end)}, ${widget.task.title}, '
        '${b.fromEstimate ? formatMinutes(b.minutes) : '${b.minutes} minutes, '
                  'the length for a task with no estimate'}. '
        '${on ? 'Ticked: it will be added.' : 'Not ticked: it will be left '
                  'out.'}';
    final shape = BorderRadius.circular(Radii.lg);
    return Padding(
      padding: const EdgeInsets.only(bottom: Insets.xs),
      child: ListenableBuilder(
        listenable: _focus,
        builder: (context, child) => DecoratedBox(
          // Focus is an outline in front of the card, never a fill.
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: shape,
            border: Border.all(
              color: _focus.hasFocus
                  ? g.focusRing
                  : g.focusRing.withValues(alpha: 0),
              width: 2,
            ),
          ),
          child: child,
        ),
        child: GlassCard(
          onTap: widget.onToggle,
          padding: const EdgeInsets.fromLTRB(
            Insets.xs,
            Insets.sm,
            Insets.md,
            Insets.sm,
          ),
          child: Row(
            children: [
              Checkbox(
                key: ValueKey('blocks-tick-${widget.task.id}'),
                focusNode: _focus,
                autofocus: widget.autofocus,
                semanticLabel: sentence,
                value: on,
                overlayColor: WidgetStateProperty.resolveWith(
                  (s) =>
                      s.contains(WidgetState.focused) &&
                          !s.contains(WidgetState.hovered)
                      ? g.accent.withValues(alpha: 0)
                      : null,
                ),
                onChanged: (_) => widget.onToggle(),
              ),
              const SizedBox(width: Insets.xs),
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        time,
                        key: ValueKey('blocks-time-${widget.task.id}'),
                        style: context.text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: on ? g.textPrimary : g.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: widget.task.title,
                        child: Text(
                          widget.task.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: on ? g.textPrimary : g.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: Insets.sm),
              ExcludeSemantics(
                child: b.fromEstimate
                    ? Pill(label: length, icon: Icons.timer_outlined)
                    : Tooltip(
                        message:
                            'This task has no estimate, so it gets '
                            '${b.minutes} minutes. Give it an estimate for '
                            'a better fit.',
                        child: Pill(
                          key: ValueKey('blocks-default-${widget.task.id}'),
                          label: length,
                          icon: Icons.timer_outlined,
                          color: AppPalette.warning,
                          textColor: AppPalette.warningText(isDark: g.isDark),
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

/// An event already on the calendar, between the blocks: greyed, fixed.
class _EventRow extends ConsumerWidget {
  const _EventRow({
    super.key,
    required this.occurrence,
    required this.title,
    required this.hidden,
    this.allDay = false,
  });
  final EventOccurrence occurrence;

  /// What it's called here: its title, or "Busy" when it is on the other
  /// side than the one viewed ([hidden]).
  final String title;
  final bool hidden;
  final bool allDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final f = ref.watch(dateFormatsProvider);
    final e = occurrence.event;
    final when = allDay
        ? 'All day'
        : _range(f, occurrence.start, occurrence.end);
    final sentence = allDay
        ? 'All day, $title, on your calendar; it takes no time from '
              'the blocks.'
        : '${f.time(occurrence.start)} to ${f.time(occurrence.end)}, '
              '$title, already on your calendar.';
    return Padding(
      padding: const EdgeInsets.only(bottom: Insets.xs),
      child: Semantics(
        container: true,
        label: sentence,
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: g.surface,
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: g.border),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Insets.xs,
              Insets.sm,
              Insets.md,
              Insets.sm,
            ),
            child: Row(
              children: [
                // As wide as a block's tick, so the times line up.
                SizedBox(
                  width: kMinInteractiveDimension,
                  child: Icon(
                    allDay ? Icons.today_rounded : Icons.event_rounded,
                    size: 20,
                    color: g.textSecondary,
                  ),
                ),
                const SizedBox(width: Insets.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        when,
                        style: context.text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: g.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: title,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: g.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Insets.sm),
                Pill(
                  label:
                      !hidden && e.category == EventRepository.timeBlockCategory
                      ? 'Time block'
                      : 'On the calendar',
                  icon: Icons.lock_outline_rounded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A planned task that got no block, with why in words.
class _LeftOutRow extends StatelessWidget {
  const _LeftOutRow({super.key, required this.item});
  final LeftOut item;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final t = item.task;
    final already = item.reason == LeftOutReason.alreadyOnCalendar;
    final needs = item.minutes;
    return Padding(
      padding: const EdgeInsets.only(bottom: Insets.xs),
      child: Semantics(
        container: true,
        label:
            '${t.title}: ${item.reason.label}'
            '${needs == null ? '' : ', needs ${formatMinutes(needs)}'}.',
        excludeSemantics: true,
        child: GlassCard(
          padding: const EdgeInsets.fromLTRB(
            Insets.md,
            Insets.sm,
            Insets.md,
            Insets.sm,
          ),
          child: Row(
            children: [
              PriorityDot(priority: t.priority),
              const SizedBox(width: Insets.sm),
              Expanded(
                child: Tooltip(
                  message: t.title,
                  child: Text(
                    t.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (needs != null) ...[
                const SizedBox(width: Insets.sm),
                Text(
                  formatMinutes(needs),
                  style: context.text.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textSecondary,
                  ),
                ),
              ],
              const SizedBox(width: Insets.sm),
              Flexible(
                child: Pill(
                  key: ValueKey('blocks-reason-${t.id}'),
                  label: item.reason.label,
                  icon: already
                      ? Icons.event_available_rounded
                      : Icons.schedule_rounded,
                  color: already ? AppPalette.success : AppPalette.warning,
                  textColor: already
                      ? null
                      : AppPalette.warningText(isDark: g.isDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two events that overlap, and when.
class _ConflictRow extends ConsumerWidget {
  const _ConflictRow({super.key, required this.conflict});
  final BusyConflict conflict;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(dateFormatsProvider);
    final c = conflict;
    final text =
        '“${c.first.title}” and “${c.second.title}” overlap '
        '${_range(f, c.start, c.end)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: Insets.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: AppPalette.warningText(isDark: context.glass.isDark),
          ),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: Text(
              text,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
