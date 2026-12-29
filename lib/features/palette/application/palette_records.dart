import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/sections.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/search_repository.dart';
import '../../habits/application/habits.dart';
import '../../notes/application/notes.dart';
import '../../tasks/application/task_list.dart';
import 'palette.dart';

/// A task's line of context: its project, then when it's due (or that it's
/// done), or its status when it has neither project nor due date.
String taskDetail({
  required TaskStatus status,
  String? projectName,
  DateTime? dueAt,
  bool hasDueTime = false,
  required DateFormats formats,
  required DateTime today,
}) {
  final when = status == TaskStatus.completed
      ? 'Done'
      : dueAt != null
      ? 'Due ${formats.due(dueAt, hasTime: hasDueTime, now: today)}'
      : null;
  return [
    if (projectName != null) projectName else if (when == null) status.label,
    when ?? (projectName == null ? 'No due date' : null),
  ].nonNulls.join(' · ');
}

/// A project's line of context: its status, and its deadline if it has one.
String projectDetail({
  required ProjectStatus status,
  DateTime? deadline,
  required DateFormats formats,
  required DateTime today,
}) => [
  status.label,
  if (deadline != null) 'Due ${formats.relativeDay(deadline, now: today)}',
].join(' · ');

/// The icon of the page a kind of record lives on.
IconData _iconOf(String sectionId) =>
    appSections.firstWhere((s) => s.id == sectionId).icon;

/// [hit] as a palette row; Enter opens its details on the Tasks page.
PaletteItem taskItem(TaskHit hit, DateFormats formats, DateTime today) {
  final t = hit.task;
  return PaletteItem(
    id: 'task:${t.id}',
    kind: PaletteKind.task,
    label: t.title,
    icon: _iconOf('tasks'),
    side: t.environment,
    done: t.status == TaskStatus.completed,
    changedAt: t.updatedAt,
    detail: taskDetail(
      status: t.status,
      projectName: hit.projectName,
      dueAt: t.dueAt,
      hasDueTime: t.hasDueTime,
      formats: formats,
      today: today,
    ),
    run: (ctx) {
      ctx.router.go('/tasks');
      ProviderScope.containerOf(
        ctx.context,
        listen: false,
      ).read(selectedTaskProvider.notifier).select(t.id);
    },
  );
}

/// [p] as a palette row; Enter opens its dashboard.
PaletteItem projectItem(Project p, DateFormats formats, DateTime today) =>
    PaletteItem(
      id: 'project:${p.id}',
      kind: PaletteKind.project,
      label: p.name,
      icon: _iconOf('projects'),
      side: p.environment,
      done: p.status == ProjectStatus.completed,
      changedAt: p.updatedAt,
      detail: projectDetail(
        status: p.status,
        deadline: p.deadline,
        formats: formats,
        today: today,
      ),
      run: (ctx) => ctx.router.go(
        Uri(path: '/projects', queryParameters: {'id': p.id}).toString(),
      ),
    );

/// [n] as a palette row, named as on its card; Enter opens it to read on
/// the Notes page. An untitled one is also found by the start of its text,
/// as far as the search looks ([SearchRepository.untitledReach]).
PaletteItem noteItem(Note n, DateFormats formats, DateTime today) {
  final preview = notePreview(n, maxLines: 1);
  return PaletteItem(
    keywords: [
      if (n.title.trim().isEmpty)
        String.fromCharCodes(n.body.runes.take(SearchRepository.untitledReach)),
    ],
    id: 'note:${n.id}',
    kind: PaletteKind.note,
    label: noteHeading(n),
    icon: _iconOf('notes'),
    side: n.environment,
    changedAt: n.updatedAt,
    detail: preview.isNotEmpty ? preview : editedLabel(n, formats, today),
    run: (ctx) => ctx.router.go(
      Uri(path: '/notes', queryParameters: {'id': n.id}).toString(),
    ),
  );
}

/// [h] as a palette row; Enter opens its page.
PaletteItem habitItem(Habit h) => PaletteItem(
  id: 'habit:${h.id}',
  kind: PaletteKind.habit,
  label: h.name,
  icon: _iconOf('habits'),
  side: h.environment,
  changedAt: h.updatedAt,
  detail: scheduleLabel(h),
  run: (ctx) => ctx.router.go(
    Uri(path: '/habits', queryParameters: {'id': h.id}).toString(),
  ),
);

/// The tasks, projects, notes and habits whose names may match [query], on
/// the side the Work/Personal toggle shows: the candidates, which the
/// palette ranks as the query changes. One query per kind; none, and no
/// result, for a blank query.
final paletteRecordsProvider = FutureProvider.autoDispose
    .family<List<PaletteItem>, String>((ref, query) async {
      if (query.trim().isEmpty) return const [];
      final env = ref.watch(environmentFilterProvider).environment;
      final formats = ref.watch(dateFormatsProvider);
      final today = ref.watch(todayProvider);
      final search = ref.watch(searchRepositoryProvider);
      final (tasks, projects, notes, habits) = await (
        search.findTasks(query, environment: env),
        search.findProjects(query, environment: env),
        search.findNotes(query, environment: env),
        search.findHabits(query, environment: env),
      ).wait;
      return [
        for (final t in tasks) taskItem(t, formats, today),
        for (final p in projects) projectItem(p, formats, today),
        for (final n in notes) noteItem(n, formats, today),
        for (final h in habits) habitItem(h),
      ];
    });
