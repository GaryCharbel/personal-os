import 'dart:math' as math;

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
import '../../../data/repositories/planning_repository.dart';
import '../../my_day/application/my_day.dart';
import '../../my_day/application/suggestions.dart';
import '../application/planner.dart';
import '../application/planner_actions.dart';
import 'planner_widgets.dart';

/// Opens "Plan today" for today's date, in the current Work/Personal view:
/// the intention, and today's list with My Day's suggestions to add or
/// take off.
Future<void> showPlanDaySheet(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = container.read(dailyReviewProvider).value;
  // A plain toast behind the sheet has said its piece; one with Undo
  // stays, so it can still be used once the sheet closes.
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  return showAppDialog<void>(
    context: context,
    // A click outside doesn't throw away what was typed.
    barrierDismissible: false,
    builder: (_) => PlanDaySheet(
      day: container.read(todayProvider),
      environment: container.read(environmentFilterProvider).environment,
      initialIntention: saved?.intention ?? '',
      editing: saved?.plannedAt != null,
      actions: PlannerActions.of(context),
    ),
  );
}

class PlanDaySheet extends ConsumerStatefulWidget {
  const PlanDaySheet({
    super.key,
    required this.day,
    required this.environment,
    required this.initialIntention,
    required this.editing,
    required this.actions,
  });

  /// The day being planned: the day it was opened on, even after midnight.
  final DateTime day;

  /// The Work/Personal view it was opened in (null: both).
  final LifeEnvironment? environment;
  final String initialIntention;

  /// The day already has a plan: "Edit plan".
  final bool editing;
  final PlannerActions actions;

  @override
  ConsumerState<PlanDaySheet> createState() => _PlanDaySheetState();
}

class _PlanDaySheetState extends ConsumerState<PlanDaySheet> {
  late final _intention = TextEditingController(text: widget.initialIntention);
  final _intentionFocus = FocusNode(debugLabel: 'plan intention');
  final _scroll = ScrollController();
  final _buttons = <String, FocusNode>{};

  /// Tasks taken off the list from this sheet: they stay in place with
  /// "Put back" until it closes (or the task is completed or deleted).
  final _takenOff = <Task>[];

  /// Where the keyboard goes once a just-added suggestion has left the
  /// suggestions: the one that took its place.
  ({String id, int index})? _refocus;

  /// A row taken off or put back: its button keeps the keyboard.
  ({String id, bool picked})? _follow;

  String? _problem;
  bool _saving = false;

  late final String _dayKey = dayKey(widget.day);
  late final MyDayKey _listKey = (
    day: _dayKey,
    environment: widget.environment,
  );

  bool get _dirty => _intention.text.trim() != widget.initialIntention.trim();

  @override
  void dispose() {
    _intention.dispose();
    _intentionFocus.dispose();
    _scroll.dispose();
    for (final f in _buttons.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _nodeFor(String id) =>
      _buttons.putIfAbsent(id, () => FocusNode(debugLabel: 'plan $id'));

  /// The day's name once it is no longer today (the sheet was left open
  /// past midnight); null while it is today. (Reads: build watches the
  /// clock and the date format, so the sheet follows them.)
  String? _pastDayLabel() {
    if (dayKey(ref.read(todayProvider)) == _dayKey) return null;
    return ref.read(dateFormatsProvider).longDate(widget.day);
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = PlanningRepository.intentionProblem(_intention.text);
    if (problem != null) {
      setState(() => _problem = problem);
      _intentionFocus.requestFocus();
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.savePlan(
        _dayKey,
        _intention.text,
        dayLabel: _pastDayLabel(),
      );
    } finally {
      if (mounted) {
        if (saved) {
          Navigator.of(context).pop();
        } else {
          setState(() => _saving = false);
        }
      }
    }
  }

  /// Closes without saving; asks first when typed text would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty &&
        !await confirmPlannerDiscard(
          context,
          key: const Key('plan-discard'),
          title: widget.editing
              ? 'Discard your changes?'
              : 'Discard this plan?',
          kept: 'Changes to the day’s list are kept.',
        )) {
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _takeOff(Task t) async {
    setState(() {
      _takenOff
        ..removeWhere((x) => x.id == t.id)
        ..add(t);
      _follow = (id: t.id, picked: false);
    });
    await widget.actions.takeOff(t);
  }

  Future<void> _putBack(Task t) async {
    // (it stays listed as taken off until the list has it again)
    setState(() => _follow = (id: t.id, picked: true));
    if (await widget.actions.putOn(t, _dayKey, putBack: true) || !mounted) {
      return;
    }
    // Completed or deleted meanwhile: it said so; the row goes.
    setState(() {
      _follow = null;
      _takenOff.removeWhere((x) => x.id == t.id);
    });
    _intentionFocus.requestFocus();
  }

  Future<void> _add(Task t, int index) async {
    _refocus = (id: t.id, index: index);
    if (!await widget.actions.putOn(t, _dayKey, putBack: false)) {
      _refocus = null;
    }
  }

  /// Once the added suggestion has gone from [suggested], focuses the one
  /// in its place (or the intention when none is left).
  void _applyRefocus(List<MyDaySuggestion> suggested) {
    final r = _refocus;
    if (r == null || suggested.any((s) => s.task.id == r.id)) return;
    _refocus = null;
    final target = suggested.isEmpty
        ? _intentionFocus
        : _nodeFor(suggested[math.min(r.index, suggested.length - 1)].task.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) target.requestFocus();
    });
  }

