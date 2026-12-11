import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../domain/services/capture_parser.dart';
import '../../../domain/services/category_suggester.dart';
import '../../../services/logger.dart';
import '../../tasks/application/task_actions.dart';
import '../../tasks/application/task_list.dart';

/// The environment new captures go to when the text doesn't say: the
/// current view, else the default from Settings.
final captureEnvironmentProvider = Provider<LifeEnvironment>(
  (ref) =>
      ref.watch(environmentFilterProvider).environment ??
      ref.watch(settingsProvider.select((s) => s.defaultCaptureEnvironment)),
);

/// Categories in use per environment, with counts (for suggestions).
final categoryUsageProvider = StreamProvider.autoDispose
    .family<List<CategoryUsage>, LifeEnvironment>(
      (ref, env) => ref.watch(taskRepositoryProvider).watchCategoryUsage(env),
    );

/// The offline interpreter, knowing the user's projects (so "Acme" in the
/// text links the project) and date format.
final captureParserProvider = Provider<CaptureParser>((ref) {
  final projects = ref.watch(projectsByIdProvider).value?.values ?? const [];
  return CaptureParser(
    projects: [
      for (final p in projects)
        ProjectHint(id: p.id, name: p.name, environment: p.environment),
    ],
    monthFirst: !ref.watch(settingsProvider.select((s) => s.dayFirst)),
    defaultEnvironment: ref.watch(captureEnvironmentProvider),
  );
});

/// The task's title, or '' when the text was only details ("tomorrow 3pm").
String captureTitle(ParsedCapture c) => c.untitled ? '' : c.title.trim();

/// Saves a confirmed capture. Like TaskActions, it reports through the
/// app-level messenger (the dialog closes right after).
class CaptureActions {
  CaptureActions._(this._container, this._messenger, this._router);

  factory CaptureActions.of(BuildContext context) => CaptureActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
    GoRouter.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;
  final GoRouter _router;

  /// Creates the task the capture describes. Returns its id, or null (with
  /// an actionable message) if it couldn't be saved.
  Future<String?> saveAsTask(ParsedCapture c, {String? category}) async {
    final title = captureTitle(c);
    if (title.isEmpty) return null;
    final LifeEnvironment env =
        c.environment ?? _container.read(captureEnvironmentProvider);
    final now = DateTime.now();
    final due = c.dateTime(now);
    try {
      final tags = _container.read(tagRepositoryProvider);
      final tagIds = [
        for (final name in c.tags) (await tags.getOrCreate(name, env)).id,
      ];
      // A project from the other environment can't hold this task.
      final projects = _container.read(projectsByIdProvider).value ?? const {};
      final project = c.projectId == null ? null : projects[c.projectId];
      final id = await _container
          .read(taskRepositoryProvider)
          .create(
            title: title,
            environment: env,
            priority: c.priority ?? Priority.none,
            dueAt: due,
            hasDueTime: c.hasTime,
            estimatedMinutes: c.durationMinutes,
            recurrence: c.recurrence,
            category: category,
            projectId: project?.environment == env ? project!.id : null,
            tagIds: tagIds,
          );
      // Say where it went when the current view wouldn't show it, so it
      // never seems lost.
      final view = _container.read(environmentFilterProvider);
      final otherEnv = !view.matches(env);
      final filtered = !otherEnv && await hiddenByTaskFilters(_container, id);
      if (!_messenger.mounted) return id;
      Toast.successOn(
        _messenger,
        otherEnv
            ? 'Added “$title” to ${env.label}. You’re viewing '
                  '${view.label}; Open switches to it.'
            : filtered
            ? 'Added “$title”. It’s hidden by the current filters; clear '
                  'them to see it.'
            : 'Added “$title”.',
        action: SnackBarAction(
          label: 'Open',
          onPressed: () {
            if (otherEnv) {
              _container
                  .read(environmentFilterProvider.notifier)
                  .set(EnvironmentFilter.values.byName(env.name));
            }
            _container.read(selectedTaskProvider.notifier).select(id);
            _router.go('/tasks');
          },
        ),
      );
      return id;
    } on Object catch (e, st) {
      log.error('saving capture failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't add “$title”: $e. Nothing was saved; try again.",
      );
      return null;
    }
  }
}
