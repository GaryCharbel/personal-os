import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../domain/models/purge_impact.dart';
import '../db/app_database.dart';

/// Thrown for an attachment that can't be added, with a message that says
/// what to do.
class AttachmentException implements Exception {
  const AttachmentException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Files attached to tasks/projects/notes. The original file is *copied*
/// into the app's attachments folder so moving/deleting the source never
/// breaks the link.
///
/// New attachments store their path relative to the attachments folder
/// (`<id>/<file name>`), so the data folder can move; older rows with an
/// absolute path keep working.
class AttachmentRepository {
  AttachmentRepository(
    this._db,
    this._attachmentsDir, {
    this.maxBytes = defaultMaxBytes,
    Future<void> Function(Directory folder)? deleteFolder,
  }) : _deleteFolder = deleteFolder ?? _deleteRecursively;
  final AppDatabase _db;
  final Future<Directory> Function() _attachmentsDir;

  /// Largest file accepted by default (1 GB): copying more would be slow
  /// and fill the disk.
  static const defaultMaxBytes = 1024 * 1024 * 1024;
  final int maxBytes;

  /// Removes one attachment's folder from disk (tests make it fail).
  final Future<void> Function(Directory folder) _deleteFolder;

  static Future<void> _deleteRecursively(Directory d) =>
      d.delete(recursive: true);

  Stream<List<Attachment>> watchFor(EntityType type, String ownerId) =>
      (_db.select(_db.attachments)
            ..where(
              (a) => a.ownerType.equalsValue(type) & a.ownerId.equals(ownerId),
            )
            ..orderBy([(a) => OrderingTerm.asc(a.createdAt)]))
          .watch();

  /// ownerId → number of attachments, for one kind of owner (list markers).
  Stream<Map<String, int>> watchCounts(EntityType type) {
    final count = _db.attachments.id.count();
    final q = _db.selectOnly(_db.attachments)
      ..addColumns([_db.attachments.ownerId, count])
      ..where(_db.attachments.ownerType.equalsValue(type))
      ..groupBy([_db.attachments.ownerId]);
    return q.watch().map(
      (rows) => {
        for (final r in rows) r.read(_db.attachments.ownerId)!: r.read(count)!,
      },
    );
  }

  /// Where the copy of [a] is on disk. A relative path that would lead
  /// outside the attachments folder (a damaged or hand-edited record) is
  /// treated as missing, never followed.
  Future<File> fileOf(Attachment a) async {
    if (p.isAbsolute(a.path)) return File(a.path);
    final root = (await _attachmentsDir()).path;
    final resolved = p.normalize(p.joinAll([root, ...a.path.split('/')]));
    return p.isWithin(root, resolved)
        ? File(resolved)
        : File(p.join(root, '.invalid', a.id));
  }

  Future<Attachment> add(EntityType type, String ownerId, File source) async {
    if (!await source.exists()) {
      throw AttachmentException(
        '“${p.basename(source.path)}” no longer exists where it was picked '
        'from. Pick it again.',
      );
    }
    final size = await source.length();
    if (size > maxBytes) {
      throw AttachmentException(
        '“${p.basename(source.path)}” is ${_mb(size)}; attachments can be up '
        'to ${_mb(maxBytes)}. Keep large files in a folder and put the path '
        'in the notes instead.',
      );
    }
    final dir = await _attachmentsDir();
    final id = newId();
    final folder = Directory(p.join(dir.path, id));
    await folder.create(recursive: true);
    final name = p.basename(source.path);
    try {
      await source.copy(p.join(folder.path, name));
      return await _db
          .into(_db.attachments)
          .insertReturning(
            AttachmentsCompanion.insert(
              id: Value(id),
              ownerType: type,
              ownerId: ownerId,
              fileName: name,
              path: '$id/$name',
              sizeBytes: Value(size),
            ),
          );
    } on Object {
      // Don't leave a half-copied file behind.
      if (await folder.exists()) await folder.delete(recursive: true);
      rethrow;
    }
  }

  /// Deletes the copy, then the record. A copy that can't be deleted (open
  /// in another app on Windows) throws and leaves the record, so it can be
  /// retried.
  Future<void> remove(Attachment a) async {
    final folder = (await fileOf(a)).parent;
    // Only ever delete the attachment's own folder inside the attachments
    // directory.
    final root = (await _attachmentsDir()).path;
    if (p.isWithin(root, folder.path) && await folder.exists()) {
      await _deleteFolder(folder);
    }
    await (_db.delete(_db.attachments)..where((x) => x.id.equals(a.id))).go();
  }

  /// Removes the copies of [gone], whose records are already deleted (after
  /// the transaction that deleted them committed). Never throws: returns the
  /// copies left on disk and why: one in use by another app, an old record
  /// pointing outside the attachments folder (never touched), or all of
  /// them, relative to that folder, when the folder can't be opened.
  Future<List<LeftFile>> removeFiles(Iterable<Attachment> gone) async {
    final String root;
    try {
      root = (await _attachmentsDir()).path;
    } on Object catch (e) {
      return [
        for (final a in gone)
          LeftFile(a.path, LeftFileReason.noFolder, error: '$e'),
      ];
    }
    final left = <LeftFile>[];
    for (final a in gone) {
      final file = await fileOf(a);
      final folder = file.parent;
      if (!p.isWithin(root, folder.path)) {
        if (await file.exists()) {
          left.add(LeftFile(file.path, LeftFileReason.outsideFolder));
        }
        continue;
      }
      try {
        if (await folder.exists()) await _deleteFolder(folder);
      } on Object {
        left.add(LeftFile(folder.path, LeftFileReason.inUse));
      }
    }
    return left;
  }

  /// Removes every attachment of [ownerIds] (when their owners are deleted
  /// for good). Copies that can't be deleted are skipped; their records go.
  Future<void> removeAllFor(EntityType type, Iterable<String> ownerIds) async {
    final list =
        await (_db.select(_db.attachments)..where(
              (a) => a.ownerType.equalsValue(type) & a.ownerId.isIn(ownerIds),
            ))
            .get();
    for (final a in list) {
      try {
        await remove(a);
      } on FileSystemException {
        await (_db.delete(
          _db.attachments,
        )..where((x) => x.id.equals(a.id))).go();
      }
    }
  }
}

String _mb(int bytes) => bytes >= 1024 * 1024 * 1024
    ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
