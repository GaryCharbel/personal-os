import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/common.dart';
import '../../../../data/db/app_database.dart';
import '../../../../data/repositories/task_repository.dart';
import '../../application/task_list.dart';

/// Menu value meaning "no filter": Flutter's popup menus treat a null value
/// as a cancelled menu, so null can't stand for "all".
const _all = '\u0000all';

/// Search, filters and sorting for the task list. Wraps onto a second line
/// on narrow windows instead of scrolling sideways.
class TaskFilterBar extends ConsumerStatefulWidget {
  const TaskFilterBar({super.key});

  @override
  ConsumerState<TaskFilterBar> createState() => _TaskFilterBarState();
}

class _TaskFilterBarState extends ConsumerState<TaskFilterBar> {
  final _search = TextEditingController();
  Timer? _debounce;

  /// The search this field last sent, to tell its own updates apart from
  /// outside ones (e.g. "Clear filters" in the empty state).
  String _sent = '';

  @override
  void initState() {
    super.initState();
    _sent = _search.text = ref.read(taskFiltersProvider).search;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      _sent = value;
      ref
          .read(taskFiltersProvider.notifier)
          .update((f) => f.copyWith(search: value));
    });
  }

  @override
  Widget build(BuildContext context) {
    // The search was changed from outside this field: show it, and drop any
    // pending keystrokes so they can't bring the old text back.
    ref.listen(taskFiltersProvider.select((f) => f.search), (_, next) {
      if (next == _sent) return;
      _debounce?.cancel();
      _sent = next;
      if (_search.text != next) _search.text = next;
    });
    final f = ref.watch(taskFiltersProvider);
    // Only the list has a sort order of its own choosing; the calendar and
    // timeline are date windows already; the board has a Completed column.
    final view = ref.watch(taskViewProvider);
    final board = view == TaskView.board;
    final showSort = view == TaskView.list;
    final showDateWindow = view == TaskView.list || view == TaskView.board;
    // Only filters visible in this view count (the date window stays set but
    // hidden on the calendar and timeline, which are date windows already).
    final narrowed =
        f.search.trim().isNotEmpty ||
        f.priorities.isNotEmpty ||
        f.category != null ||
        f.projectId != null ||
        (showDateWindow && f.due != DuePreset.any);
    final ctrl = ref.read(taskFiltersProvider.notifier);
    final env = ref.watch(environmentFilterProvider).environment;
    final projectsAsync = ref.watch(projectsInProvider(env));
    final categoriesAsync = ref.watch(categoriesInProvider(env));
    final projects = projectsAsync.value ?? const <Project>[];
    final categories = categoriesAsync.value ?? const <String>[];

    // A project or category from the other environment doesn't apply after
    // switching the view: drop it (once the lists have loaded) rather than
    // showing an empty list.
    if (projectsAsync.hasValue &&
        f.projectId != null &&
        !projects.any((p) => p.id == f.projectId)) {
      Future.microtask(
        () => ctrl.update((x) => x.copyWith(projectId: () => null)),
      );
    }
    if (categoriesAsync.hasValue &&
        f.category != null &&
        !categories.contains(f.category)) {
      Future.microtask(
        () => ctrl.update((x) => x.copyWith(category: () => null)),
      );
    }

    return Wrap(
      spacing: Insets.sm,
      runSpacing: Insets.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 220,
          height: 36,
          child: TextField(
            key: const Key('task-search'),
            controller: _search,
            onChanged: _onSearch,
            style: context.text.bodyMedium,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search tasks',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: f.search.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        _search.clear();
                        _onSearch('');
                      },
                    ),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ),
        _MenuFilter<Object>(
          icon: Icons.flag_rounded,
          label: f.priorities.isEmpty
              ? 'Priority'
              : f.priorities.length == 1
              ? f.priorities.first.label
              : '${f.priorities.length} priorities',
          active: f.priorities.isNotEmpty,
          tooltip: 'Show only some priorities',
          items: [
            for (final p in Priority.values)
              CheckedPopupMenuItem(
                value: p,
                checked: f.priorities.contains(p),
                child: Row(
                  children: [
                    PriorityDot(priority: p),
                    const SizedBox(width: Insets.sm),
                    Text(p.label),
                  ],
                ),
              ),
            if (f.priorities.isNotEmpty) ...[
              const PopupMenuDivider(),
              const PopupMenuItem(value: _all, child: Text('All priorities')),
            ],
          ],
          onSelected: (p) => ctrl.update((x) {
            if (p is! Priority) return x.copyWith(priorities: const {});
            final next = {...x.priorities};
            next.contains(p) ? next.remove(p) : next.add(p);
            return x.copyWith(priorities: next);
          }),
        ),
        if (showDateWindow)
          _MenuFilter<DuePreset>(
            icon: Icons.event_rounded,
            label: f.due == DuePreset.any ? 'Date' : f.due.label,
            active: f.due != DuePreset.any,
            tooltip: 'Show tasks due in a window',
            items: [
              for (final d in DuePreset.values)
                CheckedPopupMenuItem(
                  value: d,
                  checked: f.due == d,
                  child: Text(d.label),
                ),
            ],
            onSelected: (d) => ctrl.update((x) => x.copyWith(due: d)),
          ),
        _MenuFilter<String>(
          icon: Icons.folder_rounded,
          label: f.projectId == null
              ? 'Project'
              : projects
                        .where((p) => p.id == f.projectId)
                        .map((p) => p.name)
                        .firstOrNull ??
                    'Project',
          active: f.projectId != null,
          tooltip: projects.isEmpty
              ? 'No projects yet: create one from a task’s details'
              : 'Show one project',
          enabled: projects.isNotEmpty,
          items: [
            const PopupMenuItem(value: _all, child: Text('All projects')),
            for (final p in projects)
              CheckedPopupMenuItem(
                value: p.id,
                checked: f.projectId == p.id,
                child: Text(p.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onSelected: (id) => ctrl.update(
            (x) => x.copyWith(projectId: () => id == _all ? null : id),
          ),
        ),
        _MenuFilter<String>(
          icon: Icons.category_rounded,
          label: f.category ?? 'Category',
          active: f.category != null,
          tooltip: categories.isEmpty
              ? 'No categories yet: set one in a task’s details'
              : 'Show one category',
          enabled: categories.isNotEmpty,
          items: [
            const PopupMenuItem(value: _all, child: Text('All categories')),
            for (final c in categories)
              CheckedPopupMenuItem(
                value: c,
                checked: f.category == c,
                child: Text(c, overflow: TextOverflow.ellipsis),
              ),
          ],
          onSelected: (c) => ctrl.update(
            (x) => x.copyWith(category: () => c == _all ? null : c),
          ),
        ),
        if (showSort)
          _MenuFilter<TaskSort>(
            icon: Icons.sort_rounded,
            label: 'Sort: ${f.sort.label}',
            active: false,
            tooltip: 'Order within each section',
            items: [
              for (final s in TaskSort.values)
                CheckedPopupMenuItem(
                  value: s,
                  checked: f.sort == s,
                  child: Text(s.label),
                ),
            ],
            onSelected: (s) => ctrl.update((x) => x.copyWith(sort: s)),
          ),
        if (!board)
          _ToggleFilter(
            key: const Key('show-completed'),
            label: 'Completed',
            tooltip: 'Also show finished tasks',
            on: f.showCompleted,
            onChanged: (v) => ctrl.update((x) => x.copyWith(showCompleted: v)),
          ),
        if (narrowed)
          TextButton.icon(
            onPressed: () {
              _debounce?.cancel();
              _search.clear();
              // Leave a hidden date window as it was.
              final keepDue = showDateWindow ? DuePreset.any : f.due;
              ctrl.clear();
              if (keepDue != DuePreset.any) {
                ctrl.update((x) => x.copyWith(due: keepDue));
              }
            },
            icon: const Icon(Icons.filter_alt_off_rounded, size: 18),
            label: const Text('Clear filters'),
          ),
      ],
    );
  }
}

