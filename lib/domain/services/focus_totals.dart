/// Focus time added up: in all, by side, by day, by task and by project.
/// Pure: it only looks at the sessions it is given.
library;

import '../models/enums.dart';

/// One finished focus session, with only what adding it up needs.
class FocusSlice {
  const FocusSlice({
    required this.startedAt,
    required this.focused,
    required this.environment,
    this.taskId,
    this.taskTitle,
    this.taskDeleted = false,
    this.projectId,
    this.projectName,
    this.projectDeleted = false,
  });

  final DateTime startedAt;

  /// Focused time, pauses left out.
  final Duration focused;

  /// The side it was started on.
  final LifeEnvironment environment;

  /// Its task and that task's title now; null without a task, or once the
  /// task was deleted for good.
  final String? taskId;
  final String? taskTitle;

  /// The task is in the archive (soft-deleted).
  final bool taskDeleted;

  /// The project its task was in when it started, as for the task.
  final String? projectId;
  final String? projectName;
  final bool projectDeleted;
}

/// What a [FocusShare] stands for.
enum FocusShareKind {
  /// One task or project.
  named,

  /// Everything whose task or project is in the archive.
  deleted,

  /// Everything without a task or project.
  none,
}

/// The time that went to one task or project ([name] is null unless
/// [kind] is [FocusShareKind.named]).
typedef FocusShare = ({FocusShareKind kind, String? name, Duration focused});

/// What a day or a week of focus adds up to.
class FocusTotals {
  const FocusTotals({
    required this.total,
    required this.work,
    required this.personal,
    required this.byDay,
    required this.byTask,
    required this.byProject,
  });

  final Duration total;
  final Duration work;
  final Duration personal;

  /// Time per local day (its midnight), only days with a session.
  final Map<DateTime, Duration> byDay;

  /// Most time first.
  final List<FocusShare> byTask;
  final List<FocusShare> byProject;

  bool get isEmpty => total == Duration.zero;
}

/// Adds [slices] up. The sums are exact: cutting to whole minutes is left
/// to whoever shows them, so three sessions of 1m 40s make 5m, not 3m. A
/// session counts for the local day it started, also when it crosses
/// midnight.
FocusTotals focusTotals(List<FocusSlice> slices) {
  var work = Duration.zero;
  var personal = Duration.zero;
  final byDay = <DateTime, Duration>{};
  for (final s in slices) {
    if (s.environment == LifeEnvironment.work) {
      work += s.focused;
    } else {
      personal += s.focused;
    }
    // By calendar date: a day with a clock change isn't 24 hours long.
    final at = s.startedAt.toLocal();
    final day = DateTime(at.year, at.month, at.day);
    byDay[day] = (byDay[day] ?? Duration.zero) + s.focused;
  }
  return FocusTotals(
    total: work + personal,
    work: work,
    personal: personal,
    byDay: byDay,
    byTask: _shares(slices, (s) => (s.taskId, s.taskTitle, s.taskDeleted)),
    byProject: _shares(
      slices,
      (s) => (s.projectId, s.projectName, s.projectDeleted),
    ),
  );
}

/// [slices] grouped by what [of] gives (an id, its name, whether it's
/// deleted), most time first; on a tie by name, with the deleted ones and
/// those without any last.
List<FocusShare> _shares(
  List<FocusSlice> slices,
  (String?, String?, bool) Function(FocusSlice) of,
) {
  final groups = <(FocusShareKind, String?), FocusShare>{};
  for (final s in slices) {
    final (id, name, deleted) = of(s);
    final kind = id == null || name == null
        ? FocusShareKind.none
        : deleted
        ? FocusShareKind.deleted
        : FocusShareKind.named;
    final named = kind == FocusShareKind.named;
    final key = (kind, named ? id : null);
    groups[key] = (
      kind: kind,
      name: named ? name : null,
      focused: (groups[key]?.focused ?? Duration.zero) + s.focused,
    );
  }
  return groups.values.toList()..sort((a, b) {
    final time = b.focused.compareTo(a.focused);
    if (time != 0) return time;
    final kind = a.kind.index.compareTo(b.kind.index);
    if (kind != 0) return kind;
    return (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase());
  });
}
