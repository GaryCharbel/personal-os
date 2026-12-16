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

  Future<Note?> getNote(String id) =>
      (_db.select(_n)..where((n) => n.id.equals(id))).getSingleOrNull();

  /// The note [id] when it's there to change (not deleted).
  Future<Note?> _live(String id) async {
    final n = await getNote(id);
    return n == null || n.deletedAt != null ? null : n;
  }

  Future<String> create({
    required LifeEnvironment environment,
    String title = '',
    String body = '',
    bool pinned = false,
    String? taskId,
    String? projectId,
  }) => _db.transaction(() async {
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
      details: title.trim(),
      projectId: projectId,
    );
    return id;
  });

  /// Changes note [id]'s title and text. Only what differs is written, so
  /// saving a note as it was doesn't count as an edit (it keeps its place
  /// and its "edited" time). False when the note is gone or deleted.
  Future<bool> edit(String id, {required String title, required String body}) =>
      _db.transaction(() async {
        final now = await _live(id);
        if (now == null) return false;
        final t = title.trim();
        if (now.title == t && now.body == body) return true;
        await (_db.update(_n)..where((n) => n.id.equals(id))).write(
          NotesCompanion(
            title: Value(t),
            body: Value(body),
            updatedAt: Value(DateTime.now()),
          ),
        );
        return true;
      });

  /// Pins or unpins note [id]. Not an edit: its "edited" time stays. False
  /// when the note is gone or deleted.
  Future<bool> setPinned(String id, {required bool pinned}) =>
      _db.transaction(() async {
        if (await _live(id) == null) return false;
        await (_db.update(_n)..where((n) => n.id.equals(id))).write(
          NotesCompanion(pinned: Value(pinned)),
        );
        return true;
      });

  /// Deletes note [id] (it can be restored). Its "edited" time stays, so
  /// restoring puts it back where it was. False when it's already gone.
  Future<bool> softDelete(String id) => _db.transaction(() async {
    if (await _live(id) == null) return false;
    await (_db.update(_n)..where((n) => n.id.equals(id))).write(
      NotesCompanion(deletedAt: Value(DateTime.now())),
    );
    return true;
  });

  /// Brings a deleted note back. False when it no longer exists at all.
  Future<bool> restore(String id) async {
    final n = await (_db.update(_n)..where((n) => n.id.equals(id))).write(
      const NotesCompanion(deletedAt: Value(null)),
    );
    return n > 0;
  }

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
