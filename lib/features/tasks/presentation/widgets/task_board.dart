import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/glass.dart';
import '../../../../data/db/app_database.dart';
import '../../application/task_actions.dart';
import '../../application/task_list.dart';
import 'task_row.dart' show showTaskMenu;

/// Kanban board: a column per status. Drag a card to another column to
/// change its status, or within a column to reorder. Columns share the width
/// (no sideways scrolling, even at the minimum window size).
class TaskBoard extends ConsumerWidget {
  const TaskBoard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(boardTasksProvider);
    // Keep the board on screen while a filter change reloads it.
    return board.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        error: e,
        what: "Your board couldn't be loaded.",
        onRetry: () => ref.invalidate(boardTasksProvider),
      ),
      data: (columns) => Padding(
        padding: const EdgeInsets.fromLTRB(
          Insets.xxl,
          Insets.sm,
          Insets.xxl,
          Insets.lg,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, status) in TaskStatus.board.indexed) ...[
              if (i > 0) const SizedBox(width: Insets.sm),
              Expanded(
                child: BoardColumn(
                  key: ValueKey(status),
                  status: status,
                  tasks: columns[status] ?? const [],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class BoardColumn extends ConsumerStatefulWidget {
  const BoardColumn({super.key, required this.status, required this.tasks});
  final TaskStatus status;
  final List<Task> tasks;

  @override
  ConsumerState<BoardColumn> createState() => _BoardColumnState();
}

class _BoardColumnState extends ConsumerState<BoardColumn> {
  final _cardKeys = <String, GlobalKey>{};
  final _scroll = ScrollController();
  final _listKey = GlobalKey();

  /// Scrolls the column while a card is dragged near its top or bottom edge.
  Timer? _autoScroll;
  double _autoScrollSpeed = 0;

  @override
  void dispose() {
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Starts, adjusts or stops auto-scrolling for a pointer at [global].
  void _autoScrollFor(Offset? global) {
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    var speed = 0.0;
    if (global != null && box != null && box.attached && _scroll.hasClients) {
      const edge = 48.0;
      final local = box.globalToLocal(global);
      if (local.dy < edge) {
        speed = -(edge - local.dy).clamp(0, edge) / edge * 14;
      } else if (local.dy > box.size.height - edge) {
        speed =
            (local.dy - (box.size.height - edge)).clamp(0, edge) / edge * 14;
      }
    }
    _autoScrollSpeed = speed;
    if (speed == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
    } else {
      _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (!_scroll.hasClients) return;
        final p = _scroll.position;
        p.jumpTo(
          (p.pixels + _autoScrollSpeed).clamp(
            p.minScrollExtent,
            p.maxScrollExtent,
          ),
        );
      });
    }
  }

  /// Where a dragged card would land (slot before this index), while
  /// hovering.
  int? _hover;
  bool _adding = false;

  GlobalKey _keyFor(String id) => _cardKeys.putIfAbsent(id, GlobalKey.new);

  /// The slot under the pointer: before the first card whose middle is
  /// below it, else the end.
  int _slotAt(Offset global) {
    for (final (i, t) in widget.tasks.indexed) {
      final box =
          _cardKeys[t.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final middle = box.localToGlobal(box.size.center(Offset.zero)).dy;
      if (global.dy < middle) return i;
    }
    return widget.tasks.length;
  }

  Future<void> _drop(Task task, Offset global) async {
    final index = _slotAt(global);
    _autoScrollFor(null);
    setState(() => _hover = null);
    final from = widget.tasks.indexWhere((t) => t.id == task.id);
    // Dropped where it already was.
    if (from != -1 && (index == from || index == from + 1)) return;
    final n = neighboursAt(widget.tasks, index, task.id);
    await TaskActions.of(
      context,
    ).moveOnBoard(task, widget.status, after: n.after, before: n.before);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final status = widget.status;
    final tasks = widget.tasks;
    // Forget keys of cards no longer in this column.
    _cardKeys.removeWhere((id, _) => !tasks.any((t) => t.id == id));
    return DragTarget<Task>(
      onWillAcceptWithDetails: (_) => true,
      onMove: (d) {
        _autoScrollFor(d.offset);
        final slot = _slotAt(d.offset);
        if (slot != _hover) setState(() => _hover = slot);
      },
      onLeave: (_) {
        _autoScrollFor(null);
        setState(() => _hover = null);
      },
      onAcceptWithDetails: (d) => _drop(d.data, d.offset),
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: context.motion(Motion.fast),
          decoration: BoxDecoration(
            color: active ? g.accent.withValues(alpha: 0.08) : g.surface,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(
              color: active ? g.accent.withValues(alpha: 0.5) : g.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ColumnHeader(
                status: status,
                count: tasks.length,
                onAdd: () => setState(() => _adding = true),
              ),
              if (_adding)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Insets.sm,
                    0,
                    Insets.sm,
                    Insets.sm,
                  ),
                  child: _QuickAdd(
                    status: status,
                    onDone: () => setState(() => _adding = false),
                  ),
                ),
              Expanded(
                child: tasks.isEmpty
                    ? _EmptyColumn(active: active)
                    // Every card is laid out (not lazily built), so the drop
                    // position is right even for cards scrolled out of view.
                    : SingleChildScrollView(
                        key: _listKey,
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(
                          Insets.sm,
                          0,
                          Insets.sm,
                          Insets.sm,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, t) in tasks.indexed) ...[
                              _InsertLine(visible: _hover == i),
                              _DraggableCard(key: _keyFor(t.id), task: t),
                            ],
                            _InsertLine(visible: _hover == tasks.length),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({
    required this.status,
    required this.count,
    required this.onAdd,
  });
  final TaskStatus status;
  final int count;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final completed = status == TaskStatus.completed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Insets.md, Insets.sm, 4, Insets.sm),
      // Same height for every header, with or without the add button, and
      // room for a two-line title ("IN / PROGRESS") in narrow columns.
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            // Title and count take all the free width; the title only wraps
            // when it really doesn't fit.
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Tooltip(
                      message: completed
                          ? 'Finished in the last $boardCompletedDays days'
                          : status.label,
                      child: Text(
                        status.label.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                          color: completed
                              ? AppPalette.success
                              : g.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: context.text.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: g.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            if (!completed)
              IconButton(
                tooltip: 'Add to ${status.label}',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
              ),
          ],
        ),
      ),
    );
  }
}

/// Type a title, Enter adds it to this column (and stays open for the next);
/// Escape, or leaving the field empty, closes it.
class _QuickAdd extends ConsumerStatefulWidget {
  const _QuickAdd({required this.status, required this.onDone});
  final TaskStatus status;
  final VoidCallback onDone;

  @override
  ConsumerState<_QuickAdd> createState() => _QuickAddState();
}

class _QuickAddState extends ConsumerState<_QuickAdd> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _controller.text.trim().isEmpty) widget.onDone();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // One task per Enter, even if it's pressed twice quickly or held.
    if (_busy || _controller.text.trim().isEmpty) return;
    _busy = true;
    final env =
        ref.read(environmentFilterProvider).environment ??
        ref.read(settingsProvider).defaultCaptureEnvironment;
    final id = await TaskActions.of(
      context,
    ).create(context, _controller.text, env, status: widget.status);
    _busy = false;
    if (!mounted) return;
    // Added: clear for the next one. Failed: keep the text to retry. Either
    // way the field keeps focus (submitting would otherwise drop it).
    if (id != null) _controller.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onDone},
    child: TextField(
      key: Key('quick-add-${widget.status.name}'),
      controller: _controller,
      focusNode: _focus,
      autofocus: true,
      maxLength: 500,
      onSubmitted: (_) => _submit(),
      decoration: const InputDecoration(
        hintText: 'Title, then Enter',
        isDense: true,
        counterText: '',
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
    ),
  );
}

