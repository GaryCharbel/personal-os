import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../../tasks/presentation/tasks_screen.dart';
import '../../tasks/presentation/widgets/bulk_bar.dart';
import '../../tasks/presentation/widgets/task_row.dart';
import '../application/my_day.dart';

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
                  'with an empty list; unfinished tasks stay in Tasks.',
              actions: [
                Pill(
                  key: const Key('my-day-date'),
                  icon: Icons.wb_sunny_rounded,
                  label: formats.longDate(today),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Insets.xxl),
              child: AddTaskBar(focusNode: _addFocus, myDay: true),
            ),
            const SizedBox(height: Insets.md),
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
        if (list.isEmpty) {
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
        final rows = ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl,
          ),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: Insets.sm),
          itemBuilder: (context, i) {
            final t = list[i];
            return TaskRow(
              key: ValueKey(t.id),
              task: t,
              group: groupFor(t, now),
              tags: tags[t.id] ?? const [],
              progress: progress[t.id],
              project: t.projectId == null ? null : projects[t.projectId],
              selected: t.id == selected,
              showEnvironment: showEnv,
              order: order,
            );
          },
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
