import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../planner/presentation/day_plan_bar.dart';
import '../../tasks/application/task_actions.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../../tasks/presentation/tasks_screen.dart';
import '../../tasks/presentation/widgets/bulk_bar.dart';
import '../../tasks/presentation/widgets/task_row.dart';
import '../application/my_day.dart';
import '../application/suggestions.dart';

/// Today's short list: the tasks picked for today (☀ "Add to My Day" on any
/// task, or added here). Each day starts empty; nothing has to be cleared.
class MyDayScreen extends ConsumerStatefulWidget {
  const MyDayScreen({super.key});

  @override
  ConsumerState<MyDayScreen> createState() => _MyDayScreenState();
}

class _MyDayScreenState extends ConsumerState<MyDayScreen>
    with TaskDetailsHost {
  final _addFocus = FocusNode(debugLabel: 'add to my day');

  late final MultiSelection _selection;

  @override
  void initState() {
    super.initState();
    initTaskDetails();
    // A selection belongs to the screen it was made on: one made in Tasks
    // doesn't carry over (and Tasks clears ours when it opens).
    _selection = ref.read(multiSelectionProvider.notifier);
    scheduleMicrotask(_selection.clear);
  }

  @override
  void dispose() {
    _addFocus.dispose();
    disposeTaskDetails();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    ref.listen(environmentFilterProvider, (_, _) => _selection.clear());
    final today = ref.watch(todayProvider);
    final formats = ref.watch(dateFormatsProvider);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _addFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.escape): _selection.clear,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'My Day',
              info:
                  'Your list for today. Add tasks here (Ctrl+N), or right-'
                  'click any task and choose Add to My Day. Each day starts '
                  'with an empty list; unfinished tasks stay in Tasks. Plan '
                  'today and Review day are for the whole day: Work and '
                  'Personal share one plan and one review.',
              actions: [
                Pill(
                  key: const Key('my-day-date'),
                  icon: Icons.wb_sunny_rounded,
                  label: formats.longDate(today),
                  // In the page header, straight on the page.
                  onCard: false,
                ),
              ],
            ),
            const DayPlanBar(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Insets.xxl),
              child: AddTaskBar(focusNode: _addFocus, myDay: true),
            ),
            const SizedBox(height: Insets.md),
            const _Progress(),
            const Expanded(child: _MyDayList()),
          ],
        ),
      ),
    );
  }
}

class _MyDayList extends ConsumerWidget {
  const _MyDayList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(myDayTasksProvider);
    return tasks.when(
      // Switching Work/Personal reloads: keep the list, don't flash.
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        error: e,
        what: "Couldn't load today's list.",
        onRetry: () => ref.invalidate(myDayTasksProvider),
      ),
      data: (list) {
        final suggestionsAsync = ref.watch(myDaySuggestionsProvider);
        // Don't flash "nothing planned" while suggestions are still coming.
        if (list.isEmpty &&
            suggestionsAsync.isLoading &&
            !suggestionsAsync.hasValue) {
          return const LoadingState();
        }
        final suggestions = suggestionsAsync.value ?? const [];
        if (list.isEmpty && suggestions.isEmpty) {
          return const EmptyState(
            key: Key('my-day-empty'),
            icon: Icons.wb_sunny_outlined,
            title: 'Nothing planned for today yet',
            message:
                'Add a task above, or right-click a task in Tasks and choose '
                'Add to My Day.',
          );
        }
        final tags = ref.watch(taskTagsProvider).value ?? const {};
        final progress = ref.watch(subtaskProgressProvider).value ?? const {};
        final projects = ref.watch(projectsByIdProvider).value ?? const {};
        final selected = ref.watch(selectedTaskProvider);
        final now = ref.watch(nowProvider);
        final showEnv =
            ref.watch(environmentFilterProvider).environment == null;
        final multi = ref.watch(multiSelectionProvider);
        final picked = [
          for (final t in list)
            if (multi.contains(t.id)) t,
        ];
        final order = [for (final t in list) t.id];
        final rows = ListView(
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl,
          ),
          children: [
            if (list.isEmpty)
              const EmptyState(
                key: Key('my-day-empty'),
                compact: true,
                icon: Icons.wb_sunny_outlined,
                title: 'Nothing planned for today yet',
                message: 'Pick from the suggestions below, or add a task.',
              ),
            for (final t in list) ...[
              TaskRow(
                key: ValueKey(t.id),
                task: t,
                group: groupFor(t, now),
                tags: tags[t.id] ?? const [],
                progress: progress[t.id],
                project: t.projectId == null ? null : projects[t.projectId],
                selected: t.id == selected,
                showEnvironment: showEnv,
                order: order,
              ),
              const SizedBox(height: Insets.sm),
            ],
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: Insets.lg),
              _Suggestions(suggestions: suggestions),
            ],
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (picked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Insets.xxl,
                  0,
                  Insets.xxl,
                  Insets.sm,
                ),
                child: BulkBar(tasks: picked),
              ),
            Expanded(child: rows),
          ],
        );
      },
    );
  }
}

