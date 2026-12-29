import 'package:drift/drift.dart';

import '../../domain/services/text_match.dart';
import '../db/app_database.dart';

/// A task found by name, with the name of its project (null when it has
/// none, or that project is deleted).
typedef TaskHit = ({Task task, String? projectName});

/// Finds tasks, projects, notes and habits by name for the command palette.
///
/// Each kind is one query. SQL keeps the names that have every typed word
/// unbroken, in any case and with or without accents ([runGlobs]). Open
/// tasks and projects come before finished ones; then names that start
/// with the first word; then the most recently changed, up to [limit]. The
/// exact ranking is done on that short list, in Dart. Deleted and archived
/// rows are never found. A blank query runs no query and finds nothing.
class SearchRepository {
  SearchRepository(this._db);
  final AppDatabase _db;

  /// How many of each kind a search hands back at most.
  static const defaultLimit = 50;

  /// How far into an untitled note's text its words are looked for.
  static const untitledReach = 200;

  /// Tasks whose title has the words of [query], on [environment]'s side
  /// (null: both).
  Future<List<TaskHit>> findTasks(
    String query, {
    LifeEnvironment? environment,
    int limit = defaultLimit,
  }) async {
    final t = _db.tasks;
    final where = _matches(query, t.title);
    if (where == null) return const [];
    final p = _db.projects;
    final s =
        _db.select(t).join([
          leftOuterJoin(p, p.id.equalsExp(t.projectId) & p.deletedAt.isNull()),
        ])..where(
          t.deletedAt.isNull() &
              t.status.equalsValue(TaskStatus.archived).not() &
              where,
        );
    if (environment != null) s.where(t.environment.equalsValue(environment));
    s
      ..orderBy([
        // Finished ones last: a repeating task's many finished copies
        // never crowd out an open task.
        OrderingTerm.asc(t.status.equalsValue(TaskStatus.completed)),
        OrderingTerm.asc(_closeness(query, t.title)),
        OrderingTerm.desc(t.updatedAt),
        OrderingTerm.asc(t.id),
      ])
      ..limit(limit);
    return [
      for (final row in await s.get())
        (task: row.readTable(t), projectName: row.readTableOrNull(p)?.name),
    ];
  }

  /// Projects whose name has the words of [query], on [environment]'s
  /// side (null: both).
  Future<List<Project>> findProjects(
    String query, {
    LifeEnvironment? environment,
    int limit = defaultLimit,
  }) async {
    final p = _db.projects;
    final where = _matches(query, p.name);
    if (where == null) return const [];
    final s = _db.select(p)
      ..where(
        (p) =>
            p.deletedAt.isNull() &
            p.status.equalsValue(ProjectStatus.archived).not() &
            where,
      );
    if (environment != null) {
      s.where((p) => p.environment.equalsValue(environment));
    }
    s
      ..orderBy([
        (p) => OrderingTerm.asc(p.status.equalsValue(ProjectStatus.completed)),
        (p) => OrderingTerm.asc(_closeness(query, p.name)),
        (p) => OrderingTerm.desc(p.updatedAt),
        (p) => OrderingTerm.asc(p.id),
      ])
      ..limit(limit);
    return s.get();
  }

  /// Notes whose title has the words of [query]; an untitled note, which is
  /// named by its first line, is found by the start of its text (the first
  /// [untitledReach] characters). On [environment]'s side (null: both).
  Future<List<Note>> findNotes(
    String query, {
    LifeEnvironment? environment,
    int limit = defaultLimit,
  }) async {
    final n = _db.notes;
    final byTitle = _matches(query, n.title);
    final byText = _matches(query, n.body.substr(1, untitledReach));
    if (byTitle == null || byText == null) return const [];
    final untitled = n.title.trim().equals('');
    final s = _db.select(n)
      ..where((n) => n.deletedAt.isNull() & (byTitle | (untitled & byText)));
    if (environment != null) {
      s.where((n) => n.environment.equalsValue(environment));
    }
    s
      ..orderBy([
        (n) => OrderingTerm.asc(
          _closeness(
            query,
            CaseWhenExpression(
              cases: [CaseWhen(untitled, then: n.body)],
              orElse: n.title,
            ),
          ),
        ),
        (n) => OrderingTerm.desc(n.updatedAt),
        (n) => OrderingTerm.asc(n.id),
      ])
      ..limit(limit);
    return s.get();
  }

  /// Habits whose name has the words of [query], on [environment]'s side
  /// (null: both).
  Future<List<Habit>> findHabits(
    String query, {
    LifeEnvironment? environment,
    int limit = defaultLimit,
  }) async {
    final h = _db.habits;
    final where = _matches(query, h.name);
    if (where == null) return const [];
    final s = _db.select(h)
      ..where((h) => h.deletedAt.isNull() & h.archivedAt.isNull() & where);
    if (environment != null) {
      s.where((h) => h.environment.equalsValue(environment));
    }
    s
      ..orderBy([
        (h) => OrderingTerm.asc(_closeness(query, h.name)),
        (h) => OrderingTerm.desc(h.updatedAt),
        (h) => OrderingTerm.asc(h.id),
      ])
      ..limit(limit);
    return s.get();
  }

  /// [column] has every word of [query] unbroken; null when the query is
  /// blank.
  static Expression<bool>? _matches(String query, Expression<String> column) {
    final words = runGlobs(query);
    if (words.isEmpty) return null;
    return Expression.and([
      for (final alternatives in words) _anyGlob(alternatives, column),
    ]);
  }

  /// 0 when [column] starts with the first word of [query], else 1: lower
  /// comes first.
  static Expression<int> _closeness(String query, Expression<String> column) {
    final prefix = prefixGlob(query);
    return CaseWhenExpression(
      cases: [
        if (prefix != null)
          CaseWhen(_anyGlob(prefix, column), then: const Constant(0)),
      ],
      orElse: const Constant(1),
    );
  }

  /// [column] matches one of [patterns].
  static Expression<bool> _anyGlob(
    List<String> patterns,
    Expression<String> column,
  ) => Expression.or([for (final g in patterns) _glob(g, column)]);

  /// SQLite's `glob(pattern, text)`: case- and accent-sensitive, so the
  /// patterns spell out every form of each letter.
  static Expression<bool> _glob(String pattern, Expression<String> column) =>
      FunctionCallExpression<bool>('glob', [Variable<String>(pattern), column]);
}
