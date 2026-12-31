import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/services/focus_clock.dart';
import '../../domain/services/focus_totals.dart';
import '../db/app_database.dart';

/// A focus session with what the screens show beside it: its task's title
/// (and whether that task was deleted), and, while it's open and paused,
/// since when.
class FocusEntry {
  const FocusEntry({
    required this.session,
    this.taskTitle,
    this.taskDeleted = false,
    this.pausedAt,
  });

  final FocusSession session;

  /// The linked task's title; null when the session has no task.
  final String? taskTitle;

  /// The linked task was deleted (not yet for good).
  final bool taskDeleted;

  /// When the open session was paused; null while it runs (or once ended).
  final DateTime? pausedAt;

  bool get paused => pausedAt != null;

  /// Focused time at [now] (see [focusedTime]).
  Duration focusedAt(DateTime now) => focusedTime(
    startedAt: session.startedAt,
    endedAt: session.endedAt,
    pausedSeconds: session.pausedSeconds,
    pausedAt: pausedAt,
    now: now,
  );

  /// When its block reaches its length (see [blockEndsAt]): null for a
  /// stopwatch, while paused and once stopped.
  DateTime? get blockEnd => blockEndsAt(
    mode: session.mode,
    plannedMinutes: session.plannedMinutes,
    startedAt: session.startedAt,
    pausedSeconds: session.pausedSeconds,
    pausedAt: pausedAt,
    endedAt: session.endedAt,
  );

  /// When it was last known to be running (for recovery at launch).
  DateTime get lastActive => lastActivity(
    startedAt: session.startedAt,
    updatedAt: session.updatedAt,
    pausedAt: pausedAt,
  );
}

/// What stopping a session did.
enum FocusStopOutcome {
  /// Saved with its end.
  kept,

  /// Under [minimumFocus]: removed.
  thrownAway,
}

/// What a pause, resume or interruption did.
enum FocusChange {
  done,

  /// Already so (a second click): nothing to say.
  repeat,

  /// The session has ended meanwhile.
  ended,
}

/// What stopping a session did, with what Undo needs to put it back.
class FocusStopResult {
  const FocusStopResult({
    required this.outcome,
    required this.focused,
    required this.before,
    this.pausedAt,
  });

  final FocusStopOutcome outcome;
  final Duration focused;

  /// The session as it was just before the stop, and its pause.
  final FocusSession before;
  final DateTime? pausedAt;
}

/// Starting a block with a length outside [customMinutesRange].
class FocusLengthInvalid implements Exception {
  const FocusLengthInvalid();

  @override
  String toString() =>
      'A custom session runs ${customMinutesRange.min} to '
      '${customMinutesRange.max} minutes. Change the length, then start.';
}

/// Starting a session on a task that was deleted meanwhile.
class FocusTaskGone implements Exception {
  const FocusTaskGone();

  @override
  String toString() =>
      'That task was deleted. Pick another or focus without a task.';
}

/// Starting a session while another is still open. The message says what
/// to do.
class FocusAlreadyRunning implements Exception {
  const FocusAlreadyRunning();

  @override
  String toString() =>
      'A focus session is already running. Stop it first (on the Focus '
      'page, or with Ctrl+Shift+F), then start the new one.';
}

/// Focus sessions. At most one is open (no end) at a time; a session's
/// "paused since" lives in the settings table under [pausedKey] (no schema
/// change), and its `updatedAt` doubles as a last-alive stamp, refreshed
/// about once a minute while it runs ([heartbeat]), so a session left open
/// by a quit or a crash can be ended where it really stopped.
class FocusRepository {
  FocusRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Settings key holding the open session's pause: `{"session", "at"}`.
  static const pausedKey = 'focus.pausedAt';

  $FocusSessionsTable get _f => _db.focusSessions;

