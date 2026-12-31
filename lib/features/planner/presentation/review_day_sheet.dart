import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/planning_repository.dart';
import '../application/planner.dart';
import '../application/planner_actions.dart';
import 'planner_widgets.dart';

/// Opens "Review day" for today: what got done and what didn't, wins,
/// blockers, a rating, and carrying the unfinished to tomorrow.
Future<void> showReviewDaySheet(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = container.read(dailyReviewProvider).value;
  // A plain toast behind the sheet has said its piece; one with Undo
  // stays, so it can still be used once the sheet closes.
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  return showAppDialog<void>(
    context: context,
    // A click outside doesn't throw away what was typed.
    barrierDismissible: false,
    builder: (_) => ReviewDaySheet(
      today: container.read(todayProvider),
      saved: saved,
      actions: PlannerActions.of(context),
    ),
  );
}

class ReviewDaySheet extends ConsumerStatefulWidget {
  const ReviewDaySheet({
    super.key,
    required this.today,
    required this.saved,
    required this.actions,
  });

  /// The day being reviewed: the day it was opened on, even after
  /// midnight.
  final DateTime today;

  /// The day's row as it was when opened; null when nothing is saved.
  final DailyReview? saved;
  final PlannerActions actions;

  @override
  ConsumerState<ReviewDaySheet> createState() => _ReviewDaySheetState();
}

class _ReviewDaySheetState extends ConsumerState<ReviewDaySheet> {
  late final _wins = TextEditingController(text: widget.saved?.wins ?? '');
  late final _blockers = TextEditingController(
    text: widget.saved?.blockers ?? '',
  );
  final _winsFocus = FocusNode(debugLabel: 'review wins');
  final _blockersFocus = FocusNode(debugLabel: 'review blockers');
  final _scroll = ScrollController();
  late final String _dayKey = dayKey(widget.today);
  late int? _rating = widget.saved?.rating;

  /// Carry the unfinished tasks to tomorrow when saving: off until chosen.
  bool _carry = false;
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.saved?.reviewedAt != null;

  /// Whether closing now would lose something typed or chosen.
  bool get _dirty =>
      _wins.text.trim() != (widget.saved?.wins ?? '').trim() ||
      _blockers.text.trim() != (widget.saved?.blockers ?? '').trim() ||
      _rating != widget.saved?.rating ||
      _carry;

