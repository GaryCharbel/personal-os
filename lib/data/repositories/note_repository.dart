import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'activity_repository.dart';

/// [name] as a tag is written: without the #s and spaces before it, or
/// the spaces after.
String cleanTagName(String name) =>
    name.replaceFirst(RegExp(r'^[#\s]+'), '').trim();

/// A note can't be linked as asked: [message] says why and what to do.
class NoteLinkException implements Exception {
  const NoteLinkException(this.message);
  final String message;

  @override
  String toString() => message;
}

class NoteRepository {
  NoteRepository(this._db, this._activity);
  final AppDatabase _db;
  final ActivityRepository _activity;

  $NotesTable get _n => _db.notes;

  /// Pinned first, then most recently edited. (Searching is done on the
  /// result, in Dart: SQLite's LIKE only folds ASCII case.)
  Stream<List<Note>> watchAll({
    LifeEnvironment? environment,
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
    List<String> tags = const [],
  }) => _db.transaction(() async {
    if (projectId != null) await _checkProject(projectId, environment);
    if (taskId != null) await _checkTask(taskId, environment);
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
    await _writeTags(id, environment, tags);
    await _activity.log(
      EntityType.note,
      id,
      'created',
      details: title.trim(),
      projectId: projectId,
    );
    return id;
  });

