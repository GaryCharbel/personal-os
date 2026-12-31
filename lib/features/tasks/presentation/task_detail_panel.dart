import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/models/recurrence_rule.dart';
import '../../../services/logger.dart';
import '../../calendar/application/calendar.dart';
import '../../calendar/presentation/event_editor.dart';
import '../../focus/application/focus.dart';
import '../../notes/application/notes.dart';
import '../../notes/presentation/note_editor.dart';
import '../application/task_actions.dart';
import '../application/task_focus.dart';
import '../application/task_list.dart';
import 'widgets/repeat_dialog.dart';
import 'widgets/task_picker_dialog.dart';

final _taskProvider = StreamProvider.family<Task?, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchTask(id),
);

final _subtasksProvider = StreamProvider.family<List<Subtask>, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchSubtasks(id),
);

final _dependenciesProvider = StreamProvider.autoDispose
    .family<List<Task>, String>(
      (ref, id) => ref.watch(taskRepositoryProvider).watchDependencies(id),
    );

final _tagsOfTaskProvider = StreamProvider.family<List<Tag>, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchTaskTags(id),
);

/// Everything about one task, editable in place. Shown in the right panel.
class TaskDetailPanel extends ConsumerWidget {
  const TaskDetailPanel({super.key, required this.taskId});
  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(_taskProvider(taskId));
    return task.when(
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        error: e,
        what: "This task couldn't be loaded.",
        onRetry: () => ref.invalidate(_taskProvider(taskId)),
      ),
      data: (t) {
        if (t == null || t.deletedAt != null) {
          return EmptyState(
            compact: true,
            icon: Icons.search_off_rounded,
            title: 'This task is gone',
            message: 'It was deleted. Pick another task from the list.',
            action: TextButton(
              onPressed: () =>
                  ref.read(selectedTaskProvider.notifier).select(null),
              child: const Text('Close'),
            ),
          );
        }
        return _Editor(key: ValueKey(t.id), task: t);
      },
    );
  }
}

/// Saves field changes for one task. Built from the editor's context but
/// independent of it afterwards: fields commit when they lose focus, which
/// can happen while the panel is closing.
class _Saver {
  _Saver(this._repo, this._messenger, this.taskId);

  factory _Saver.of(BuildContext context, WidgetRef ref, String taskId) =>
      _Saver(
        ref.read(taskRepositoryProvider),
        ScaffoldMessenger.of(context),
        taskId,
      );

  final TaskRepository _repo;
  final ScaffoldMessengerState _messenger;
  final String taskId;

  Future<void> call(TasksCompanion changes, {String? activity}) async {
    try {
      await _repo.update(taskId, changes, activity: activity);
    } on Object catch (e, st) {
      log.error('saving task failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't save that change: $e. The task still has its previous "
        'value; try again.',
      );
    }
  }

  /// Status changes keep completion/archive dates and spawn the next copy
  /// of a recurring task, so they go through setStatus, not update.
  Future<void> status(TaskStatus status) async {
    try {
      await _repo.setStatus(taskId, status);
    } on Object catch (e, st) {
      log.error('changing status failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't change the status: $e. It's unchanged; try again.",
      );
    }
  }

  /// A value the user typed was refused: say why and what to type.
  void invalid(String message) => Toast.errorOn(_messenger, message);
}