  /// The instant [_clock] gives, cut to whole seconds (what the database
  /// keeps), so a value read back equals the one written.
  DateTime _now() {
    final n = _clock();
    return DateTime.fromMillisecondsSinceEpoch(
      n.millisecondsSinceEpoch - n.millisecondsSinceEpoch % 1000,
    );
  }

  // ------------------------------------------------------------ reading

  JoinedSelectStatement<HasResultSet, dynamic> _withTaskAndPause(
    SimpleSelectStatement<$FocusSessionsTable, FocusSession> from,
  ) => from.join([
    leftOuterJoin(_db.tasks, _db.tasks.id.equalsExp(_f.taskId)),
    leftOuterJoin(_db.settings, _db.settings.key.equals(pausedKey)),
  ]);

  FocusEntry _entry(TypedResult row) {
    final s = row.readTable(_f);
    final task = row.readTableOrNull(_db.tasks);
    final pause = row.readTableOrNull(_db.settings);
    return FocusEntry(
      session: s,
      taskTitle: task?.title,
      taskDeleted: task?.deletedAt != null,
      pausedAt: s.endedAt == null ? _pausedAtOf(pause?.value, s.id) : null,
    );
  }

  /// The pause stored in [json] when it belongs to session [id].
  static DateTime? _pausedAtOf(String? json, String id) {
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      if (m['session'] != id) return null;
      return DateTime.fromMillisecondsSinceEpoch(m['at'] as int);
    } on Object {
      return null; // a damaged value reads as "not paused"
    }
  }

  SimpleSelectStatement<$FocusSessionsTable, FocusSession> _open() =>
      _db.select(_f)
        ..where((f) => f.endedAt.isNull())
        ..orderBy([(f) => OrderingTerm.desc(f.startedAt)])
        ..limit(1);

  /// The open session, if any.
  Future<FocusEntry?> running() async {
    final row = await _withTaskAndPause(_open()).getSingleOrNull();
    return row == null ? null : _entry(row);
  }

  /// The open session, live (pausing, resuming and interruptions show).
  Stream<FocusEntry?> watchRunning() => _withTaskAndPause(
    _open(),
  ).watchSingleOrNull().map((row) => row == null ? null : _entry(row));

  /// Finished sessions started on local [day] (a session crossing midnight
  /// belongs to the day it started), latest first; only [environment]'s
  /// when given.
  Stream<List<FocusEntry>> watchDay(
    DateTime day, {
    LifeEnvironment? environment,
  }) {
    final from = DateTime(day.year, day.month, day.day);
    final to = DateTime(day.year, day.month, day.day + 1);
    final s = _db.select(_f)
      ..where(
        (f) =>
            f.endedAt.isNotNull() &
            f.startedAt.isBiggerOrEqualValue(from) &
            f.startedAt.isSmallerThanValue(to),
      )
      ..orderBy([(f) => OrderingTerm.desc(f.startedAt)]);
    if (environment != null) {
      s.where((f) => f.environment.equalsValue(environment));
    }
    return _withTaskAndPause(
      s,
    ).watch().map((rows) => [for (final r in rows) _entry(r)]);
  }

  /// Finished sessions started in [from] (inclusive) to [to] (exclusive),
  /// for adding up: a session crossing [to] counts whole, as in [watchDay].
  /// Only [environment]'s when given. A deleted task or project is marked so;
  /// once deleted for good it is null.
  Stream<List<FocusSlice>> watchBetween(
    DateTime from,
    DateTime to, {
    LifeEnvironment? environment,
  }) {
    final t = _db.tasks;
    final p = _db.projects;
    final q =
        _db.selectOnly(_f).join([
            leftOuterJoin(t, t.id.equalsExp(_f.taskId), useColumns: false),
            leftOuterJoin(p, p.id.equalsExp(_f.projectId), useColumns: false),
          ])
          ..addColumns([
            _f.startedAt,
            _f.endedAt,
            _f.pausedSeconds,
            _f.environment,
            t.id,
            t.title,
            t.deletedAt,
            p.id,
            p.name,
            p.deletedAt,
          ])
          ..where(
            _f.endedAt.isNotNull() &
                _f.startedAt.isBiggerOrEqualValue(from) &
                _f.startedAt.isSmallerThanValue(to),
          )
          ..orderBy([OrderingTerm.asc(_f.startedAt)]);
    if (environment != null) q.where(_f.environment.equalsValue(environment));
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          FocusSlice(
            focused: focusedTime(
              startedAt: r.read(_f.startedAt)!,
              endedAt: r.read(_f.endedAt),
              pausedSeconds: r.read(_f.pausedSeconds)!,
              now: r.read(_f.endedAt)!,
            ),
            environment: r.readWithConverter(_f.environment)!,
            taskId: r.read(t.id),
            taskTitle: r.read(t.title),
            taskDeleted: r.read(t.deletedAt) != null,
            projectId: r.read(p.id),
            projectName: r.read(p.name),
            projectDeleted: r.read(p.deletedAt) != null,
          ),
      ],
    );
  }

  /// The time focused on task [taskId] so far, live: its finished sessions
  /// added up, pauses left out (read through idx_focus_task). A running
  /// session, and one whose stop was undone while it is open again, does
  /// not count until it stops; a discarded one is gone. Zero when there is
  /// none. Emits again only when the total changes (not for a heartbeat).
  Stream<Duration> watchTaskFocus(String taskId) {
    final q = _db.selectOnly(_f)
      ..addColumns([_f.startedAt, _f.endedAt, _f.pausedSeconds])
      ..where(_f.taskId.equals(taskId) & _f.endedAt.isNotNull());
    return q.watch().map((rows) {
      var total = Duration.zero;
      for (final r in rows) {
        total += focusedTime(
          startedAt: r.read(_f.startedAt)!,
          endedAt: r.read(_f.endedAt),
          pausedSeconds: r.read(_f.pausedSeconds)!,
          now: r.read(_f.endedAt)!,
        );
      }
      return total;
    }).distinct();
  }

  Future<FocusSession?> _openSession(String id) => (_db.select(
    _f,
  )..where((f) => f.id.equals(id) & f.endedAt.isNull())).getSingleOrNull();

  Future<DateTime?> _pausedAt(String id) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(pausedKey))).getSingleOrNull();
    return _pausedAtOf(row?.value, id);
  }

  Future<void> _setPause(String id, DateTime at) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: pausedKey,
          value: jsonEncode({'session': id, 'at': at.millisecondsSinceEpoch}),
          updatedAt: Value(at),
        ),
      );

  Future<void> _clearPause() =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(pausedKey))).go();

  // ------------------------------------------------------------ writing

  /// Starts a session now. With [taskId], the task is read again here: the
  /// session takes its current side and project, whatever the caller
  /// remembered. Throws [FocusAlreadyRunning] when one is open, and
  /// [FocusTaskGone] when the task was deleted, and [FocusLengthInvalid]
  /// for a length outside [customMinutesRange]. [plannedMinutes] is ignored
  /// for a stopwatch.
  Future<String> start({
    required FocusMode mode,
    int? plannedMinutes,
    String? taskId,
    required LifeEnvironment env,
  }) => _db.transaction(() async {
    if (await _open().getSingleOrNull() != null) {
      throw const FocusAlreadyRunning();
    }
    return _start(mode, plannedMinutes, taskId, env);
  });

  Future<String> _start(
    FocusMode mode,
    int? plannedMinutes,
    String? taskId,
    LifeEnvironment env,
  ) async {
    // Checked here, in the same step as the start: whatever the screen
    // showed, a 0-minute block can never begin.
    if (!plannedLengthOk(mode, plannedMinutes)) {
      throw const FocusLengthInvalid();
    }
    String? projectId;
    if (taskId != null) {
      final task = await (_db.select(
        _db.tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (task == null || task.deletedAt != null) {
        throw const FocusTaskGone();
      }
      env = task.environment;
      projectId = task.projectId;
    }
    final now = _now();
    final id = newId();
    await _db
        .into(_f)
        .insert(
          FocusSessionsCompanion.insert(
            id: Value(id),
            environment: env,
            taskId: Value(taskId),
            projectId: Value(projectId),
            mode: Value(mode),
            plannedMinutes: Value(
              mode == FocusMode.stopwatch ? null : plannedMinutes,
            ),
            startedAt: now,
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    // A pause left behind by a session that's gone must not apply here.
    await _clearPause();
    return id;
  }

  /// Stops the open session, or starts one when none is open, in one step:
  /// two quick calls start a session and then stop that same one, never
  /// fail because both saw nothing running. Throws [FocusTaskGone] as
  /// [start] does.
  Future<({String? started, FocusStopResult? stopped})> startOrStop({
    required FocusMode mode,
    int? plannedMinutes,
    String? taskId,
    required LifeEnvironment env,
  }) => _db.transaction(() async {
    final open = await _open().getSingleOrNull();
    if (open != null) {
      return (started: null, stopped: await _stop(open, null, null));
    }
    return (
      started: await _start(mode, plannedMinutes, taskId, env),
      stopped: null,
    );
  });

  /// Marks open session [id] as alive now. False when it isn't open.
  Future<bool> heartbeat(String id) async {
    final n =
        await (_db.update(_f)
              ..where((f) => f.id.equals(id) & f.endedAt.isNull()))
            .write(FocusSessionsCompanion(updatedAt: Value(_now())));
    return n > 0;
  }

  /// Pauses open session [id] (pausing isn't an interruption).
  Future<FocusChange> pause(String id) => _db.transaction(() async {
    if (await _openSession(id) == null) return FocusChange.ended;
    if (await _pausedAt(id) != null) return FocusChange.repeat;
    final now = _now();
    await _setPause(id, now);
    await (_db.update(_f)..where((f) => f.id.equals(id))).write(
      FocusSessionsCompanion(updatedAt: Value(now)),
    );
    return FocusChange.done;
  });

  /// Resumes paused session [id]: the paused span is added to its paused
  /// seconds.
  Future<FocusChange> resume(String id) => _db.transaction(() async {
    final s = await _openSession(id);
    if (s == null) return FocusChange.ended;
    final pausedAt = await _pausedAt(id);
    if (pausedAt == null) return FocusChange.repeat;
    final now = _now();
    await (_db.update(_f)..where((f) => f.id.equals(id))).write(
      FocusSessionsCompanion(
        pausedSeconds: Value(
          s.pausedSeconds + pausedSpanSeconds(pausedAt: pausedAt, until: now),
        ),
        updatedAt: Value(now),
      ),
    );
    await _clearPause();
    return FocusChange.done;
  });

  /// Holds running session [id] at [at] (its last sign of life), while
  /// the user is asked what to do about a gap: a pause from [at], so the
  /// gap isn't counted meanwhile. False when it isn't open or is paused
  /// already (a pause of the user's own stays as it is).
  Future<bool> hold(String id, DateTime at) => _db.transaction(() async {
    final s = await _openSession(id);
    if (s == null || await _pausedAt(id) != null) return false;
    await _setPause(id, at.isBefore(s.startedAt) ? s.startedAt : at);
    return true;
  });

  /// Drops paused session [id]'s pause without leaving it out: the time
  /// since counts as focused ("Keep running" after a gap). False when it
  /// isn't open or isn't paused.
  Future<bool> cancelPause(String id) => _db.transaction(() async {
    if (await _openSession(id) == null || await _pausedAt(id) == null) {
      return false;
    }
    await _clearPause();
    await (_db.update(_f)..where((f) => f.id.equals(id))).write(
      FocusSessionsCompanion(updatedAt: Value(_now())),
    );
    return true;
  });

  /// Counts one interruption on open session [id].
  Future<FocusChange> addInterruption(String id) async {
    final n =
        await (_db.update(
          _f,
        )..where((f) => f.id.equals(id) & f.endedAt.isNull())).write(
          FocusSessionsCompanion.custom(
            interruptions: _f.interruptions + const Constant(1),
            updatedAt: Variable(_now()),
          ),
        );
    return n > 0 ? FocusChange.done : FocusChange.ended;
  }

  /// Stops open session [id] at [at] (default now; never before its
  /// start). A paused session's pause runs to [at]. Under [minimumFocus]
  /// of focused time it's thrown away. Null when it isn't open (already
  /// stopped: a repeat).
  Future<FocusStopResult?> stop(String id, {DateTime? at, String? notes}) =>
      _db.transaction(() async {
        final s = await _openSession(id);
        return s == null ? null : _stop(s, at, notes);
      });

  Future<FocusStopResult> _stop(
    FocusSession s,
    DateTime? at,
    String? notes,
  ) async {
    final pausedAt = await _pausedAt(s.id);
    var end = at ?? _now();
    if (end.isBefore(s.startedAt)) end = s.startedAt;
    final paused =
        s.pausedSeconds +
        (pausedAt == null
            ? 0
            : pausedSpanSeconds(pausedAt: pausedAt, until: end));
    final focused = focusedTime(
      startedAt: s.startedAt,
      endedAt: end,
      pausedSeconds: paused,
      now: end,
    );
    await _clearPause();
    if (!isWorthKeeping(focused)) {
      await (_db.delete(_f)..where((f) => f.id.equals(s.id))).go();
      return FocusStopResult(
        outcome: FocusStopOutcome.thrownAway,
        focused: focused,
        before: s,
        pausedAt: pausedAt,
      );
    }
    await (_db.update(_f)..where((f) => f.id.equals(s.id))).write(
      FocusSessionsCompanion(
        endedAt: Value(end),
        pausedSeconds: Value(paused),
        notes: notes == null ? const Value.absent() : Value(notes.trim()),
        updatedAt: Value(_now()),
      ),
    );
    return FocusStopResult(
      outcome: FocusStopOutcome.kept,
      focused: focused,
      before: s,
      pausedAt: pausedAt,
    );
  }

  /// Removes open session [id] (the recovery question's Discard). Returns
  /// what was removed, with its pause, for [restore]; null, changing
  /// nothing, when it's gone or has already ended: a session saved
  /// meanwhile (stopped elsewhere) is never thrown away by a Discard meant
  /// for the open one.
  Future<({FocusSession session, DateTime? pausedAt})?> discard(String id) =>
      _db.transaction(() async {
        final s = await (_db.select(
          _f,
        )..where((f) => f.id.equals(id))).getSingleOrNull();
        if (s == null || s.endedAt != null) return null;
        final pausedAt = await _pausedAt(id);
        if (pausedAt != null) await _clearPause();
        await (_db.delete(_f)..where((f) => f.id.equals(id))).go();
        return (session: s, pausedAt: pausedAt);
      });

  /// Puts [before] back exactly as it was, with its pause (Undo of a stop
  /// or a discard): the row is written back whether it was ended, thrown
  /// away or removed. False, changing nothing, when [before] was open and
  /// another session has started since.
  Future<bool> restore(FocusSession before, {DateTime? pausedAt}) =>
      _db.transaction(() async {
        if (before.endedAt == null) {
          final open = await _open().getSingleOrNull();
          if (open != null && open.id != before.id) return false;
        }
        // (Nulls written as nulls: a data row would leave `endedAt` as
        // it is on conflict, so a stop could never be undone.)
        await _db.into(_f).insertOnConflictUpdate(before.toCompanion(false));
        if (before.endedAt == null && pausedAt != null) {
          await _setPause(before.id, pausedAt);
        }
        return true;
      });
}