  /// Once a row taken off (or put back) has moved, its button has the
  /// keyboard again in its new place.
  void _applyFollow(Set<String> pickedIds) {
    final f = _follow;
    if (f == null || pickedIds.contains(f.id) != f.picked) return;
    _follow = null;
    final node = _nodeFor(f.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final offer = ref.watch(planOfferProvider(_listKey));
    // The title (and where the unfinished go) follow the clock.
    ref.watch(todayProvider);
    ref.watch(dateFormatsProvider);
    final past = _pastDayLabel();
    final title = widget.editing
        ? (past == null ? 'Edit plan' : 'Edit plan for $past')
        : (past == null ? 'Plan today' : 'Plan $past');
    return PopScope(
      // Escape and Cancel go through [_leave].
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: AlertDialog(
          key: const Key('plan-sheet'),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  key: const Key('plan-title'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message:
                    'One plan for the whole day, Work and Personal together. '
                    'Adding or taking off a task changes the day’s list at '
                    'once; the intention is saved with Save plan.',
                child: Icon(
                  Icons.info_outline_rounded,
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
                // Room for the first field's floating label, and for the
                // scrollbar beside the rows.
                padding: const EdgeInsets.only(
                  top: Insets.sm,
                  right: Insets.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('plan-intention'),
                      controller: _intention,
                      focusNode: _intentionFocus,
                      autofocus: true,
                      // Wraps instead of scrolling sideways, so the start of
                      // the intention is always in view.
                      minLines: 1,
                      maxLines: 3,
                      keyboardType: TextInputType.text,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      maxLength: PlanningRepository.maxIntention,
                      maxLengthEnforcement: MaxLengthEnforcement.none,
                      buildCounter: nearLimitCounter(
                        PlanningRepository.maxIntention,
                      ),
                      // One line on the page: a pasted line break becomes
                      // a space.
                      inputFormatters: [
                        FilteringTextInputFormatter.deny(
                          RegExp(r'[\r\n]+'),
                          replacementString: ' ',
                        ),
                      ],
                      onSubmitted: (_) => _save(),
                      onChanged: (_) => setState(() {
                        if (_problem != null) {
                          _problem = PlanningRepository.intentionProblem(
                            _intention.text,
                          );
                        }
                      }),
                      style: context.text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Intention',
                        hintText: 'What would make today a good day?',
                      ),
                    ),
                    if (_problem != null) ...[
                      const SizedBox(height: Insets.sm),
                      PlannerProblem(
                        key: const Key('plan-problem'),
                        message: _problem!,
                      ),
                    ],
                    const SizedBox(height: Insets.lg),
                    offer.when(
                      skipLoadingOnReload: true,
                      loading: () =>
                          const SizedBox(height: 160, child: LoadingState()),
                      error: (e, _) => ErrorState(
                        error: e,
                        what: "Couldn't load the day's list and suggestions.",
                        onRetry: () {
                          ref.invalidate(myDayTasksForProvider(_listKey));
                          ref.invalidate(myDaySuggestionsForProvider(_listKey));
                        },
                      ),
                      data: (o) => _lists(context, o, past),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('plan-cancel'),
              onPressed: _leave,
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Save (Ctrl+Enter)',
              child: FilledButton(
                key: const Key('plan-save'),
                onPressed: _saving ? null : _save,
                child: const Text('Save plan'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lists(BuildContext context, PlanOffer o, String? past) {
    final pickedIds = {for (final t in o.picked) t.id};
    // Put back elsewhere (or re-added): no longer "taken off".
    final takenOff = [
      for (final t in _takenOff)
        if (!pickedIds.contains(t.id)) t,
    ];
    final takenIds = {for (final t in takenOff) t.id};
    final suggested = [
      for (final s in o.suggestions)
        if (!takenIds.contains(s.task.id)) s,
    ];
    _applyRefocus(suggested);
    _applyFollow(pickedIds);
    final minutes = o.minutesPlanned;
    final side = widget.environment;
    final listName = past == null ? 'On today’s list' : 'On the list for $past';
    // A day that has passed is for looking back: its list stays as it was.
    const passed = 'This day has passed';
    final open = past == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlannerSectionTitle(
          key: const Key('plan-picked-title'),
          // With Work or Personal showing, say which side's tasks these are.
          title: side == null ? listName : '$listName · ${side.label}',
          icon: Icons.wb_sunny_rounded,
          count: o.picked.length,
          trailing: minutes == null
              ? null
              : Tooltip(
                  message: 'Added up from the estimates of these tasks',
                  child: Text(
                    '≈ ${formatMinutes(minutes)} planned',
                    key: const Key('plan-minutes'),
                    style: context.text.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: Insets.sm),
        if (o.picked.isEmpty && takenOff.isEmpty)
          const EmptyState(
            key: Key('plan-picked-empty'),
            compact: true,
            icon: Icons.wb_sunny_outlined,
            title: 'Nothing on the list yet',
            message:
                'Add from the suggestions below, or close this and add '
                'a task on My Day.',
          ),
        for (final t in o.picked)
          _PlanRow(
            key: ValueKey('plan-picked-${t.id}'),
            task: t,
            button: IconButton(
              key: ValueKey('plan-remove-${t.id}'),
              focusNode: _nodeFor(t.id),
              tooltip: open ? 'Take off the list' : passed,
              onPressed: open ? () => _takeOff(t) : null,
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
          ),
        for (final t in takenOff)
          _TakenOffRow(
            key: ValueKey('plan-taken-off-${t.id}'),
            task: t,
            button: IconButton(
              key: ValueKey('plan-put-back-${t.id}'),
              focusNode: _nodeFor(t.id),
              tooltip: open ? 'Put back on the list' : passed,
              onPressed: open ? () => _putBack(t) : null,
              icon: const Icon(Icons.undo_rounded),
            ),
          ),
        const SizedBox(height: Insets.lg),
        PlannerSectionTitle(
          title: [
            past == null ? 'Suggested for today' : 'Suggested for $past',
            ?side?.label,
          ].join(' · '),
          icon: Icons.lightbulb_outline_rounded,
          info:
              'Overdue, due that day, picked on an earlier day and not '
              'finished, or high priority, and not on the list yet.',
        ),
        const SizedBox(height: Insets.sm),
        if (suggested.isEmpty)
          const EmptyState(
            key: Key('plan-suggestions-empty'),
            compact: true,
            icon: Icons.check_circle_outline_rounded,
            title: 'Nothing pressing to suggest',
          ),
        for (final (i, s) in suggested.indexed)
          _PlanRow(
            key: ValueKey('plan-suggestion-${s.task.id}'),
            task: s.task,
            reason: s.reason,
            button: IconButton(
              key: ValueKey('plan-add-${s.task.id}'),
              focusNode: _nodeFor(s.task.id),
              tooltip: open ? 'Add to the list' : passed,
              onPressed: open ? () => _add(s.task, i) : null,
              icon: Icon(
                Icons.add_circle_outline_rounded,
                color: context.glass.accent,
              ),
            ),
          ),
      ],
    );
  }
}

/// A task taken off from this sheet, with "Put back". Gone as soon as the
/// task is completed or deleted elsewhere: it can't go back on the list.
class _TakenOffRow extends ConsumerWidget {
  const _TakenOffRow({super.key, required this.task, required this.button});
  final Task task;
  final Widget button;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(plannerTaskProvider(task.id));
    if (now.hasValue && !canPutBack(now.value)) return const SizedBox.shrink();
    return _PlanRow(task: now.value ?? task, takenOff: true, button: button);
  }
}

/// One task in the plan sheet: priority, title, why it's suggested, and
/// its add / take off / put back button.
class _PlanRow extends ConsumerWidget {
  const _PlanRow({
    super.key,
    required this.task,
    required this.button,
    this.reason,
    this.takenOff = false,
  });

  final Task task;
  final Widget button;
  final SuggestionReason? reason;
  final bool takenOff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final due = task.dueAt;
    final reason = this.reason;
    return Padding(
      padding: const EdgeInsets.only(bottom: Insets.xs),
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(Insets.md, 2, 2, 2),
        child: Row(
          children: [
            PriorityDot(priority: task.priority),
            const SizedBox(width: Insets.sm),
            Expanded(
              child: Tooltip(
                message: task.title,
                child: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: takenOff ? g.textSecondary : null,
                    decoration: takenOff ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
            ),
            if (takenOff) ...[
              const SizedBox(width: Insets.sm),
              const Pill(label: 'Taken off'),
            ] else if (due != null) ...[
              const SizedBox(width: Insets.sm),
              Text(
                formats.due(due, hasTime: task.hasDueTime),
                style: context.text.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (reason != null) ...[
              const SizedBox(width: Insets.sm),
              Pill(
                label: reason.label,
                color: reason == SuggestionReason.overdue
                    ? AppPalette.danger
                    : null,
              ),
            ],
            const SizedBox(width: Insets.xs),
            button,
          ],
        ),
      ),
    );
  }
}
