import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'activity_repository.dart';

class NoteRepository {
  NoteRepository(this._db, this._activity);
  final AppDatabase _db;
  final ActivityRepository _activity;

  $NotesTable get _n => _db.notes;

  /// Pinned first, then most recently edited.
  Stream<List<Note>> watchAll({
    LifeEnvironment? environment,
    String? search,
    String? tagId,
    String? projectId,
    String? taskId,
  }) {
    final s = _db.select(_n)..where((n) => n.deletedAt.isNull());
    if (environment != null) {
      s.where((n) => n.environment.equalsValue(environment));
    }
    if (projectId != null) s.where((n) => n.projectId.equals(projectId));
    if (taskId != null) s.where((n) => n.taskId.equals(taskId));
    final q = search?.trim();
    if (q != null && q.isNotEmpty) {
      final like = '%${q.replaceAll('%', r'\%')}%';
      s.where((n) => n.title.like(like) | n.body.like(like));
    }
    if (tagId != null) {
      s.where(
        (n) => existsQuery(
          _db.select(_db.noteTags)
            ..where((nt) => nt.noteId.equalsExp(n.id) & nt.tagId.equals(tagId)),
        ),
      );
    }
    s.orderBy([
      (n) => OrderingTerm.desc(n.pinned),
      (n) => OrderingTerm.desc(n.updatedAt),
    ]);
    return s.watch();
  }

  Stream<Note?> watchNote(String id) =>
      (_db.select(_n)..where((n) => n.id.equals(id))).watchSingleOrNull();

  Future<String> create({
    required LifeEnvironment environment,
    String title = '',
    String body = '',
    bool pinned = false,
    String? taskId,
    String? projectId,
  }) async {
    final id = newId();
    await _db
        .into(_n)
        .insert(
          NotesCompanion.insert(
            id: Value(id),
            environment: environment,
            title: Value(title.trim()),
            body: Value(body),
            pinned: Value(pinned),
            taskId: Value(taskId),
            projectId: Value(projectId),
          ),
        );
    await _activity.log(
      EntityType.note,
      id,
      'created',
      details: title,
      projectId: projectId,
    );
    return id;
  }

  Future<void> update(String id, NotesCompanion changes) =>
      (_db.update(_n)..where((n) => n.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(DateTime.now())),
      );

  Future<void> togglePin(Note note) =>
      update(note.id, NotesCompanion(pinned: Value(!note.pinned)));

  Future<void> softDelete(String id) {
    final now = DateTime.now();
    return (_db.update(_n)..where((n) => n.id.equals(id))).write(
      NotesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
  }

  Future<void> restore(String id) =>
      update(id, const NotesCompanion(deletedAt: Value(null)));
  Future<void> purge(String id) =>
      (_db.delete(_n)..where((n) => n.id.equals(id))).go();
  Stream<List<Note>> watchDeleted() =>
      (_db.select(_n)..where((n) => n.deletedAt.isNotNull())).watch();

  Stream<List<Tag>> watchNoteTags(String noteId) {
    final q = _db.select(_db.tags).join([
      innerJoin(_db.noteTags, _db.noteTags.tagId.equalsExp(_db.tags.id)),
    ])..where(_db.noteTags.noteId.equals(noteId));
    return q.watch().map(
      (rows) => rows.map((r) => r.readTable(_db.tags)).toList(),
    );
  }

  Future<void> setTags(String noteId, Iterable<String> tagIds) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.noteTags,
        )..where((t) => t.noteId.equals(noteId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.noteTags)
              .insert(
                NoteTagsCompanion.insert(noteId: noteId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
      });
}