/// A chip that opens a menu of choices.
class _MenuFilter<T> extends StatelessWidget {
  const _MenuFilter({
    required this.icon,
    required this.label,
    required this.active,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final bool active;
  final String tooltip;
  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      tooltip: tooltip,
      enabled: enabled,
      itemBuilder: (_) => items,
      onSelected: onSelected,
      // The focus and hover highlight follow the pill's rounded corners.
      borderRadius: BorderRadius.circular(Radii.sm),
      child: _FilterPill(
        icon: icon,
        label: label,
        active: active,
        enabled: enabled,
        trailing: Icons.expand_more_rounded,
      ),
    );
  }
}

/// A filter that is simply on or off (e.g. "Completed"): the same pill as
/// the menus beside it, with a tick when on. Space or Enter toggles it.
class _ToggleFilter extends StatelessWidget {
  const _ToggleFilter({
    super.key,
    required this.label,
    required this.tooltip,
    required this.on,
    required this.onChanged,
  });

  final String label;
  final String tooltip;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    void toggle() => onChanged(!on);
    return Tooltip(
      message: tooltip,
      // One node: a button that is toggled on or off, named by its label,
      // with the InkWell's tap and focus.
      child: Semantics(
        container: true,
        button: true,
        toggled: on,
        // The same InkWell focus and hover as the menu pills (a
        // PopupMenuButton is an InkWell round its child).
        child: InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(Radii.sm),
          child: _FilterPill(
            icon: on ? Icons.check_circle_rounded : Icons.circle_outlined,
            label: label,
            active: on,
          ),
        ),
      ),
    );
  }
}

/// The look shared by the filter controls: a glass pill with an icon and a
/// label, tinted and outlined in the accent when the filter is active.
///
/// The label, icons and dot stay in the text colour: accent on the accent
/// tint is hard to read (pale blue on pale blue in the light theme, and
/// worse for a cyan or amber accent). An active menu says it's on by its
/// label (the chosen value in place of the filter's name) and a dot before
/// its chevron; a toggle by its tick. The tint and border only add to that.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.icon,
    required this.label,
    required this.active,
    this.enabled = true,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;

  /// The menu chevron; null for a toggle.
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    // Icons, dot and chevron: the label's colour when on, muted when off.
    final color = active ? g.textPrimary : g.textSecondary;
    // Focused (by keyboard: the pill's InkWell holds the focus): the same
    // outline as the buttons, just outside the pill's edge.
    final focused = Focus.maybeOf(context)?.hasPrimaryFocus ?? false;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: Insets.md),
      foregroundDecoration: focused
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(
                color: g.focusRing,
                width: 2,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            )
          : null,
      decoration: BoxDecoration(
        color: active ? g.accent.withValues(alpha: 0.14) : g.surface,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(
          color: active ? g.accent.withValues(alpha: 0.4) : g.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: enabled ? color : g.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelLarge?.copyWith(
                color: enabled
                    ? g.textPrimary
                    : g.textSecondary.withValues(alpha: 0.5),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (trailing != null && active) ...[
            const SizedBox(width: 6),
            Container(
              key: const Key('filter-active-dot'),
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ],
          if (trailing != null) ...[
            const SizedBox(width: 2),
            Icon(trailing, size: 16, color: color),
          ],
        ],
      ),
    );
  }
}