/// "Suggested for today": what's pressing and not on the list yet, each
/// one click away.
class _Suggestions extends ConsumerWidget {
  const _Suggestions({required this.suggestions});
  final List<MyDaySuggestion> suggestions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final actions = TaskActions.of(context);
    return Column(
      key: const Key('my-day-suggestions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 18, color: g.accent),
            const SizedBox(width: Insets.sm),
            Text(
              'Suggested for today',
              style: context.text.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: Insets.sm),
            Tooltip(
              message:
                  'Overdue, due today, picked on an earlier day and not '
                  'finished, or high priority, and not on today’s list yet.',
              child: Icon(
                Icons.info_outline_rounded,
                size: 16,
                color: g.textSecondary,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              key: const Key('my-day-add-all'),
              onPressed: () =>
                  actions.addAllToMyDay([for (final s in suggestions) s.task]),
              icon: const Icon(Icons.playlist_add_rounded, size: 18),
              label: Text('Add these (${suggestions.length})'),
            ),
          ],
        ),
        const SizedBox(height: Insets.sm),
        for (final s in suggestions) ...[
          _SuggestionRow(suggestion: s),
          const SizedBox(height: Insets.xs),
        ],
      ],
    );
  }
}

class _SuggestionRow extends ConsumerWidget {
  const _SuggestionRow({required this.suggestion});
  final MyDaySuggestion suggestion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final t = suggestion.task;
    final reason = suggestion.reason;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final due = t.dueAt;
    return GlassCard(
      key: ValueKey('suggestion-${t.id}'),
      padding: const EdgeInsets.symmetric(
        horizontal: Insets.md,
        vertical: Insets.sm,
      ),
      selected: ref.watch(selectedTaskProvider) == t.id,
      onTap: () => ref.read(selectedTaskProvider.notifier).select(t.id),
      child: Row(
        children: [
          PriorityDot(priority: t.priority),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: Text(
              t.title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (due != null) ...[
            const SizedBox(width: Insets.sm),
            Text(
              formats.due(due, hasTime: t.hasDueTime, now: today),
              style: context.text.bodySmall?.copyWith(color: g.textSecondary),
            ),
          ],
          const SizedBox(width: Insets.sm),
          Pill(
            label: reason.label,
            color: reason == SuggestionReason.overdue
                ? AppPalette.danger
                : null,
          ),
          const SizedBox(width: Insets.xs),
          IconButton(
            key: ValueKey('suggestion-add-${t.id}'),
            tooltip: 'Add to My Day',
            onPressed: () => TaskActions.of(context).toggleMyDay(t),
            icon: Icon(Icons.add_circle_outline_rounded, color: g.accent),
          ),
        ],
      ),
    );
  }
}

/// "3 of 7 done" with a bar, and the estimated time left; nothing until
/// something is on today's list.
class _Progress extends ConsumerWidget {
  const _Progress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(myDayProgressProvider);
    // Slides in/out instead of pushing the list down in one jump.
    return AnimatedSize(
      duration: context.motion(Motion.medium),
      curve: Motion.curve,
      alignment: Alignment.topCenter,
      child: p == null || p.total == 0
          ? const SizedBox(width: double.infinity)
          : _ProgressRow(p: p),
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.p});
  final MyDayProgress p;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final allDone = p.done == p.total;
    final left = p.minutesLeft;
    final spoken = allDone
        ? 'Today: all done'
        : 'Today: ${p.done} of ${p.total} done'
              '${left == null ? '' : ', about ${formatMinutes(left)} left'}';
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: Padding(
        key: const Key('my-day-progress'),
        padding: const EdgeInsets.fromLTRB(
          Insets.xxl,
          0,
          Insets.xxl,
          Insets.md,
        ),
        child: Row(
          children: [
            Icon(
              allDone
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_checked_rounded,
              size: 18,
              color: allDone ? AppPalette.success : g.accent,
            ),
            const SizedBox(width: Insets.sm),
            Text(
              allDone ? 'All done for today' : '${p.done} of ${p.total} done',
              key: const Key('my-day-progress-label'),
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: Insets.md),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.sm),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: p.done / p.total),
                  duration: context.motion(Motion.medium),
                  curve: Motion.curve,
                  builder: (_, v, _) => LinearProgressIndicator(
                    value: v,
                    minHeight: 6,
                    backgroundColor: g.surfaceStrong,
                    color: allDone ? AppPalette.success : g.accent,
                  ),
                ),
              ),
            ),
            if (left != null && !allDone) ...[
              const SizedBox(width: Insets.md),
              Tooltip(
                message: 'Added up from the estimates of the unfinished tasks',
                child: Text(
                  '≈ ${formatMinutes(left)} left',
                  key: const Key('my-day-time-left'),
                  style: context.text.bodySmall?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w700,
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