class _EmptyColumn extends StatelessWidget {
  const _EmptyColumn({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(Insets.md),
    child: Align(
      alignment: Alignment.topCenter,
      child: Text(
        active ? 'Drop here' : 'No tasks',
        textAlign: TextAlign.center,
        style: context.text.bodySmall?.copyWith(
          color: context.glass.textSecondary,
        ),
      ),
    ),
  );
}

class _InsertLine extends StatelessWidget {
  const _InsertLine({required this.visible});
  final bool visible;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: context.motion(Motion.fast),
    height: visible ? 3 : 0,
    margin: EdgeInsets.symmetric(vertical: visible ? 3 : 2),
    decoration: BoxDecoration(
      color: context.glass.accent,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

class _DraggableCard extends StatelessWidget {
  const _DraggableCard({super.key, required this.task});
  final Task task;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Draggable<Task>(
      data: task,
      // The drop position follows the pointer, not the card's corner.
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Transform.translate(
        offset: const Offset(-24, -16),
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(
            width: constraints.maxWidth,
            child: Opacity(opacity: 0.92, child: BoardCard(task: task)),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: BoardCard(task: task)),
      child: BoardCard(task: task),
    ),
  );
}

/// A compact task card for the board.
class BoardCard extends ConsumerWidget {
  const BoardCard({super.key, required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    final selected = ref.watch(selectedTaskProvider) == task.id;
    final progress = ref.watch(subtaskProgressProvider).value?[task.id];
    final showEnv = ref.watch(environmentFilterProvider).environment == null;
    final group = groupFor(task, now);
    final done = !task.status.isOpen;
    final blocked =
        !done &&
        (ref.watch(blockedIdsProvider).value?.contains(task.id) ?? false);

    final meta = <Widget>[
      if (task.dueAt != null && !done)
        Pill(
          icon: Icons.event_rounded,
          label: formats.due(task.dueAt!, hasTime: task.hasDueTime, now: now),
          color: switch (group) {
            TaskGroup.overdue => AppPalette.danger,
            TaskGroup.today => g.accent,
            _ => null,
          },
        ),
      if (blocked)
        Pill(
          icon: Icons.lock_clock_rounded,
          label: 'Blocked',
          color: AppPalette.warning,
          textColor: AppPalette.warningText(isDark: g.isDark),
        ),
      if (progress case (final d, final t) when t > 0)
        Pill(
          icon: Icons.checklist_rounded,
          label: '$d/$t',
          color: d == t ? AppPalette.success : null,
        ),
      if (task.recurrence != null)
        const Pill(icon: Icons.repeat_rounded, label: 'Repeats'),
      if (showEnv)
        Pill(
          label: task.environment.label,
          color: AppPalette.environment(task.environment),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Semantics(
        label: task.title,
        selected: selected,
        // Screen readers can move the card without dragging.
        customSemanticsActions: {
          for (final s in TaskStatus.board)
            if (s != task.status)
              CustomSemanticsAction(label: 'Move to ${s.label}'): () =>
                  TaskActions.of(context).moveOnBoard(task, s),
        },
        child: GlassCard(
          selected: selected,
          padding: const EdgeInsets.all(Insets.md),
          onTap: () => ref.read(selectedTaskProvider.notifier).select(task.id),
          onSecondaryTapDown: (d) =>
              showTaskMenu(context, task, d.globalPosition),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: PriorityDot(priority: task.priority, size: 8),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      task.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: done ? g.textSecondary : g.textPrimary,
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ],
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: meta),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