class _Editor extends ConsumerWidget {
  const _Editor({super.key, required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final actions = TaskActions.of(context);
    final save = _Saver.of(context, ref, task.id);
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final archived = task.status == TaskStatus.archived;

    return _AppTheme(
      data: Theme.of(context),
      child: Theme(
        data: _quietTheme(context),
        child: ListView(
          padding: const EdgeInsets.all(Insets.lg),
          children: [
            // The side on the left, the actions on the right; at large
            // text sizes the actions move under the side instead of
            // overflowing.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: Insets.sm,
              children: [
                Pill(
                  label: task.environment.label,
                  color: AppPalette.environment(task.environment),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _FocusOnThisButton(task: task),
                    const SizedBox(width: 4),
                    GlassIconButton(
                      icon: Icons.copy_rounded,
                      tooltip: 'Duplicate',
                      size: 32,
                      onPressed: () => actions.duplicate(context, task),
                    ),
                    const SizedBox(width: 4),
                    GlassIconButton(
                      icon: archived
                          ? Icons.unarchive_rounded
                          : Icons.archive_rounded,
                      tooltip: archived ? 'Unarchive' : 'Archive',
                      size: 32,
                      onPressed: () => actions.setArchived(
                        context,
                        task,
                        archived: !archived,
                      ),
                    ),
                    const SizedBox(width: 4),
                    GlassIconButton(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete…',
                      size: 32,
                      onPressed: () => actions.delete(context, task),
                    ),
                    const SizedBox(width: 4),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Close details',
                      size: 32,
                      onPressed: () =>
                          ref.read(selectedTaskProvider.notifier).select(null),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Insets.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: AnimatedCheck(
                    // (the panel has no other key for this)
                    focusable: true,
                    checked: !task.status.isOpen,
                    onChanged: (_) => actions.toggleComplete(context, task),
                    semanticLabel: task.status.isOpen ? 'Complete' : 'Reopen',
                  ),
                ),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: InlineText(
                    key: const Key('detail-title'),
                    value: task.title,
                    hint: 'Task title',
                    style: context.text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    maxLength: 500,
                    onCommit: (v) {
                      if (v.trim().isEmpty) {
                        save.invalid(
                          'A task needs a title, so the old one was kept. '
                          'Type a new title to rename it.',
                        );
                        return false;
                      }
                      save(
                        TasksCompanion(title: Value(v.trim())),
                        activity: 'renamed',
                      );
                      return true;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.lg),
            _Field(
              label: 'Status',
              child: _Dropdown<TaskStatus>(
                value: task.status == TaskStatus.archived
                    ? TaskStatus.completed
                    : task.status,
                items: {
                  for (final s in TaskStatus.values)
                    if (s != TaskStatus.archived)
                      s: Text(s.label, overflow: TextOverflow.ellipsis),
                },
                onChanged: (s) => save.status(s),
              ),
            ),
            _Field(
              label: 'Priority',
              child: _Dropdown<Priority>(
                value: task.priority,
                items: {
                  for (final p in Priority.values)
                    p: Row(
                      children: [
                        PriorityDot(priority: p),
                        const SizedBox(width: Insets.sm),
                        Flexible(
                          child: Text(p.label, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                },
                onChanged: (p) => save(
                  TasksCompanion(priority: Value(p)),
                  activity: 'priority → ${p.label}',
                ),
              ),
            ),
            _Field(
              label: 'Due',
              child: _DueEditor(task: task),
            ),
            _Field(
              label: 'Repeats',
              child: _RepeatButton(task: task),
            ),
            _Field(
              label: 'Start',
              child: _DateButton(
                value: task.startDate,
                emptyLabel: 'Add start date',
                format: (d) => formats.relativeDay(d, now: today),
                onChanged: (d) => save(TasksCompanion(startDate: Value(d))),
              ),
            ),
            _Field(
              label: 'Estimate',
              child: _MinutesField(
                key: const Key('estimate'),
                saver: save,
                value: task.estimatedMinutes,
                onCommit: (m) =>
                    save(TasksCompanion(estimatedMinutes: Value(m))),
              ),
            ),
            _Field(
              label: 'Actual',
              child: _MinutesField(
                key: const Key('actual'),
                saver: save,
                value: task.actualMinutes,
                onCommit: (m) => save(TasksCompanion(actualMinutes: Value(m))),
              ),
            ),
            _FocusedTime(task: task),
            _Field(
              label: 'Project',
              child: _ProjectPicker(task: task, onSave: save),
            ),
            _Field(
              label: 'Category',
              child: _CategoryField(task: task, onSave: save),
            ),
            _Field(
              label: 'Tags',
              alignTop: true,
              child: _TagsEditor(task: task),
            ),
            const SizedBox(height: Insets.md),
            _RemindersEditor(task: task),
            const SizedBox(height: Insets.md),
            _LinkedEvents(task: task),
            const SizedBox(height: Insets.md),
            _LinkedNotes(task: task),
            const SizedBox(height: Insets.md),
            _ItemsEditor(task: task, kind: SubtaskKind.subtask),
            const SizedBox(height: Insets.md),
            _ItemsEditor(task: task, kind: SubtaskKind.checklist),
            const SizedBox(height: Insets.md),
            _DependenciesEditor(task: task),
            const SizedBox(height: Insets.md),
            _AttachmentsEditor(task: task),
            const SizedBox(height: Insets.md),
            _Section(
              title: 'Description',
              child: InlineText(
                key: const Key('description'),
                value: task.description,
                hint: 'What does done look like?',
                multiline: true,
                style: context.text.bodyMedium,
                onCommit: (v) {
                  save(TasksCompanion(description: Value(v)));
                  return true;
                },
              ),
            ),
            const SizedBox(height: Insets.md),
            _Section(
              title: 'Notes',
              child: InlineText(
                key: const Key('notes'),
                value: task.notes,
                hint: 'Links, context, anything useful',
                multiline: true,
                style: context.text.bodyMedium,
                onCommit: (v) {
                  save(TasksCompanion(notes: Value(v)));
                  return true;
                },
              ),
            ),
            const SizedBox(height: Insets.lg),
            Wrap(
              spacing: Insets.sm,
              runSpacing: Insets.sm,
              children: [
                OutlinedButton.icon(
                  onPressed: () => actions.moveTo(
                    context,
                    task,
                    task.environment == LifeEnvironment.work
                        ? LifeEnvironment.personal
                        : LifeEnvironment.work,
                  ),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: Text(
                    'Move to ${task.environment == LifeEnvironment.work ? 'Personal' : 'Work'}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.md),
            Text(
              [
                'Created ${formats.relativeDay(task.createdAt, now: today)}',
                if (task.completedAt != null)
                  'completed ${formats.relativeDay(task.completedAt!, now: today)} '
                      '${formats.time(task.completedAt!)}',
              ].join(' · '),
              style: context.text.bodySmall?.copyWith(color: g.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Focus on this": starts a Pomodoro on the task now and opens Focus.
/// Off for a completed or archived task, with the reason in its tooltip.
/// A second press while the first is still starting does nothing.
class _FocusOnThisButton extends ConsumerStatefulWidget {
  const _FocusOnThisButton({required this.task});
  final Task task;

  @override
  ConsumerState<_FocusOnThisButton> createState() => _FocusOnThisState();
}

class _FocusOnThisState extends ConsumerState<_FocusOnThisButton> {
  bool _starting = false;

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    await TaskActions.of(context).focusOn(context, widget.task);
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final minutes = ref.watch(
      focusSetupProvider.select((s) => s.pomodoroMinutes),
    );
    final tooltip = switch (task.status) {
      TaskStatus.completed => 'Completed: reopen it to focus on it',
      TaskStatus.archived => 'Archived: unarchive it to focus on it',
      _ => 'Focus on this: start a ${formatMinutes(minutes)} Pomodoro',
    };
    return GlassIconButton(
      key: const Key('focus-on-task'),
      icon: Icons.center_focus_strong_rounded,
      tooltip: tooltip,
      size: 32,
      onPressed: task.status.isOpen ? _start : null,
    );
  }
}

/// The time focused on the task beside its estimate: "1h 10m of 2h" over a
/// slim meter, "30m over" in the warning text colour past the estimate, the
/// figure alone without one. Finished sessions only, so it never ticks; an
/// open session on the task adds "focusing now". Nothing at all until a
/// minute has been focused, and nothing while loading. The typed Actual is
/// never touched. Read by screen readers as one sentence.
class _FocusedTime extends ConsumerWidget {
  const _FocusedTime({required this.task});
  final Task task;

  static const _info =
      'Added up from the finished focus sessions on this task, pauses left '
      'out. Actual is yours to type: focus never changes it.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final focused = ref.watch(taskFocusProvider(task.id));
    // A bool, so the open session's heartbeat doesn't rebuild the panel.
    final focusingNow = ref.watch(
      focusRunningProvider.select((a) => a.value?.session.taskId == task.id),
    );
    if (focused.hasError && !focused.hasValue) {
      return _Field(
        key: const Key('task-focused'),
        label: 'Focused',
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                "Couldn't add up the focus time.",
                style: context.text.bodyMedium?.copyWith(
                  color: g.textSecondary,
                ),
              ),
            ),
            TextButton(
              key: const Key('task-focused-retry'),
              onPressed: () => ref.invalidate(taskFocusProvider(task.id)),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    final total = focused.value;
    final line = total == null
        ? null
        : taskFocusLine(
            focused: total,
            estimateMinutes: task.estimatedMinutes,
            focusingNow: focusingNow,
          );
    if (line == null) return const SizedBox.shrink();
    final value = context.text.bodyMedium;
    final over = line.over != null;
    // One node for the whole row (its label too): read as one sentence.
    return Semantics(
      key: const Key('task-focused'),
      container: true,
      label: line.sentence,
      tooltip: _info,
      excludeSemantics: true,
      child: _Field(
        label: 'Focused',
        child: Tooltip(
          message: _info,
          excludeFromSemantics: true,
          child: Padding(
            // In line with the typed Estimate and Actual above it.
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: Insets.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      line.figure,
                      key: const Key('task-focused-figure'),
                      style: value?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: g.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (over)
                      Text(
                        line.over!,
                        key: const Key('task-focused-over'),
                        style: value?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppPalette.warningText(isDark: g.isDark),
                        ),
                      ),
                    if (line.focusingNow)
                      Text(
                        'focusing now',
                        key: const Key('task-focused-now'),
                        style: context.text.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: g.textSecondary,
                        ),
                      ),
                  ],
                ),
                if (line.fraction != null) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    key: const Key('task-focused-meter'),
                    borderRadius: BorderRadius.circular(Radii.sm),
                    child: SizedBox(
                      height: 6,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: g.textSecondary.withValues(alpha: 0.18),
                          ),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: line.fraction,
                            child: ColoredBox(
                              color: over ? AppPalette.warning : g.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The app's theme from outside the panel's quiet override, for the dialogs
/// and pickers opened from inside it (they'd otherwise inherit borderless
/// fields and left-aligned buttons).
class _AppTheme extends InheritedWidget {
  const _AppTheme({required this.data, required super.child});
  final ThemeData data;

  @override
  bool updateShouldNotify(_AppTheme old) => data != old.data;
}

/// Wraps a dialog or picker in the app's normal theme.
Widget _withAppTheme(BuildContext context, Widget? child) => Theme(
  data:
      context.getInheritedWidgetOfExactType<_AppTheme>()?.data ??
      Theme.of(context),
  child: child!,
);

/// The details panel's look: values read as text, not as form boxes. Fields
/// show a soft fill on hover and an accent edge while editing; date and time
/// buttons look like the values they hold.
ThemeData _quietTheme(BuildContext context) {
  final base = Theme.of(context);
  final g = context.glass;
  final shape = BorderRadius.circular(Radii.sm);
  final none = OutlineInputBorder(
    borderRadius: shape,
    borderSide: BorderSide.none,
  );
  // Typed values match the dropdown values beside them (same size and
  // weight); long text (description, notes) sets its own normal weight.
  final value = base.textTheme.bodyMedium?.copyWith(
    fontWeight: FontWeight.w600,
    color: g.textPrimary,
  );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(bodyLarge: value),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      hintStyle: base.textTheme.bodyMedium?.copyWith(color: g.textSecondary),
      filled: true,
      fillColor: Colors.transparent,
      hoverColor: g.surfaceStrong,
      border: none,
      enabledBorder: none,
      focusedBorder: OutlineInputBorder(
        borderRadius: shape,
        borderSide: BorderSide(color: g.accent, width: 1.2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: g.textPrimary,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 36),
        shape: RoundedRectangleBorder(borderRadius: shape),
        textStyle: base.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ fields

class _Field extends StatelessWidget {
  const _Field({
    super.key,
    required this.label,
    required this.child,
    this.alignTop = false,
  });
  final String label;
  final Widget child;
  final bool alignTop;

  static const _labelWidth = 76.0;

  /// Every field label in the panel: they share one layout, so the rows
  /// stay aligned.
  static const _labels = [
    'Status',
    'Priority',
    'Due',
    'Repeats',
    'Start',
    'Estimate',
    'Actual',
    'Focused',
    'Project',
    'Category',
    'Tags',
  ];

  static (TextScaler, TextStyle?, bool)? _stackedMemo;

  /// Whether labels go above their values: only with enlarged text, once
  /// a label no longer fits its column (it would break mid-word).
  static bool _stacked(BuildContext context, TextStyle? style) {
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler.scale(1) <= 1) return false;
    final memo = _stackedMemo;
    if (memo != null && memo.$1 == scaler && memo.$2 == style) return memo.$3;
    var widest = 0.0;
    for (final l in _labels) {
      final painter = TextPainter(
        text: TextSpan(text: l, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    final stacked = widest > _labelWidth;
    _stackedMemo = (scaler, style, stacked);
    return stacked;
  }

  @override
  Widget build(BuildContext context) {
    assert(
      _labels.contains(label),
      'Add "$label" to _Field._labels so its width is measured.',
    );
    final style = context.text.labelMedium?.copyWith(
      color: context.glass.textSecondary,
    );
    if (_stacked(context, style)) {
      return Padding(
        padding: const EdgeInsets.only(top: Insets.xs, bottom: 1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: style),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(children: [Expanded(child: child)]),
            ),
          ],
        ),
      );
    }
    return _inline(style);
  }

  Widget _inline(TextStyle? style) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1),
    child: ConstrainedBox(
      // Every property row the same height, whatever its control.
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        crossAxisAlignment: alignTop
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: _labelWidth,
            child: Padding(
              padding: EdgeInsets.only(top: alignTop ? 10 : 0),
              child: Text(label, style: style),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // Title left, the trailing widget right; with very large text the
      // trailing widget goes on the next line instead of overflowing.
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            title.toUpperCase(),
            style: context.text.labelSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
              color: context.glass.textSecondary,
            ),
          ),
          ?trailing,
        ],
      ),
      const SizedBox(height: Insets.xs),
      child,
    ],
  );
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });
  final T value;
  final Map<T, Widget> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonHideUnderline(
    child: DropdownButton<T>(
      value: value,
      isExpanded: true,
      isDense: true,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      style: context.text.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: context.glass.textPrimary,
      ),
      borderRadius: BorderRadius.circular(Radii.md),
      items: [
        for (final e in items.entries)
          DropdownMenuItem(value: e.key, child: e.value),
      ],
      onChanged: (v) {
        if (v != null && v != value) onChanged(v);
      },
    ),
  );
}

/// A text field that looks like plain text until edited, and saves when it
/// loses focus or Enter is pressed (single line). [onCommit] returns false to
/// reject the value (the field reverts).
class InlineText extends StatefulWidget {
  const InlineText({
    super.key,
    required this.value,
    required this.onCommit,
    this.hint,
    this.style,
    this.multiline = false,
    this.maxLength,
  });

  final String value;
  final bool Function(String value) onCommit;
  final String? hint;
  final TextStyle? style;
  final bool multiline;
  final int? maxLength;

  @override
  State<InlineText> createState() => _InlineTextState();
}

class _InlineTextState extends State<InlineText> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(InlineText old) {
    super.didUpdateWidget(old);
    // Follow outside changes unless the user is typing here.
    if (!_focus.hasFocus && widget.value != _controller.text) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    // Leaving the panel mid-edit still saves.
    if (_focus.hasFocus) _commit();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    final text = _controller.text;
    if (text == widget.value) return;
    if (!widget.onCommit(text) && mounted) _controller.text = widget.value;
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    style: widget.style,
    // As many lines as the text needs: no word is hidden (titles wrap more
    // with very large text).
    maxLines: null,
    minLines: widget.multiline ? 2 : 1,
    maxLength: widget.maxLength,
    keyboardType: widget.multiline
        ? TextInputType.multiline
        : TextInputType.text,
    textInputAction: widget.multiline
        ? TextInputAction.newline
        : TextInputAction.done,
    onSubmitted: widget.multiline ? null : (_) => _focus.unfocus(),
    decoration: InputDecoration(
      hintText: widget.hint,
      isDense: true,
      counterText: '',
      // Long text areas keep a soft background so they read as a place to
      // write; single values look like plain text until edited.
      fillColor: widget.multiline ? context.glass.surface : null,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 8,
        vertical: widget.multiline ? 10 : 8,
      ),
    ),
  );
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.value,
    required this.emptyLabel,
    required this.format,
    required this.onChanged,
  });
  final DateTime? value;
  final String emptyLabel;
  final String Function(DateTime d) format;
  final ValueChanged<DateTime?> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(
        child: TextButton(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              builder: _withAppTheme,
              initialDate: value?.toLocal() ?? DateTime.now(),
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (picked != null) onChanged(picked);
          },
          child: Text(
            value == null ? emptyLabel : format(value!),
            overflow: TextOverflow.ellipsis,
            style: value == null
                ? TextStyle(color: context.glass.textSecondary)
                : null,
          ),
        ),
      ),
      if (value != null)
        IconButton(
          tooltip: 'Clear',
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          onPressed: () => onChanged(null),
          icon: const Icon(Icons.close_rounded),
        ),
    ],
  );
}

/// Due date with an optional time.
class _DueEditor extends ConsumerWidget {
  const _DueEditor({required this.task});
  final Task task;

  Future<void> _set(
    BuildContext context,
    WidgetRef ref,
    DateTime? due,
    bool hasTime,
  ) async {
    try {
      await ref
          .read(taskRepositoryProvider)
          .setDue(task.id, due, hasTime: hasTime);
    } on Object catch (e, st) {
      log.error('setting due date failed', e, st);
      if (context.mounted) {
        Toast.error(context, "Couldn't change the due date: $e. Try again.");
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final due = task.dueAt?.toLocal();
    // One line when it fits; with very large text the time and clear
    // buttons go on the next line instead of overflowing.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          key: const Key('due-date'),
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              builder: _withAppTheme,
              initialDate: due ?? DateTime.now(),
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (picked == null || !context.mounted) return;
            final at = task.hasDueTime && due != null
                ? DateTime(
                    picked.year,
                    picked.month,
                    picked.day,
                    due.hour,
                    due.minute,
                  )
                : picked;
            await _set(context, ref, at, task.hasDueTime);
          },
          child: Text(
            due == null ? 'Add due date' : formats.relativeDay(due, now: today),
            overflow: TextOverflow.ellipsis,
            style: due == null
                ? TextStyle(color: context.glass.textSecondary)
                : null,
          ),
        ),
        if (due != null)
          TextButton(
            onPressed: () async {
              final picked = await showTimePicker(
                context: context,
                builder: _withAppTheme,
                initialTime: task.hasDueTime
                    ? TimeOfDay.fromDateTime(due)
                    : const TimeOfDay(hour: 9, minute: 0),
              );
              if (picked == null || !context.mounted) return;
              await _set(
                context,
                ref,
                DateTime(
                  due.year,
                  due.month,
                  due.day,
                  picked.hour,
                  picked.minute,
                ),
                true,
              );
            },
            child: Text(
              task.hasDueTime ? formats.time(due) : 'Add time',
              style: task.hasDueTime
                  ? null
                  : TextStyle(color: context.glass.textSecondary),
            ),
          ),
        if (due != null)
          IconButton(
            tooltip: 'Clear due date',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            onPressed: () => _set(context, ref, null, false),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }
}

/// Minutes as "90", "1h 30m", "1:30" or "45m".
int? parseMinutes(String input) {
  final s = input.trim().toLowerCase().replaceAll(' ', '');
  if (s.isEmpty) return null;
  final hm = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(s);
  if (hm != null) {
    return int.parse(hm[1]!) * 60 + int.parse(hm[2]!);
  }
  final parts = RegExp(r'^(?:(\d+)h)?(?:(\d+)m(?:in)?)?$').firstMatch(s);
  if (parts != null && (parts[1] != null || parts[2] != null)) {
    return int.parse(parts[1] ?? '0') * 60 + int.parse(parts[2] ?? '0');
  }
  return int.tryParse(s);
}

class _MinutesField extends StatelessWidget {
  const _MinutesField({
    super.key,
    required this.value,
    required this.onCommit,
    required this.saver,
  });
  final int? value;
  final ValueChanged<int?> onCommit;
  final _Saver saver;

  @override
  Widget build(BuildContext context) => InlineText(
    value: value == null ? '' : formatMinutes(value!),
    hint: 'e.g. 45m or 1h 30m',
    onCommit: (text) {
      if (text.trim().isEmpty) {
        onCommit(null);
        return true;
      }
      final m = parseMinutes(text);
      if (m == null || m <= 0 || m > 100000) {
        saver.invalid(
          '“$text” isn’t a duration. Type minutes like 45, 45m, 1h 30m '
          'or 1:30.',
        );
        return false;
      }
      onCommit(m);
      return true;
    },
  );
}

/// Sentinel for "create a project" in the project menu.
const _newProject = '\u0000new';

class _ProjectPicker extends ConsumerWidget {
  const _ProjectPicker({required this.task, required this.onSave});
  final Task task;
  final _Saver onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open =
        ref.watch(projectsInProvider(task.environment)).value ?? const [];
    // Its own project stays in the list when archived (archived projects
    // aren't offered otherwise), so it doesn't read as "No project".
    final own = ref.watch(
      projectsByIdProvider.select((m) => m.value?[task.projectId]),
    );
    final projects = [
      ...open,
      if (own != null &&
          own.environment == task.environment &&
          !open.any((p) => p.id == own.id))
        own,
    ];
    final current = projects.any((p) => p.id == task.projectId)
        ? task.projectId
        : null;
    return DropdownButtonHideUnderline(
      child: DropdownButton<String?>(
        value: current,
        isExpanded: true,
        isDense: true,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        style: context.text.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: context.glass.textPrimary,
        ),
        hint: const Text('No project'),
        items: [
          const DropdownMenuItem(value: null, child: Text('No project')),
          for (final p in projects)
            DropdownMenuItem(
              value: p.id,
              child: Row(
                children: [
                  Icon(Icons.folder_rounded, size: 16, color: Color(p.color)),
                  const SizedBox(width: Insets.sm),
                  Expanded(
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          const DropdownMenuItem(
            value: _newProject,
            child: Text('New project…'),
          ),
        ],
        onChanged: (v) async {
          if (v == _newProject) {
            final id = await _createProject(context, ref);
            if (id != null && context.mounted) {
              await onSave(TasksCompanion(projectId: Value(id)));
            }
            return;
          }
          if (v != current && context.mounted) {
            await onSave(TasksCompanion(projectId: Value(v)));
          }
        },
      ),
    );
  }

  Future<String?> _createProject(BuildContext context, WidgetRef ref) async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => _withAppTheme(
        context,
        _NameDialog(
          title: 'New ${task.environment.label.toLowerCase()} project',
          hint: 'Project name',
        ),
      ),
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return null;
    try {
      return await ref
          .read(projectRepositoryProvider)
          .create(name: name.trim(), environment: task.environment);
    } on Object catch (e, st) {
      log.error('creating project failed', e, st);
      if (context.mounted) {
        Toast.error(context, "Couldn't create the project: $e. Try again.");
      }
      return null;
    }
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.hint});
  final String title;
  final String hint;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 200,
      decoration: InputDecoration(hintText: widget.hint),
      onSubmitted: (v) => Navigator.of(context).pop(v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text),
        child: const Text('Create'),
      ),
    ],
  );
}

class _CategoryField extends ConsumerWidget {
  const _CategoryField({required this.task, required this.onSave});
  final Task task;
  final _Saver onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories =
        ref.watch(categoriesInProvider(task.environment)).value ?? const [];
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: task.category ?? ''),
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        return categories.where(
          (c) => c.toLowerCase().contains(q) && c != v.text,
        );
      },
      onSelected: (c) => onSave(TasksCompanion(category: Value(c))),
      fieldViewBuilder: (context, controller, focus, onSubmit) => _CommitOnBlur(
        controller: controller,
        focus: focus,
        current: task.category ?? '',
        onCommit: (v) => onSave(
          TasksCompanion(category: Value(v.trim().isEmpty ? null : v.trim())),
        ),
      ),
    );
  }
}

/// The Autocomplete field: saves the typed category when focus leaves.
class _CommitOnBlur extends StatefulWidget {
  const _CommitOnBlur({
    required this.controller,
    required this.focus,
    required this.current,
    required this.onCommit,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final String current;
  final ValueChanged<String> onCommit;

  @override
  State<_CommitOnBlur> createState() => _CommitOnBlurState();
}

class _CommitOnBlurState extends State<_CommitOnBlur> {
  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(_CommitOnBlur old) {
    super.didUpdateWidget(old);
    // Follow outside changes (moving the task clears its category, Undo
    // brings one back) unless the user is typing here: otherwise the stale
    // text would be saved back on the next blur.
    if (!widget.focus.hasFocus && widget.controller.text != widget.current) {
      widget.controller.text = widget.current;
    }
  }

  @override
  void dispose() {
    widget.focus.removeListener(_onFocus);
    // Closing the panel mid-edit still saves what was typed.
    if (widget.focus.hasFocus) _commitIfChanged();
    super.dispose();
  }

  void _onFocus() {
    if (!widget.focus.hasFocus) _commitIfChanged();
  }

  void _commitIfChanged() {
    if (widget.controller.text.trim() != widget.current) {
      widget.onCommit(widget.controller.text);
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    focusNode: widget.focus,
    maxLength: 100,
    onSubmitted: (_) => widget.focus.unfocus(),
    decoration: const InputDecoration(
      hintText: 'e.g. Sales, Errands',
      isDense: true,
      counterText: '',
      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
  );
}

class _TagsEditor extends ConsumerStatefulWidget {
  const _TagsEditor({required this.task});
  final Task task;

  @override
  ConsumerState<_TagsEditor> createState() => _TagsEditorState();
}

class _TagsEditorState extends ConsumerState<_TagsEditor> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // Tags are added and removed one at a time: never rewrite the whole list
  // from this widget's copy, which can be out of date (e.g. two quick adds
  // before the list refreshes).

  Future<void> _remove(Tag tag) async {
    final repo = ref.read(taskRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await repo.removeTag(widget.task.id, tag.id);
    } on Object catch (e, st) {
      log.error('removing tag failed', e, st);
      Toast.errorOn(messenger, "Couldn't remove #${tag.name}: $e. Try again.");
    }
  }

  Future<void> _add() async {
    final name = _controller.text.trim().replaceFirst(RegExp('^#'), '');
    if (name.isEmpty) return;
    if (name.length > 50) {
      Toast.error(context, 'Tags can be up to 50 characters. Shorten it.');
      return;
    }
    final tags = ref.read(tagRepositoryProvider);
    final repo = ref.read(taskRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final tag = await tags.getOrCreate(name, widget.task.environment);
      await repo.addTag(widget.task.id, tag.id);
      // Only now: a failed save keeps what was typed.
      if (mounted) _controller.clear();
    } on Object catch (e, st) {
      log.error('adding tag failed', e, st);
      Toast.errorOn(messenger, "Couldn't add the tag: $e. Try again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final tags =
        ref.watch(_tagsOfTaskProvider(widget.task.id)).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in tags)
                  Tooltip(
                    message: 'Remove #${t.name}',
                    child: Pill(
                      label: '#${t.name}  ×',
                      semanticLabel: 'Remove tag ${t.name}',
                      color: Color(t.color),
                      onTap: () => _remove(t),
                    ),
                  ),
              ],
            ),
          ),
        TextField(
          key: const Key('add-tag'),
          controller: _controller,
          onSubmitted: (_) => _add(),
          decoration: const InputDecoration(
            hintText: 'Add a tag',
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          ),
        ),
      ],
    );
  }
}