  @override
  void dispose() {
    _wins.dispose();
    _blockers.dispose();
    _winsFocus.dispose();
    _blockersFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? get _currentProblem =>
      PlanningRepository.noteProblem('Wins', _wins.text) ??
      PlanningRepository.noteProblem('Blockers', _blockers.text);

  Future<void> _save() async {
    if (_saving) return;
    final problem = _currentProblem;
    if (problem != null) {
      setState(() => _problem = problem);
      // The keyboard goes to the field to shorten.
      (PlanningRepository.noteProblem('Wins', _wins.text) != null
              ? _winsFocus
              : _blockersFocus)
          .requestFocus();
      return;
    }
    final tasks =
        ref.read(dayReviewTasksProvider(_dayKey)).value ?? const <Task>[];
    final carry = _carry ? carryOver(tasks, widget.today) : null;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.saveReview(
        _dayKey,
        dayLabel: _pastDayLabel(),
        wins: _wins.text,
        blockers: _blockers.text,
        rating: _rating,
        carry: carry,
        carryTo: carry == null ? null : _dayName(carry.day),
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

  /// Closes without saving; asks first when something would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty &&
        !await confirmPlannerDiscard(
          context,
          key: const Key('review-discard'),
          title: _editing ? 'Discard your changes?' : 'Discard this review?',
        )) {
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// The day's name once it is no longer today (the sheet was left open
  /// past midnight); null while it is today. (Reads: build watches the
  /// clock and the date format, so the sheet follows them.)
  String? _pastDayLabel() {
    if (dayKey(ref.read(todayProvider)) == _dayKey) return null;
    return ref.read(dateFormatsProvider).longDate(widget.today);
  }

  /// Names the day the unfinished go to ([key]), from where the clock is
  /// now: "today" (the sheet was left open past midnight), "tomorrow", or
  /// its date.
  String _dayName(String key) {
    final now = ref.read(todayProvider);
    if (key == dayKey(now)) return 'today';
    if (key == dayKey(DateTime(now.year, now.month, now.day + 1))) {
      return 'tomorrow';
    }
    return ref.read(dateFormatsProvider).longDate(parseDayKey(key));
  }

  void _typed() => setState(() {
    if (_problem != null) _problem = _currentProblem;
  });

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(dayReviewTasksProvider(_dayKey));
    // The title (and where the unfinished go) follow the clock.
    ref.watch(todayProvider);
    ref.watch(dateFormatsProvider);
    final past = _pastDayLabel();
    return PopScope(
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
          key: const Key('review-sheet'),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  past == null ? 'Review day' : 'Review $past',
                  key: const Key('review-title'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message:
                    'One review for the whole day, Work and Personal '
                    'together. Done and not done are the day’s My Day tasks.',
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: context.glass.textSecondary,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 680,
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                // Room for the first field's floating label, and for the
                // scrollbar beside the fields.
                padding: const EdgeInsets.only(
                  top: Insets.sm,
                  right: Insets.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    tasks.when(
                      skipLoadingOnReload: true,
                      loading: () =>
                          const SizedBox(height: 120, child: LoadingState()),
                      error: (e, _) => ErrorState(
                        error: e,
                        what: "Couldn't load the day's list.",
                        onRetry: () =>
                            ref.invalidate(dayReviewTasksProvider(_dayKey)),
                      ),
                      data: _split,
                    ),
                    const SizedBox(height: Insets.lg),
                    TextField(
                      key: const Key('review-wins'),
                      controller: _wins,
                      focusNode: _winsFocus,
                      autofocus: true,
                      maxLength: PlanningRepository.maxNote,
                      maxLengthEnforcement: MaxLengthEnforcement.none,
                      buildCounter: nearLimitCounter(
                        PlanningRepository.maxNote,
                      ),
                      minLines: 2,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => _typed(),
                      decoration: const InputDecoration(
                        labelText: 'Wins',
                        hintText: 'What went well?',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: Insets.md),
                    TextField(
                      key: const Key('review-blockers'),
                      controller: _blockers,
                      focusNode: _blockersFocus,
                      maxLength: PlanningRepository.maxNote,
                      maxLengthEnforcement: MaxLengthEnforcement.none,
                      buildCounter: nearLimitCounter(
                        PlanningRepository.maxNote,
                      ),
                      minLines: 2,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => _typed(),
                      decoration: const InputDecoration(
                        labelText: 'Blockers',
                        hintText: 'What got in the way?',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: Insets.lg),
                    _RatingRow(
                      rating: _rating,
                      onChanged: (r) =>
                          setState(() => _rating = _rating == r ? null : r),
                    ),
                    if (_problem != null) ...[
                      const SizedBox(height: Insets.md),
                      PlannerProblem(
                        key: const Key('review-problem'),
                        message: _problem!,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('review-cancel'),
              onPressed: _leave,
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Save (Ctrl+Enter)',
              child: FilledButton(
                key: const Key('review-save'),
                onPressed: _saving ? null : _save,
                child: const Text('Save review'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Done next to not done, and the choice to carry the unfinished.
  Widget _split(List<Task> list) {
    final split = reviewSplit(list);
    if (split.done.isEmpty && split.notDone.isEmpty) {
      return const EmptyState(
        key: Key('review-empty'),
        compact: true,
        icon: Icons.wb_sunny_outlined,
        title: 'Nothing was on the day’s list',
      );
    }
    final carry = carryOver(list, widget.today);
    final n = carry.tasks.length;
    final to = _dayName(carry.day);
    // The review covers both sides: say so when only one is showing.
    final filtered = ref.watch(environmentFilterProvider).environment != null;
    final label =
        'Carry $n unfinished to $to${filtered ? ' (Work and Personal)' : ''}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _TaskColumn(
                key: const Key('review-done'),
                title: 'Done',
                icon: Icons.check_circle_rounded,
                color: AppPalette.success,
                tasks: split.done,
                empty: 'Nothing finished yet',
              ),
            ),
            const SizedBox(width: Insets.lg),
            Expanded(
              child: _TaskColumn(
                key: const Key('review-not-done'),
                title: 'Not done',
                icon: Icons.radio_button_unchecked_rounded,
                tasks: split.notDone,
                empty: 'Everything on the list is done',
              ),
            ),
          ],
        ),
        if (n > 0) ...[
          const SizedBox(height: Insets.md),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedChoice(
              key: const Key('review-carry'),
              selected: _carry,
              onChanged: () => setState(() => _carry = !_carry),
              semanticLabel: label,
              tooltip:
                  'When you save, the unfinished tasks on the day’s list, '
                  'Work and Personal, move to the next day’s My Day list. '
                  'You can undo right after.',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _carry
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 20,
                    color: _carry ? context.glass.accent : null,
                  ),
                  const SizedBox(width: Insets.sm),
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// One side of the split: a bold title with its count, then the tasks.
class _TaskColumn extends StatelessWidget {
  const _TaskColumn({
    super.key,
    required this.title,
    required this.icon,
    required this.tasks,
    required this.empty,
    this.color,
  });

  final String title;
  final IconData icon;
  final List<Task> tasks;
  final String empty;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlannerSectionTitle(
          title: title,
          icon: icon,
          color: color ?? g.textSecondary,
          count: tasks.length,
        ),
        const SizedBox(height: Insets.sm),
        if (tasks.isEmpty)
          Text(
            empty,
            style: context.text.bodyMedium?.copyWith(
              color: g.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        for (final t in tasks)
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.xs),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color ?? g.textSecondary),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: Tooltip(
                    message: t.title,
                    child: Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// "How was the day?": 1 to 5, each a keyboard-reachable choice with its
/// number and, under it, its word (Rough … Great), so the scale reads
/// without hovering; choosing the same one again clears it.
class _RatingRow extends StatelessWidget {
  const _RatingRow({required this.rating, required this.onChanged});
  final int? rating;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final r = rating;
    final g = context.glass;
    return Wrap(
      key: const Key('review-rating'),
      spacing: Insets.sm,
      runSpacing: Insets.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'How was the day?',
          style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        for (var i = 1; i <= 5; i++)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedChoice(
                key: ValueKey('review-rating-$i'),
                selected: r == i,
                onChanged: () => onChanged(i),
                tooltip: r == i
                    ? 'Clear the rating'
                    : '$i of 5: ${ratingLabel(i)}',
                semanticLabel: '$i of 5, ${ratingLabel(i)}',
                padding: const EdgeInsets.symmetric(
                  horizontal: Insets.md,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (r == i) ...[
                      Icon(Icons.check_rounded, size: 16, color: g.textPrimary),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      '$i',
                      style: TextStyle(
                        fontWeight: r == i ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              ExcludeSemantics(
                child: Text(
                  ratingLabel(i),
                  style: context.text.labelSmall?.copyWith(
                    color: r == i ? g.textPrimary : g.textSecondary,
                    fontWeight: r == i ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        Text(
          r == null ? 'Not rated' : '${ratingLabel(r)} ($r of 5)',
          key: const Key('review-rating-label'),
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}
