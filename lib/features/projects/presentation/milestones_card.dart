import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_row.dart';
import '../../../data/db/app_database.dart';
import '../application/milestones.dart';

/// A project's milestones on its dashboard: the ones to reach first, then
/// the reached ones. Tick one when it's reached; click it to change it.
class MilestonesCard extends ConsumerWidget {
  const MilestonesCard({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final milestones = ref.watch(projectMilestonesProvider(projectId));
    return SectionCard(
      key: const Key('project-milestones'),
      title: 'Milestones',
      info:
          'The points the project has to reach, soonest first. Tick one '
          'when it’s reached; click it to change its name or date.',
      trailing: Tooltip(
        message: 'Add a milestone',
        child: TextButton.icon(
          key: const Key('milestone-add'),
          onPressed: () => showMilestoneEditor(context, projectId: projectId),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add'),
        ),
      ),
      child: milestones.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load this project's milestones.",
          onRetry: () => ref.invalidate(projectMilestonesProvider(projectId)),
        ),
        data: (all) => all.isEmpty
            ? const EmptyState(
                key: Key('project-milestones-empty'),
                compact: true,
                icon: Icons.flag_outlined,
                title: 'No milestones yet',
                message: 'Add the points this project has to reach.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final m in milestonesInOrder(all))
                    _MilestoneRow(milestone: m),
                ],
              ),
      ),
    );
  }
}

class _MilestoneRow extends ConsumerWidget {
  const _MilestoneRow({required this.milestone});

  final Milestone milestone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final m = milestone;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final reached = m.completedAt != null;
    final late = isMilestoneLate(m, today);
    String day(DateTime d) {
      final word = formats.relativeDay(d, now: today);
      return const {'Today', 'Tomorrow', 'Yesterday'}.contains(word)
          ? word.toLowerCase()
          : word;
    }

    final when = reached
        ? 'Reached ${day(m.completedAt!)}'
        : m.dueDate == null
        ? 'No date'
        : '${late ? 'Was due' : 'Due'} ${day(m.dueDate!)}';
    return Padding(
      key: ValueKey('milestone-${m.id}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Tooltip(
            message: reached ? 'Not reached after all' : 'Mark it reached',
            child: AnimatedCheck(
              key: ValueKey('milestone-check-${m.id}'),
              checked: reached,
              focusable: true,
              semanticLabel: reached
                  ? '${m.title}: reached'
                  : '${m.title}: mark reached',
              onChanged: (v) =>
                  MilestoneActions.of(context).setReached(m, reached: v),
            ),
          ),
          const SizedBox(width: Insets.md),
          Expanded(
            child: Semantics(
              button: true,
              child: InkWell(
                key: ValueKey('milestone-edit-${m.id}'),
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () => showMilestoneEditor(
                  context,
                  projectId: m.projectId,
                  milestone: m,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Insets.xs,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: reached ? g.textSecondary : g.textPrimary,
                            decoration: reached
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: Insets.md),
                      // Its own width, up to a limit (a Flexible here
                      // would take half the row from the title).
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          when,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: late
                                ? AppPalette.warningText(isDark: g.isDark)
                                : g.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: ValueKey('milestone-delete-${m.id}'),
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            onPressed: () => MilestoneActions.of(context).delete(m),
          ),
        ],
      ),
    );
  }
}

/// Opens the editor for a new milestone on [projectId], or to change
/// [milestone].
Future<void> showMilestoneEditor(
  BuildContext context, {
  required String projectId,
  Milestone? milestone,
}) {
  // The actions report through the app's messenger, which outlives the
  // dialog.
  final actions = MilestoneActions.of(context);
  return showAppDialog<void>(
    context: context,
    builder: (_) => _MilestoneEditor(
      projectId: projectId,
      milestone: milestone,
      actions: actions,
    ),
  );
}

class _MilestoneEditor extends StatefulWidget {
  const _MilestoneEditor({
    required this.projectId,
    required this.actions,
    this.milestone,
  });

  final String projectId;
  final MilestoneActions actions;

  /// The milestone being changed; null for a new one.
  final Milestone? milestone;

  @override
  State<_MilestoneEditor> createState() => _MilestoneEditorState();
}

class _MilestoneEditorState extends State<_MilestoneEditor> {
  late final _title = TextEditingController(text: widget.milestone?.title);
  late DateTime? _due = widget.milestone?.dueDate?.toLocal();
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.milestone != null;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = milestoneProblem(_title.text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      final due = _due;
      saved = await widget.actions.save(
        widget.projectId,
        title: _title.text,
        dueDate: due == null ? null : DateTime(due.year, due.month, due.day),
        editing: widget.milestone,
      );
    } finally {
      // Whatever happened, the form is usable again (or closed).
      if (mounted) {
        if (saved) {
          Navigator.of(context).pop();
        } else {
          setState(() => _saving = false);
        }
      }
    }
  }

  Future<void> _pickDay() async {
    final first = DateTime(2000), last = DateTime(2100);
    final start = _due ?? DateTime.now();
    final p = await showDatePicker(
      context: context,
      // (a stored date outside the picker's range opens at its nearest end)
      initialDate: start.isBefore(first)
          ? first
          : start.isAfter(last)
          ? last
          : start,
      firstDate: first,
      lastDate: last,
    );
    if (p != null) setState(() => _due = p);
  }

  @override
  Widget build(BuildContext context) {
    final due = _due;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: AlertDialog(
        key: const Key('milestone-editor'),
        title: Text(_editing ? 'Edit milestone' : 'New milestone'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('milestone-title'),
                controller: _title,
                autofocus: true,
                maxLength: 200,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _save(),
                onChanged: (v) {
                  // Once a problem is showing, keep it current.
                  if (_problem != null) {
                    setState(() => _problem = milestoneProblem(v));
                  }
                },
                style: context.text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                decoration: const InputDecoration(
                  hintText: 'Milestone',
                  counterText: '',
                ),
              ),
              const SizedBox(height: Insets.sm),
              FormRow(
                label: 'Due',
                children: [
                  ValueButton(
                    key: const Key('milestone-date'),
                    tooltip: 'Pick the date',
                    label: due == null
                        ? 'None'
                        : DateFormat('EEE d MMM yyyy').format(due),
                    onPressed: _pickDay,
                  ),
                  if (due != null)
                    IconButton(
                      key: const Key('milestone-date-clear'),
                      tooltip: 'No date',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _due = null),
                    ),
                ],
              ),
              if (_problem != null) ...[
                const SizedBox(height: Insets.md),
                Row(
                  key: const Key('milestone-problem'),
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: AppPalette.danger,
                    ),
                    const SizedBox(width: Insets.sm),
                    Expanded(
                      child: Text(
                        _problem!,
                        style: context.text.bodyMedium?.copyWith(
                          color: AppPalette.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Tooltip(
            message: 'Save (Ctrl+Enter)',
            child: FilledButton(
              key: const Key('milestone-save'),
              onPressed: _saving ? null : _save,
              child: Text(_editing ? 'Save' : 'Add milestone'),
            ),
          ),
        ],
      ),
    );
  }
}
