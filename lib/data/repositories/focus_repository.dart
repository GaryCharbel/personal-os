import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/services/focus_clock.dart';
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

  /// The linked task is in the archive (soft-deleted).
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

  /// Starts a session now. Throws [FocusAlreadyRunning] when one is open.
  /// [plannedMinutes] is ignored for a stopwatch.
  Future<String> start({
    required FocusMode mode,
    int? plannedMinutes,
    String? taskId,
    String? projectId,
    required LifeEnvironment env,
  }) => _db.transaction(() async {
    if (await _open().getSingleOrNull() != null) {
      throw const FocusAlreadyRunning();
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
  });

  /// Marks open session [id] as alive now. False when it isn't open.
  Future<bool> heartbeat(String id) async {
    final n =
        await (_db.update(_f)
              ..where((f) => f.id.equals(id) & f.endedAt.isNull()))
            .write(FocusSessionsCompanion(updatedAt: Value(_now())));
    return n > 0;
  }

  /// Pauses open session [id] (pausing isn't an interruption). False when
  /// it isn't open or is paused already.
  Future<bool> pause(String id) => _db.transaction(() async {
    if (await _openSession(id) == null || await _pausedAt(id) != null) {
      return false;
    }
    final now = _now();
    await _setPause(id, now);
    await (_db.update(_f)..where((f) => f.id.equals(id))).write(
      FocusSessionsCompanion(updatedAt: Value(now)),
    );
    return true;
  });

  /// Resumes paused session [id]: the paused span is added to its paused
  /// seconds. False when it isn't open or isn't paused.
  Future<bool> resume(String id) => _db.transaction(() async {
    final s = await _openSession(id);
    final pausedAt = s == null ? null : await _pausedAt(id);
    if (s == null || pausedAt == null) return false;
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
    return true;
  });

  /// Counts one interruption on open session [id]. False when it isn't
  /// open.
  Future<bool> addInterruption(String id) async {
    final n =
        await (_db.update(
          _f,
        )..where((f) => f.id.equals(id) & f.endedAt.isNull())).write(
          FocusSessionsCompanion.custom(
            interruptions: _f.interruptions + const Constant(1),
            updatedAt: Variable(_now()),
          ),
        );
    return n > 0;
  }

  /// Stops open session [id] at [at] (default now; never before its
  /// start). A paused session's pause runs to [at]. Under [minimumFocus]
  /// of focused time it's thrown away. Returns what happened and the
  /// focused time, or null when it isn't open.
  Future<({FocusStopOutcome outcome, Duration focused})?> stop(
    String id, {
    DateTime? at,
    String? notes,
  }) => _db.transaction(() async {
    final s = await _openSession(id);
    if (s == null) return null;
    final pausedAt = await _pausedAt(id);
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
      await (_db.delete(_f)..where((f) => f.id.equals(id))).go();
      return (outcome: FocusStopOutcome.thrownAway, focused: focused);
    }
    await (_db.update(_f)..where((f) => f.id.equals(id))).write(
      FocusSessionsCompanion(
        endedAt: Value(end),
        pausedSeconds: Value(paused),
        notes: notes == null ? const Value.absent() : Value(notes.trim()),
        updatedAt: Value(_now()),
      ),
    );
    return (outcome: FocusStopOutcome.kept, focused: focused);
  });

  /// Removes session [id] (open or finished). Returns what was removed,
  /// with its pause, for [restore]; null when it's already gone.
  Future<({FocusSession session, DateTime? pausedAt})?> discard(String id) =>
      _db.transaction(() async {
        final s = await (_db.select(
          _f,
        )..where((f) => f.id.equals(id))).getSingleOrNull();
        if (s == null) return null;
        final pausedAt = s.endedAt == null ? await _pausedAt(id) : null;
        if (pausedAt != null) await _clearPause();
        await (_db.delete(_f)..where((f) => f.id.equals(id))).go();
        return (session: s, pausedAt: pausedAt);
      });

  /// Puts back a [session] that [discard] removed (Undo), with its pause.
  /// False when it can't come back as it was: it's there again, or it was
  /// open and another session has started since.
  Future<bool> restore(FocusSession session, {DateTime? pausedAt}) =>
      _db.transaction(() async {
        final there = await (_db.select(
          _f,
        )..where((f) => f.id.equals(session.id))).getSingleOrNull();
        if (there != null) return false;
        if (session.endedAt == null &&
            await _open().getSingleOrNull() != null) {
          return false;
        }
        await _db.into(_f).insert(session);
        if (session.endedAt == null && pausedAt != null) {
          await _setPause(session.id, pausedAt);
        }
        return true;
      });
}
