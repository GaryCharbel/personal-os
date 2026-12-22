import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/planning_repository.dart';
import '../../my_day/application/my_day.dart';
import '../../my_day/application/suggestions.dart';
import '../application/planner.dart';
import '../application/planner_actions.dart';
import 'planner_widgets.dart';

/// Opens "Plan today" for today's date: the intention, and today's list
/// with My Day's suggestions to add or take off.
Future<void> showPlanDaySheet(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = container.read(dailyReviewProvider).value;
  return showDialog<void>(
    context: context,
    // A click outside doesn't throw away what was typed.
    barrierDismissible: false,
    builder: (_) => PlanDaySheet(
      day: dayKey(container.read(todayProvider)),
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
    required this.initialIntention,
    required this.editing,
    required this.actions,
  });

  /// The `yyyy-MM-dd` day being planned (the day it was opened on).
  final String day;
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
  final _buttons = <String, FocusNode>{};

  /// Tasks taken off today's list from this sheet: they stay in place with
  /// "Put back" until it closes.
  final _takenOff = <Task>[];

  /// Where the keyboard goes once a just-added suggestion has left the
  /// suggestions: the one that took its place.
  ({String id, int index})? _refocus;

  /// A row taken off or put back: its button keeps the keyboard.
  ({String id, bool picked})? _follow;

  String? _problem;
  bool _saving = false;

  bool get _dirty => _intention.text.trim() != widget.initialIntention.trim();

  @override
  void dispose() {
    _intention.dispose();
    _intentionFocus.dispose();
    for (final f in _buttons.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _nodeFor(String id) =>
      _buttons.putIfAbsent(id, () => FocusNode(debugLabel: 'plan $id'));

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
      saved = await widget.actions.savePlan(widget.day, _intention.text);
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
        !await confirmDiscard(
          context,
          key: const Key('plan-discard'),
          title: widget.editing
              ? 'Discard your changes?'
              : 'Discard this plan?',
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
    await widget.actions.setOnMyDay(t, widget.day, on: false);
  }

  Future<void> _putBack(Task t) async {
    // (it stays listed as taken off until today's list has it again)
    setState(() => _follow = (id: t.id, picked: true));
    await widget.actions.setOnMyDay(t, widget.day, on: true);
  }

  Future<void> _add(Task t, int index) async {
    _refocus = (id: t.id, index: index);
    await widget.actions.setOnMyDay(t, widget.day, on: true);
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

  @override
  Widget build(BuildContext context) {
    final offer = ref.watch(planOfferProvider);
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
                child: Text(widget.editing ? 'Edit plan' : 'Plan today'),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message:
                    'One plan for the whole day, Work and Personal together. '
                    'Adding or taking off a task changes today’s list at '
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
            child: SingleChildScrollView(
              // Room for the first field's floating label.
              padding: const EdgeInsets.only(top: Insets.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('plan-intention'),
                    controller: _intention,
                    focusNode: _intentionFocus,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    textCapitalization: TextCapitalization.sentences,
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
                      what: "Couldn't load today's list and suggestions.",
                      onRetry: () {
                        ref.invalidate(myDayTasksProvider);
                        ref.invalidate(myDaySuggestionsProvider);
                      },
                    ),
                    data: (o) => _lists(context, o),
                  ),
                ],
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

  Widget _lists(BuildContext context, PlanOffer o) {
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlannerSectionTitle(
          key: const Key('plan-picked-title'),
          title: 'On today’s list',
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
            title: 'Nothing on today’s list yet',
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
              tooltip: 'Take off today’s list',
              onPressed: () => _takeOff(t),
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
          ),
        for (final t in takenOff)
          _PlanRow(
            key: ValueKey('plan-taken-off-${t.id}'),
            task: t,
            takenOff: true,
            button: IconButton(
              key: ValueKey('plan-put-back-${t.id}'),
              focusNode: _nodeFor(t.id),
              tooltip: 'Put back on today’s list',
              onPressed: () => _putBack(t),
              icon: const Icon(Icons.undo_rounded),
            ),
          ),
        const SizedBox(height: Insets.lg),
        const PlannerSectionTitle(
          title: 'Suggested for today',
          icon: Icons.lightbulb_outline_rounded,
          info:
              'Overdue, due today, picked on an earlier day and not '
              'finished, or high priority, and not on today’s list yet.',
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
              tooltip: 'Add to today’s list',
              onPressed: () => _add(s.task, i),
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
