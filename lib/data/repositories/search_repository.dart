import 'package:drift/drift.dart';

import '../../domain/services/text_match.dart';
import '../db/app_database.dart';

/// A task found by name, with the name of its project (null when it has
/// none, or that project is deleted).
typedef TaskHit = ({Task task, String? projectName});

/// Finds tasks, projects, notes and habits by name for the command palette.
///
/// Each kind is one query. SQL narrows the table with GLOB patterns that
/// let through every name with the typed letters in order, in any case and
/// with or without accents ([lettersInOrderGlobs]); names that start with
/// the first word come first, then those with every word unbroken, then
/// the most recently changed, up to [limit]. The exact ranking is done on
/// that short list, in Dart. Deleted and archived rows are never found. A
/// blank query runs no query and finds nothing.
class SearchRepository {
  SearchRepository(this._db);
  final AppDatabase _db;

  /// How many of each kind a search hands back at most.
  static const defaultLimit = 50;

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
        (p) => OrderingTerm.asc(_closeness(query, p.name)),
        (p) => OrderingTerm.desc(p.updatedAt),
        (p) => OrderingTerm.asc(p.id),
      ])
      ..limit(limit);
    return s.get();
  }

  /// Notes whose title has the words of [query]; an untitled note is found
  /// by its text, as it is named by its first line. On [environment]'s
  /// side (null: both).
  Future<List<Note>> findNotes(
    String query, {
    LifeEnvironment? environment,
    int limit = defaultLimit,
  }) async {
    final n = _db.notes;
    final byTitle = _matches(query, n.title);
    final byText = _matches(query, n.body);
    if (byTitle == null || byText == null) return const [];
    final untitled = n.title.trim().equals('');
    final s = _db.select(n)
      ..where((n) => n.deletedAt.isNull() & (byTitle | (untitled & byText)));
    if (environment != null) {
      s.where((n) => n.environment.equalsValue(environment));
    }
    s
      ..orderBy([
        (n) => OrderingTerm.asc(_closeness(query, n.title)),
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

  /// [column] has the words of [query], letters in order; null when the
  /// query is blank.
  static Expression<bool>? _matches(String query, Expression<String> column) {
    final patterns = lettersInOrderGlobs(query);
    if (patterns.isEmpty) return null;
    return Expression.and([for (final g in patterns) _glob(g, column)]);
  }

  /// 0 when [column] starts with the first word of [query], 1 when it has
  /// every word unbroken, else 2: lower comes first.
  static Expression<int> _closeness(String query, Expression<String> column) {
    final prefix = prefixGlob(query);
    final runs = runGlobs(query);
    return CaseWhenExpression(
      cases: [
        if (prefix != null)
          CaseWhen(_glob(prefix, column), then: const Constant(0)),
        if (runs.isNotEmpty)
          CaseWhen(
            Expression.and([for (final g in runs) _glob(g, column)]),
            then: const Constant(1),
          ),
      ],
      orElse: const Constant(2),
    );
  }

  /// SQLite's `glob(pattern, text)`: case- and accent-sensitive, so the
  /// patterns spell out every form of each letter.
  static Expression<bool> _glob(String pattern, Expression<String> column) =>
      FunctionCallExpression<bool>('glob', [Variable<String>(pattern), column]);
}
