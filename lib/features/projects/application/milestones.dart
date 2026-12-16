import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';
import '../../../services/logger.dart';

/// A project's milestones, live.
final projectMilestonesProvider = StreamProvider.autoDispose
    .family<List<Milestone>, String>(
      (ref, id) => ref.watch(projectRepositoryProvider).watchMilestones(id),
    );

/// Whether [m] is still to reach and its day is over at [today].
bool isMilestoneLate(Milestone m, DateTime today) {
  final due = m.dueDate?.toLocal();
  return m.completedAt == null &&
      due != null &&
      due.startOfDay.isBefore(today.startOfDay);
}

/// [all] as the dashboard lists them: the ones to reach first (soonest
/// date first, undated last, then by title), then the reached ones (most
/// recently reached first). Pure.
List<Milestone> milestonesInOrder(List<Milestone> all) {
  int byTitle(Milestone a, Milestone b) {
    final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  final open = [
    for (final m in all)
      if (m.completedAt == null) m,
  ];
  final reached = [
    for (final m in all)
      if (m.completedAt != null) m,
  ];
  open.sort((a, b) {
    final da = a.dueDate, db = b.dueDate;
    if (da != null && db != null) {
      final c = da.compareTo(db);
      return c != 0 ? c : byTitle(a, b);
    }
    if (da != null || db != null) return da != null ? -1 : 1;
    return byTitle(a, b);
  });
  reached.sort((a, b) {
    final c = b.completedAt!.compareTo(a.completedAt!);
    return c != 0 ? c : byTitle(a, b);
  });
  return [...open, ...reached];
}

/// Why a milestone with [title] can't be saved (said as is), or null.
String? milestoneProblem(String title) {
  final t = title.trim();
  if (t.isEmpty) return 'Give the milestone a name.';
  if (t.length > 200) {
    return 'That name is too long (${t.length} characters). Keep it '
        'under 200.';
  }
  return null;
}

/// User-facing milestone operations: each reports what happened (with Undo
/// where it makes sense) or an actionable error.
class MilestoneActions {
  MilestoneActions._(this._container, this._messenger);

  factory MilestoneActions.of(BuildContext context) => MilestoneActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  ProjectRepository get _repo => _container.read(projectRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('milestone action failed: $what', e, st);
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          "Couldn't $what: $e. Nothing was changed. Try again; if it keeps "
          'failing, restart Personal OS and check Settings → Data.',
        );
      }
      return null;
    }
  }

  void _gone(String title) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      '“$title” no longer exists, so nothing was changed.',
    );
  }

  /// Saves a new milestone on [projectId], or [editing] changed. True when
  /// saved (the editor closes); otherwise it said why.
  Future<bool> save(
    String projectId, {
    required String title,
    required DateTime? dueDate,
    Milestone? editing,
  }) async {
    final name = title.trim();
    final saved = await _guard('save it', () async {
      if (editing == null) {
        // (its project may have been deleted meanwhile)
        final p = await _repo.getProject(projectId);
        if (p == null || p.deletedAt != null) return false;
        await _repo.addMilestone(projectId, name, dueDate: dueDate);
        return true;
      }
      return _repo.editMilestone(editing.id, title: name, dueDate: dueDate);
    });
    if (saved == null) return false;
    if (!saved) {
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          editing == null
              ? 'This project no longer exists, so “$name” wasn’t added. '
                    'Close this.'
              : '“$name” no longer exists, so it wasn’t saved. Close this '
                    'and add it again if you still need it.',
        );
      }
      return false;
    }
    if (_messenger.mounted) {
      Toast.successOn(
        _messenger,
        editing == null ? 'Milestone added: “$name”.' : 'Saved “$name”.',
      );
    }
    return true;
  }

  /// Marks [m] reached, or to reach again. With Undo (a milestone reached
  /// again gets back the time it was reached).
  Future<void> setReached(Milestone m, {required bool reached}) async {
    final now = await _guard('find it', () => _repo.getMilestone(m.id));
    if (now == null) return _gone(m.title);
    if ((now.completedAt != null) == reached) return;
    final ok = await _guard(
      'change it',
      () => _repo.setMilestoneReached(m.id, reached ? DateTime.now() : null),
    );
    if (ok == null) return;
    if (!ok) return _gone(m.title);
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      reached
          ? 'Reached: “${now.title}”.'
          : '“${now.title}” is to reach again.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final back = await _guard(
            'undo that',
            () => _repo.setMilestoneReached(m.id, now.completedAt),
          );
          if (back == false) _gone(now.title);
        },
      ),
    );
  }

  /// Removes [m]. With Undo (it comes back as it was).
  Future<void> delete(Milestone m) async {
    final removed = await _guard<Milestone?>(
      'remove it',
      () => _repo.deleteMilestone(m.id),
    );
    // (null: it failed and said so, or it was already gone)
    if (removed == null) {
      final still = await _guard('find it', () => _repo.getMilestone(m.id));
      if (still == null) _gone(m.title);
      return;
    }
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Removed “${removed.title}”.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final back = await _guard(
            'undo that',
            () => _repo.restoreMilestone(removed),
          );
          if (back == false && _messenger.mounted) {
            Toast.errorOn(
              _messenger,
              'Its project no longer exists, so “${removed.title}” can’t '
              'be put back.',
            );
          }
        },
      ),
    );
  }
}
