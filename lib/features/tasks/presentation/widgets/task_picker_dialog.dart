import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/common.dart';
import '../../../../data/db/app_database.dart';
import '../../../../data/repositories/task_repository.dart';

/// Picks an open task in [environment] (searchable), leaving out [exclude].
/// Returns the task, or null when cancelled. Shared by the task details
/// (dependencies) and the event editor (linked task).
class TaskPickerDialog extends ConsumerStatefulWidget {
  const TaskPickerDialog({
    super.key,
    required this.environment,
    required this.exclude,
    this.title = 'Blocked by which task?',
  });
  final LifeEnvironment environment;
  final Set<String> exclude;

  /// What the pick is for (a dependency by default).
  final String title;

  @override
  ConsumerState<TaskPickerDialog> createState() => _TaskPickerDialogState();
}

class _TaskPickerDialogState extends ConsumerState<TaskPickerDialog> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final query = TaskQuery(
      environment: widget.environment,
      statuses: TaskStatus.values.where((s) => s.isOpen).toSet(),
      search: _search.trim().isEmpty ? null : _search.trim(),
      sort: TaskSort.deadline,
      limit: 60,
    );
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          children: [
            TextField(
              key: const Key('dependency-search'),
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Search tasks',
                prefixIcon: Icon(Icons.search_rounded, size: 18),
              ),
              onChanged: (v) => setState(() => _search = v),
            ),
            const SizedBox(height: Insets.sm),
            Expanded(
              child: StreamBuilder<List<Task>>(
                stream: ref.watch(taskRepositoryProvider).watch(query),
                builder: (context, snap) {
                  final tasks = [
                    for (final t in snap.data ?? const <Task>[])
                      if (!widget.exclude.contains(t.id)) t,
                  ];
                  if (snap.hasError) {
                    return Text(
                      "Tasks couldn't be loaded (${snap.error}). Close and "
                      'try again.',
                    );
                  }
                  if (!snap.hasData) return const LoadingState();
                  if (tasks.isEmpty) {
                    return const EmptyState(
                      compact: true,
                      icon: Icons.search_off_rounded,
                      title: 'No matching open tasks',
                      message:
                          'Only unfinished tasks in the same environment can '
                          'block this one.',
                    );
                  }
                  return ListView(
                    children: [
                      for (final t in tasks)
                        ListTile(
                          dense: true,
                          leading: PriorityDot(priority: t.priority),
                          title: Text(
                            t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.of(context).pop(t),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
