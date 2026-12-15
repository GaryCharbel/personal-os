import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';

/// The Projects page's groups, in order: what's being worked on first.
const projectStatusOrder = [
  ProjectStatus.active,
  ProjectStatus.planning,
  ProjectStatus.onHold,
  ProjectStatus.completed,
  ProjectStatus.archived,
];

/// A project with its task numbers.
typedef ProjectEntry = ({Project project, ProjectProgress progress});

/// One status and its projects.
typedef ProjectGroup = ({ProjectStatus status, List<ProjectEntry> projects});

/// What the Projects page shows: its groups, and how many archived projects
/// are left out.
typedef ProjectsPage = ({List<ProjectGroup> groups, int archivedHidden});

/// Whether [p]'s deadline day is over at [today] while it's still open.
bool isPastDeadline(Project p, DateTime today) {
  final deadline = p.deadline?.toLocal();
  if (deadline == null) return false;
  if (p.status == ProjectStatus.completed ||
      p.status == ProjectStatus.archived) {
    return false;
  }
  return deadline.startOfDay.isBefore(today.startOfDay);
}

/// [projects] by status in [projectStatusOrder], each group by deadline
/// (soonest first, none last), then name; empty groups left out, and the
/// archived ones only with [showArchived]. Pure.
ProjectsPage projectsPageOf(
  List<Project> projects,
  Map<String, ProjectProgress> progress, {
  required bool showArchived,
}) {
  final by = <ProjectStatus, List<ProjectEntry>>{};
  var archivedHidden = 0;
  for (final p in projects) {
    if (p.deletedAt != null) continue;
    if (p.status == ProjectStatus.archived && !showArchived) {
      archivedHidden++;
      continue;
    }
    by.putIfAbsent(p.status, () => []).add((
      project: p,
      progress: progress[p.id] ?? ProjectProgress.empty,
    ));
  }
  for (final list in by.values) {
    list.sort((a, b) {
      final da = a.project.deadline, db = b.project.deadline;
      if (da != null && db != null) {
        final c = da.compareTo(db);
        if (c != 0) return c;
      } else if (da != null || db != null) {
        return da != null ? -1 : 1;
      }
      final c = a.project.name.toLowerCase().compareTo(
        b.project.name.toLowerCase(),
      );
      return c != 0 ? c : a.project.id.compareTo(b.project.id);
    });
  }
  return (
    groups: [
      for (final s in projectStatusOrder)
        if (by[s] case final list? when list.isNotEmpty)
          (status: s, projects: list),
    ],
    archivedHidden: archivedHidden,
  );
}

/// Whether the Projects page lists archived projects too.
class ShowArchivedProjects extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final showArchivedProjectsProvider =
    NotifierProvider<ShowArchivedProjects, bool>(ShowArchivedProjects.new);

/// Every project in the current Work/Personal view, archived included.
final projectsListProvider = StreamProvider.autoDispose<List<Project>>(
  (ref) => ref
      .watch(projectRepositoryProvider)
      .watchAll(
        environment: ref.watch(environmentFilterProvider).environment,
        includeArchived: true,
      ),
);

/// projectId → task numbers, live (overdue follows the clock).
final projectProgressProvider =
    StreamProvider.autoDispose<Map<String, ProjectProgress>>(
      (ref) => ref
          .watch(projectRepositoryProvider)
          .watchProgress(now: ref.watch(nowProvider)),
    );

/// The Projects page, live: once both the projects and their task numbers
/// are in (a project never shows "No tasks yet" while they load), and an
/// error in either is the page's error.
final projectsPageProvider = Provider.autoDispose<AsyncValue<ProjectsPage>>((
  ref,
) {
  final progress = ref.watch(projectProgressProvider);
  final showArchived = ref.watch(showArchivedProjectsProvider);
  final list = ref.watch(projectsListProvider);
  if (!progress.hasValue) {
    return progress.hasError
        ? AsyncError(progress.error!, progress.stackTrace!)
        : const AsyncLoading();
  }
  return list.whenData(
    (list) => projectsPageOf(list, progress.value!, showArchived: showArchived),
  );
});