  /// Changes note [id]'s title and text, and with [tags] its tags (to
  /// exactly those names). Only what differs is written, so saving a note
  /// as it was doesn't count as an edit (it keeps its place and its
  /// "edited" time); nor does a change of tags alone. False when the note
  /// is gone or deleted. With [projectId], links it to that project (null:
  /// to none), and with [taskId] to that task; neither is an edit.
  Future<bool> edit(
    String id, {
    required String title,
    required String body,
    List<String>? tags,
    Value<String?> projectId = const Value.absent(),
    Value<String?> taskId = const Value.absent(),
  }) => _db.transaction(() async {
    final now = await _live(id);
    if (now == null) return false;
    if (taskId.present && taskId.value != now.taskId) {
      final to = taskId.value;
      if (to != null) await _checkTask(to, now.environment);
      await (_db.update(
        _n,
      )..where((n) => n.id.equals(id))).write(NotesCompanion(taskId: taskId));
    }
    if (projectId.present && projectId.value != now.projectId) {
      final from = now.projectId, to = projectId.value;
      if (to != null) await _checkProject(to, now.environment);
      await (_db.update(_n)..where((n) => n.id.equals(id))).write(
        NotesCompanion(projectId: projectId),
      );
      // Each project's history says the note came or went.
      final name = title.trim();
      if (from != null) {
        await _activity.log(
          EntityType.note,
          id,
          'unlinked',
          details: name,
          projectId: from,
        );
      }
      if (to != null) {
        await _activity.log(
          EntityType.note,
          id,
          'linked',
          details: name,
          projectId: to,
        );
      }
    }
    final t = title.trim();
    if (now.title != t || now.body != body) {
      await (_db.update(_n)..where((n) => n.id.equals(id))).write(
        NotesCompanion(
          title: Value(t),
          body: Value(body),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
    if (tags != null) await _writeTags(id, now.environment, tags);
    return true;
  });

  /// Throws when task [taskId] can't take a note of [environment]: it's
  /// gone, or on the other side.
  Future<void> _checkTask(String taskId, LifeEnvironment environment) async {
    final t = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(taskId))).getSingleOrNull();
    if (t == null || t.deletedAt != null) {
      throw const NoteLinkException(
        'that task no longer exists. Take the task off the note (the × '
        'next to it)',
      );
    }
    if (t.environment != environment) {
      throw NoteLinkException(
        '“${t.title}” is a ${t.environment.label} task and this is a '
        '${environment.label} note. Take the task off the note (the × '
        'next to it)',
      );
    }
  }

  /// Throws when project [projectId] can't take a note of [environment]:
  /// it's gone, or on the other side.
  Future<void> _checkProject(
    String projectId,
    LifeEnvironment environment,
  ) async {
    final p = await (_db.select(
      _db.projects,
    )..where((p) => p.id.equals(projectId))).getSingleOrNull();
    if (p == null || p.deletedAt != null) {
      throw const NoteLinkException(
        'that project no longer exists. Pick another project, or No '
        'project',
      );
    }
    if (p.environment != environment) {
      throw NoteLinkException(
        '“${p.name}” is a ${p.environment.label} project and this is a '
        '${environment.label} note. Pick a project on the same side',
      );
    }
  }

  /// Sets note [id]'s tags to exactly [names]: the tags of those names on
  /// [environment]'s side, made where there isn't one. Names are matched
  /// here, not in SQL (SQLite lower-cases ASCII only). A tag no note has
  /// any more stays (as for projects): it may be on a task or project.
  Future<void> _writeTags(
    String id,
    LifeEnvironment environment,
    List<String> names,
  ) async {
    final sameSide = await (_db.select(
      _db.tags,
    )..where((t) => t.environment.equalsValue(environment))).get();
    final byName = {for (final t in sameSide) t.name.toLowerCase(): t};
    final wanted = <String>{};
    for (final raw in names) {
      final clean = cleanTagName(raw);
      if (clean.isEmpty) continue;
      final tag = byName[clean.toLowerCase()] ??= await _db
          .into(_db.tags)
          .insertReturning(
            TagsCompanion.insert(name: clean, environment: environment),
          );
      wanted.add(tag.id);
    }
    final has = {
      for (final nt in await (_db.select(
        _db.noteTags,
      )..where((nt) => nt.noteId.equals(id))).get())
        nt.tagId,
    };
    for (final tagId in has.difference(wanted)) {
      await (_db.delete(
        _db.noteTags,
      )..where((nt) => nt.noteId.equals(id) & nt.tagId.equals(tagId))).go();
    }
    for (final tagId in wanted.difference(has)) {
      await _db
          .into(_db.noteTags)
          .insert(NoteTagsCompanion.insert(noteId: id, tagId: tagId));
    }
  }

  /// Note [noteId]'s tags, by name.
  Future<List<Tag>> getNoteTags(String noteId) async {
    final q = _db.select(_db.tags).join([
      innerJoin(_db.noteTags, _db.noteTags.tagId.equalsExp(_db.tags.id)),
    ])..where(_db.noteTags.noteId.equals(noteId));
    final tags = (await q.get()).map((r) => r.readTable(_db.tags)).toList();
    return tags..sort(_byName);
  }

  static int _byName(Tag a, Tag b) {
    final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// noteId → its tags (by name), for every note that has any. Live.
  Stream<Map<String, List<Tag>>> watchTagsByNote() {
    final q = _db.select(_db.noteTags).join([
      innerJoin(_db.tags, _db.tags.id.equalsExp(_db.noteTags.tagId)),
    ]);
    return q.watch().map((rows) {
      final map = <String, List<Tag>>{};
      for (final r in rows) {
        map
            .putIfAbsent(r.readTable(_db.noteTags).noteId, () => [])
            .add(r.readTable(_db.tags));
      }
      for (final list in map.values) {
        list.sort(_byName);
      }
      return map;
    });
  }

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

  /// Brings a deleted note back. False when it isn't deleted (already
  /// back, or deleted for good).
  Future<bool> restore(String id) async {
    final n =
        await (_db.update(_n)
              ..where((n) => n.id.equals(id) & n.deletedAt.isNotNull()))
            .write(const NotesCompanion(deletedAt: Value(null)));
    return n > 0;
  }

  Future<void> purge(String id) =>
      (_db.delete(_n)..where((n) => n.id.equals(id))).go();

  /// Deleted notes, the most recently deleted first.
  Stream<List<Note>> watchDeleted() =>
      (_db.select(_n)
            ..where((n) => n.deletedAt.isNotNull())
            ..orderBy([(n) => OrderingTerm.desc(n.deletedAt)]))
          .watch();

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
