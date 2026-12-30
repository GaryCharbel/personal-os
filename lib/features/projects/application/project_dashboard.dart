import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';

/// One project, live (null once it's gone).
final projectProvider = StreamProvider.autoDispose.family<Project?, String>(
  (ref, id) => ref.watch(projectRepositoryProvider).watchProject(id),
);

/// How many of a project's open tasks its dashboard lists.
const dashboardTaskLimit = 50;

/// A project's open tasks, soonest deadline first.
final projectOpenTasksProvider = StreamProvider.autoDispose
    .family<List<Task>, String>(
      (ref, id) => ref
          .watch(taskRepositoryProvider)
          .watch(
            TaskQuery(
              projectId: id,
              statuses: {
                for (final s in TaskStatus.values)
                  if (s.isOpen) s,
              },
              sort: TaskSort.deadline,
              limit: dashboardTaskLimit,
            ),
          ),
    );

/// How many history entries a project's dashboard lists.
const dashboardActivityLimit = 30;

/// What happened to a project and its tasks, newest first.
final projectActivityProvider = StreamProvider.autoDispose
    .family<List<ActivityLog>, String>(
      (ref, id) => ref
          .watch(activityRepositoryProvider)
          .watchForProject(id, limit: dashboardActivityLimit),
    );

/// A history entry as a sentence: "Task “Copy”: completed", "Project
/// created", "Status → On Hold", "Milestone added: Beta", "Note “Plan”:
/// linked", "Event “Kickoff”: unlinked". Pure.
String activityLine(ActivityLog a) {
  String cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
  if (a.entityType == EntityType.task) {
    return a.details.isEmpty
        ? 'A task: ${a.action}'
        : 'Task “${a.details}”: ${a.action}';
  }
  if (a.entityType == EntityType.note) {
    return a.details.isEmpty
        ? 'A note: ${a.action}'
        : 'Note “${a.details}”: ${a.action}';
  }
  if (a.entityType == EntityType.event) {
    return a.details.isEmpty
        ? 'An event: ${a.action}'
        : 'Event “${a.details}”: ${a.action}';
  }
  if (a.entityType != EntityType.project) {
    return a.details.isEmpty ? cap(a.action) : '${cap(a.action)}: ${a.details}';
  }
  if (a.action.startsWith('milestone') && a.details.isNotEmpty) {
    return '${cap(a.action)}: ${a.details}';
  }
  if (a.action.startsWith('status') || a.action.startsWith('moved')) {
    return cap(a.action);
  }
  return 'Project ${a.action}';
}

/// A project's tags, by name.
final projectTagsProvider = StreamProvider.autoDispose
    .family<List<Tag>, String>(
      (ref, id) => ref.watch(projectRepositoryProvider).watchProjectTags(id),
    );

/// The longest tag the app takes (as on tasks).
const maxTagLength = 50;