/// Subtasks (steps of the work) or the checklist (quick ticks).
class _ItemsEditor extends ConsumerStatefulWidget {
  const _ItemsEditor({required this.task, required this.kind});
  final Task task;
  final SubtaskKind kind;

  @override
  ConsumerState<_ItemsEditor> createState() => _ItemsEditorState();
}

class _ItemsEditorState extends ConsumerState<_ItemsEditor> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  /// Captured up front: item renames commit on blur, possibly while the
  /// panel is closing.
  late ScaffoldMessengerState _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Returns whether [op] succeeded.
  Future<bool> _run(String what, Future<void> Function() op) async {
    try {
      await op();
      return true;
    } on Object catch (e, st) {
      log.error('$what failed', e, st);
      Toast.errorOn(_messenger, "Couldn't $what: $e. Try again.");
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(taskRepositoryProvider);
    final all = ref.watch(_subtasksProvider(widget.task.id)).value ?? const [];
    final items = [
      for (final s in all)
        if (s.kind == widget.kind) s,
    ];
    final done = items.where((s) => s.isDone).length;
    final isChecklist = widget.kind == SubtaskKind.checklist;
    return _Section(
      title: isChecklist ? 'Checklist' : 'Subtasks',
      trailing: items.isEmpty
          ? null
          : Text(
              '$done/${items.length}',
              style: context.text.labelMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: done == items.length
                    ? AppPalette.success
                    : context.glass.textPrimary,
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in items)
            Row(
              key: ValueKey(s.id),
              children: [
                AnimatedCheck(
                  size: 18,
                  focusable: true,
                  checked: s.isDone,
                  semanticLabel: s.title,
                  onChanged: (v) => _run(
                    'update the item',
                    () => repo.toggleSubtask(s.id, v),
                  ),
                ),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: InlineText(
                    value: s.title,
                    maxLength: 500,
                    style: s.isDone
                        ? context.text.bodyMedium?.copyWith(
                            color: context.glass.textSecondary,
                            decoration: TextDecoration.lineThrough,
                          )
                        : context.text.bodyMedium,
                    onCommit: (v) {
                      if (v.trim().isEmpty) {
                        Toast.errorOn(
                          _messenger,
                          'To remove an item use its × button; an empty '
                          'name was not saved.',
                        );
                        return false;
                      }
                      _run(
                        'rename the item',
                        () => repo.renameSubtask(s.id, v.trim()),
                      );
                      return true;
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      _run('remove the item', () => repo.deleteSubtask(s.id)),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          TextField(
            key: Key('add-${widget.kind.name}'),
            controller: _controller,
            focusNode: _focus,
            maxLength: 500,
            onSubmitted: (v) async {
              final title = v.trim();
              if (title.isEmpty) return;
              final ok = await _run(
                'add the item',
                () => repo.addSubtask(widget.task.id, title, kind: widget.kind),
              );
              // Keep the text if saving failed, and do nothing if the
              // panel closed meanwhile.
              if (!ok || !mounted) return;
              _controller.clear();
              _focus.requestFocus();
            },
            decoration: InputDecoration(
              hintText: isChecklist ? 'Add a checklist item' : 'Add a subtask',
              prefixIcon: const Icon(Icons.add_rounded, size: 18),
              isDense: true,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Blocked by": the tasks this one waits for.
class _DependenciesEditor extends ConsumerWidget {
  const _DependenciesEditor({required this.task});
  final Task task;

  Future<void> _add(BuildContext context, List<Task> current) async {
    final actions = TaskActions.of(context);
    final picked = await showAppDialog<Task>(
      context: context,
      builder: (_) => _withAppTheme(
        context,
        TaskPickerDialog(
          environment: task.environment,
          exclude: {task.id, ...current.map((t) => t.id)},
        ),
      ),
    );
    if (picked != null) await actions.addDependency(task, picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final deps = ref.watch(_dependenciesProvider(task.id)).value ?? const [];
    final waiting = deps.where((d) => d.status.isOpen).length;
    return _Section(
      title: 'Blocked by',
      trailing: deps.isEmpty
          ? null
          : Tooltip(
              message: 'Unfinished tasks this one waits for',
              child: Text(
                waiting == 0 ? 'clear' : '$waiting waiting',
                style: context.text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: waiting == 0
                      ? g.textSecondary
                      : AppPalette.warningText(isDark: g.isDark),
                ),
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final d in deps)
            Row(
              key: ValueKey('dep-${d.id}'),
              children: [
                Icon(
                  d.status.isOpen
                      ? Icons.radio_button_unchecked_rounded
                      : Icons.check_circle_rounded,
                  size: 16,
                  color: d.status.isOpen ? g.textSecondary : AppPalette.success,
                ),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: InkWell(
                    onTap: () =>
                        ref.read(selectedTaskProvider.notifier).select(d.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        d.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: d.status.isOpen
                              ? g.textPrimary
                              : g.textSecondary,
                          decoration: d.status.isOpen
                              ? null
                              : TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'No longer blocked by this',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      TaskActions.of(context).removeDependency(task, d),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          TextButton.icon(
            key: const Key('add-dependency'),
            onPressed: () => _add(context, deps),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(
              'Add a task it waits for',
              style: TextStyle(color: g.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pick another open task in the same environment.
// ------------------------------------------------------------------ repeat

class _RepeatButton extends ConsumerWidget {
  const _RepeatButton({required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final rule = RecurrenceRule.decode(task.recurrence);
    final canRepeat = task.dueAt != null || task.startDate != null;
    return Tooltip(
      message: canRepeat
          ? 'How this task repeats; completing it creates the next one'
          : 'Add a due date first: repeats count from it',
      child: TextButton(
        key: const Key('repeat-button'),
        onPressed: canRepeat
            ? () async {
                final messenger = ScaffoldMessenger.of(context);
                final repo = ref.read(taskRepositoryProvider);
                final result = await showAppDialog<RepeatResult>(
                  context: context,
                  builder: (_) => _withAppTheme(
                    context,
                    RepeatDialog(
                      initial: rule,
                      starts: (task.dueAt ?? task.startDate)!.toLocal(),
                    ),
                  ),
                );
                if (result == null) return;
                try {
                  await repo.setRecurrence(task.id, result.rule);
                } on Object catch (e, st) {
                  log.error('setting repeat failed', e, st);
                  Toast.errorOn(
                    messenger,
                    "Couldn't change how it repeats: $e. Try again.",
                  );
                }
              }
            : null,
        child: Text(
          rule?.describe() ??
              (canRepeat ? "Doesn't repeat" : 'Needs a due date'),
          overflow: TextOverflow.ellipsis,
          style: rule == null ? TextStyle(color: g.textSecondary) : null,
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------- notes

/// The notes linked to this task (from the Notes page), pinned first, then
/// the most recently edited: open one, or write one already linked.
class _LinkedNotes extends ConsumerWidget {
  const _LinkedNotes({required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final linked = ref.watch(taskNotesProvider(task.id));
    final page = notesPageOf(linked.value ?? const []);
    final notes = [...page.pinned, ...page.others];
    // The first ones; the rest are on the Notes page.
    const maxRows = 8;
    return _Section(
      title: 'Linked notes',
      trailing: Tooltip(
        message: 'Write a note for this task',
        child: TextButton.icon(
          key: const Key('task-add-note'),
          onPressed: () => showNoteEditor(context, task: task),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('Add'),
        ),
      ),
      child: notes.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                // (not "none" while they load, or when they couldn't)
                linked.hasError
                    ? 'Couldn’t load this task’s notes. Close these '
                          'details and open them again.'
                    : linked.hasValue
                    ? 'None linked'
                    : 'Loading…',
                key: const Key('task-notes-state'),
                style: context.text.bodySmall?.copyWith(color: g.textSecondary),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (notes.length > maxRows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      'The first $maxRows of ${notes.length}; the rest are '
                      'in Notes',
                      style: context.text.bodySmall?.copyWith(
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                for (final n in notes.take(maxRows))
                  Semantics(
                    button: true,
                    label: 'Open note: ${noteHeading(n)}',
                    child: InkWell(
                      key: ValueKey('task-note-${n.id}'),
                      borderRadius: BorderRadius.circular(Radii.sm),
                      onTap: () => showNoteEditor(context, note: n),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: LayoutBuilder(
                          builder: (context, row) => Row(
                            children: [
                              Icon(
                                n.pinned
                                    ? Icons.push_pin_rounded
                                    : Icons.sticky_note_2_outlined,
                                size: 16,
                                color: n.pinned ? g.accent : g.textSecondary,
                              ),
                              const SizedBox(width: Insets.sm),
                              Expanded(
                                child: Text(
                                  noteHeading(n),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: Insets.sm),
                              // Shown in full unless it would take more than
                              // half the row (large text): then it shrinks to
                              // one line, like an event's date below, and the
                              // title keeps the rest.
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: row.maxWidth / 2,
                                ),
                                child: Text(
                                  editedLabel(n, formats, today),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.labelSmall?.copyWith(
                                    color: g.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

// ------------------------------------------------------------------ events

final _taskEventsProvider = StreamProvider.autoDispose
    .family<List<Event>, String>(
      (ref, taskId) => ref.watch(eventRepositoryProvider).watchForTask(taskId),
    );

/// The events linked to this task (meetings about it, time blocked for
/// it), soonest first: open one, or add one already linked.
class _LinkedEvents extends ConsumerWidget {
  const _LinkedEvents({required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final events = ref.watch(_taskEventsProvider(task.id)).value ?? const [];
    final categoryColors = ref.watch(
      settingsProvider.select((s) => s.categoryColors),
    );
    // The editor is a dialog: it gets the app's theme, not the panel's.
    final appTheme = context.getInheritedWidgetOfExactType<_AppTheme>()?.data;
    return _Section(
      title: 'Events',
      trailing: Tooltip(
        message: 'Add an event for this task',
        child: TextButton.icon(
          key: const Key('task-add-event'),
          onPressed: () =>
              showEventEditor(context, forTask: task, theme: appTheme),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('Add'),
        ),
      ),
      child: events.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'None linked',
                style: context.text.bodySmall?.copyWith(color: g.textSecondary),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in events)
                  InkWell(
                    key: ValueKey('task-event-${e.id}'),
                    borderRadius: BorderRadius.circular(Radii.sm),
                    onTap: () =>
                        showEventEditor(context, event: e, theme: appTheme),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            e.recurrence != null
                                ? Icons.event_repeat_rounded
                                : Icons.event_rounded,
                            size: 16,
                            color: switch (eventColor(e, categoryColors)) {
                              final c? => Color(c | 0xFF000000),
                              null => AppPalette.environment(e.environment),
                            },
                          ),
                          const SizedBox(width: Insets.sm),
                          Expanded(
                            child: Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: Insets.sm),
                          Flexible(
                            child: Text(
                              // A repeating one by how it repeats (its first
                              // date may be long past).
                              RecurrenceRule.decode(e.recurrence)?.describe() ??
                                  (e.allDay
                                      ? formats.shortDate(e.startAt)
                                      : '${formats.shortDate(e.startAt)} '
                                            '${formats.compactTime(e.startAt)}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelMedium?.copyWith(
                                color: g.textSecondary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

// --------------------------------------------------------------- reminders

final _taskRemindersProvider = StreamProvider.autoDispose
    .family<List<Reminder>, String>(
      (ref, taskId) => ref
          .watch(reminderRepositoryProvider)
          .watchForTask(taskId)
          .map(
            (list) => [
              for (final r in list)
                if (r.status == ReminderStatus.active) r,
            ]..sort((a, b) => a.remindAt.compareTo(b.remindAt)),
          ),
    );

/// Menu value for "Pick a date and time…".
const _pickTime = 'pick';

class _RemindersEditor extends ConsumerWidget {
  const _RemindersEditor({required this.task});
  final Task task;

  /// "1 hour before", "at due time"… relative to the task's due time.
  static String? _relative(Task task, DateTime at) {
    final due = task.dueAt;
    if (due == null) return null;
    final m = due.difference(at).inMinutes;
    if (m == 0) return 'at due time';
    final before = m > 0;
    final a = m.abs();
    final text = a % 1440 == 0
        ? '${a ~/ 1440} ${a == 1440 ? 'day' : 'days'}'
        : a % 60 == 0
        ? '${a ~/ 60} ${a == 60 ? 'hour' : 'hours'}'
        : '$a min';
    return before ? '$text before' : '$text after';
  }

  Future<void> _add(BuildContext context, WidgetRef ref, DateTime at) async {
    final messenger = ScaffoldMessenger.of(context);
    final formats = ref.read(dateFormatsProvider);
    if (!at.isAfter(DateTime.now())) {
      Toast.errorOn(
        messenger,
        'That time (${formats.due(at, hasTime: true)}) has already passed. '
        'Pick a later one.',
      );
      return;
    }
    try {
      await ref
          .read(reminderRepositoryProvider)
          .create(
            // Reminder titles are shorter than task titles.
            title: task.title.length > 300
                ? task.title.substring(0, 300)
                : task.title,
            environment: task.environment,
            remindAt: at,
            taskId: task.id,
          );
      // The scheduler sleeps until its next known reminder: wake it.
      ref.read(reminderSchedulerProvider).poke();
    } on Object catch (e, st) {
      log.error('adding reminder failed', e, st);
      Toast.errorOn(messenger, "Couldn't add the reminder: $e. Try again.");
    }
  }

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final base = task.dueAt?.toLocal() ?? DateTime.now().addDays(1);
    final day = await showDatePicker(
      context: context,
      initialDate: base.isBefore(DateTime.now()) ? DateTime.now() : base,
      firstDate: DateTime.now().startOfDay,
      lastDate: DateTime(2100),
      builder: _withAppTheme,
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: task.hasDueTime && task.dueAt != null
          ? TimeOfDay.fromDateTime(task.dueAt!.toLocal())
          : const TimeOfDay(hour: 9, minute: 0),
      builder: _withAppTheme,
    );
    if (time == null || !context.mounted) return;
    await _add(
      context,
      ref,
      DateTime(day.year, day.month, day.day, time.hour, time.minute),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final reminders =
        ref.watch(_taskRemindersProvider(task.id)).value ?? const [];
    final due = task.dueAt?.toLocal();
    // Quick choices relative to the due time (a date-only task: that
    // morning, or the evening before).
    final presets = <(String, DateTime)>[
      if (due != null && task.hasDueTime) ...[
        ('At due time', due),
        ('10 minutes before', due.subtract(const Duration(minutes: 10))),
        ('1 hour before', due.subtract(const Duration(hours: 1))),
        ('1 day before', due.subtract(const Duration(days: 1))),
      ],
      if (due != null && !task.hasDueTime) ...[
        ('That morning (9:00)', DateTime(due.year, due.month, due.day, 9)),
        (
          'The evening before (18:00)',
          DateTime(due.year, due.month, due.day - 1, 18),
        ),
      ],
    ];

    return _Section(
      title: 'Reminders',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in reminders)
            Row(
              key: ValueKey('reminder-${r.id}'),
              children: [
                Icon(
                  Icons.notifications_active_rounded,
                  size: 16,
                  color: g.accent,
                ),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: formats.due(
                            r.remindAt,
                            hasTime: true,
                            now: today,
                          ),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (_relative(task, r.remindAt) case final rel?)
                          TextSpan(
                            text: '  $rel',
                            style: TextStyle(color: g.textSecondary),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove this reminder',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await ref
                          .read(reminderRepositoryProvider)
                          .softDelete(r.id);
                    } on Object catch (e, st) {
                      log.error('removing reminder failed', e, st);
                      Toast.errorOn(
                        messenger,
                        "Couldn't remove the reminder: $e. Try again.",
                      );
                    }
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          // Object values: a null value would read as "menu cancelled".
          PopupMenuButton<Object>(
            key: const Key('add-reminder'),
            tooltip: 'Get a notification for this task',
            onSelected: (v) =>
                v is DateTime ? _add(context, ref, v) : _pick(context, ref),
            itemBuilder: (_) => [
              for (final (label, at) in presets)
                PopupMenuItem(
                  value: at,
                  enabled: at.isAfter(DateTime.now()),
                  child: Text(label),
                ),
              if (presets.isNotEmpty) const PopupMenuDivider(),
              const PopupMenuItem(
                value: _pickTime,
                child: Text('Pick a date and time…'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.add_alert_rounded,
                    size: 18,
                    color: g.textSecondary,
                  ),
                  const SizedBox(width: Insets.sm),
                  Flexible(
                    child: Text(
                      'Add a reminder',
                      style: context.text.bodyMedium?.copyWith(
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ attachments

final _attachmentsProvider = StreamProvider.autoDispose
    .family<List<Attachment>, String>(
      (ref, taskId) => ref
          .watch(attachmentRepositoryProvider)
          .watchFor(EntityType.task, taskId),
    );

/// Whether each attachment's copy is still on disk (a backup restored on
/// another computer brings the records, not the files).
final _attachmentFilesProvider = FutureProvider.autoDispose
    .family<Map<String, File?>, String>((ref, taskId) async {
      final list = await ref.watch(_attachmentsProvider(taskId).future);
      final repo = ref.watch(attachmentRepositoryProvider);
      final files = <String, File?>{};
      for (final a in list) {
        final f = await repo.fileOf(a);
        files[a.id] = await f.exists() ? f : null;
      }
      return files;
    });

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

/// File types that would run code if opened: never launched from an
/// attachment (their folder is shown instead).
const _runnable = {
  '.exe',
  '.msi',
  '.bat',
  '.cmd',
  '.com',
  '.ps1',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.wsf',
  '.wsh',
  '.scr',
  '.lnk',
  '.pif',
  '.hta',
  '.cpl',
  '.reg',
  '.jar',
  '.sh',
  '.command',
  '.app',
  '.appimage',
  '.run',
  '.desktop',
};

class _AttachmentsEditor extends ConsumerStatefulWidget {
  const _AttachmentsEditor({required this.task});
  final Task task;

  @override
  ConsumerState<_AttachmentsEditor> createState() => _AttachmentsEditorState();
}

class _AttachmentsEditorState extends ConsumerState<_AttachmentsEditor> {
  /// True while picked files are being copied (one attach at a time).
  bool _busy = false;

  Task get task => widget.task;

  Future<void> _attach(BuildContext context, WidgetRef ref) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(attachmentRepositoryProvider);
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Attach files to “${task.title}”',
    );
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    var added = 0;
    for (final f in picked) {
      final path = f.path;
      if (path == null) continue;
      try {
        await repo.add(EntityType.task, task.id, File(path));
        added++;
      } on AttachmentException catch (e) {
        Toast.errorOn(messenger, e.message);
      } on Object catch (e, st) {
        log.error('attaching file failed', e, st);
        Toast.errorOn(
          messenger,
          "Couldn't attach “${f.name}”: $e. Check there's free disk space "
          'and try again.',
        );
      }
    }
    if (mounted) setState(() => _busy = false);
    if (added > 1) Toast.successOn(messenger, 'Attached $added files.');
  }

  Future<void> _open(BuildContext context, Attachment a) async {
    final messenger = ScaffoldMessenger.of(context);
    // Checked now, not when the panel opened: it may have changed since.
    final candidate = await ref.read(attachmentRepositoryProvider).fileOf(a);
    final file = await candidate.exists() ? candidate : null;
    if (file == null) {
      ref.invalidate(_attachmentFilesProvider(task.id));
      Toast.errorOn(
        messenger,
        '“${a.fileName}” is missing from this computer (backups keep the '
        'list of attachments, not the files). Remove it and attach it again.',
      );
      return;
    }
    // Programs and scripts are never run from an attachment: show where it
    // is instead.
    final runnable = _runnable.contains(p.extension(a.fileName).toLowerCase());
    try {
      final ok = await launchUrl(
        runnable
            ? Uri.directory(file.parent.path, windows: Platform.isWindows)
            : Uri.file(file.path, windows: Platform.isWindows),
      );
      if (!ok) {
        Toast.errorOn(
          messenger,
          'No app on this computer opens “${a.fileName}”. Install one for '
          'this kind of file, or find it in ${file.parent.path}.',
        );
      } else if (runnable) {
        Toast.successOn(
          messenger,
          'Opened its folder: programs and scripts are never run from '
          'attachments.',
        );
      }
    } on Object catch (e, st) {
      log.error('opening attachment failed', e, st);
      Toast.errorOn(
        messenger,
        "Couldn't open “${a.fileName}”: $e. Find it in ${file.parent.path}.",
      );
    }
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    Attachment a,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await confirmAction(
      context,
      title: 'Remove “${a.fileName}”?',
      message:
          'The copy kept by Personal OS is deleted. The original file, '
          'wherever you attached it from, is not touched.',
      confirmLabel: 'Remove',
    );
    if (!sure) return;
    try {
      await ref.read(attachmentRepositoryProvider).remove(a);
    } on Object catch (e, st) {
      log.error('removing attachment failed', e, st);
      Toast.errorOn(
        messenger,
        "Couldn't remove “${a.fileName}”: $e. If it's open in another app, "
        'close it and try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final list = ref.watch(_attachmentsProvider(task.id)).value ?? const [];
    final files =
        ref.watch(_attachmentFilesProvider(task.id)).value ?? const {};
    return _Section(
      title: 'Attachments',
      trailing: list.isEmpty
          ? null
          : Text(
              '${list.length}',
              style: context.text.labelMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in list)
            Builder(
              key: ValueKey('attachment-${a.id}'),
              builder: (context) {
                // Unknown until checked: treat as present.
                final known = files.containsKey(a.id);
                final file = files[a.id];
                final missing = known && file == null;
                return Row(
                  children: [
                    Icon(
                      missing
                          ? Icons.broken_image_rounded
                          : Icons.insert_drive_file_rounded,
                      size: 16,
                      color: missing ? AppPalette.danger : g.accent,
                    ),
                    const SizedBox(width: Insets.sm),
                    Expanded(
                      child: Tooltip(
                        message: missing
                            ? 'Missing from this computer'
                            : 'Open ${a.fileName}',
                        child: InkWell(
                          onTap: () => _open(context, a),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: a.fileName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  TextSpan(
                                    text: missing
                                        ? '  missing'
                                        : '  ${_size(a.sizeBytes)}',
                                    style: TextStyle(
                                      color: missing
                                          ? AppPalette.danger
                                          : g.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove ${a.fileName}',
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _remove(context, ref, a),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                );
              },
            ),
          TextButton.icon(
            key: const Key('attach-files'),
            onPressed: _busy ? null : () => _attach(context, ref),
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.attach_file_rounded, size: 18),
            label: Text(
              _busy ? 'Attaching…' : 'Attach files…',
              style: TextStyle(color: g.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
