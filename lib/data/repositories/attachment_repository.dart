import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../db/app_database.dart';

/// Files attached to tasks/projects/notes. The original file is *copied*
/// into the app's attachments folder so moving/deleting the source never
/// breaks the link.
class AttachmentRepository {
  AttachmentRepository(this._db, this._attachmentsDir);
  final AppDatabase _db;
  final Future<Directory> Function() _attachmentsDir;

  Stream<List<Attachment>> watchFor(EntityType type, String ownerId) =>
      (_db.select(_db.attachments)
            ..where(
              (a) => a.ownerType.equalsValue(type) & a.ownerId.equals(ownerId),
            )
            ..orderBy([(a) => OrderingTerm.asc(a.createdAt)]))
          .watch();

  Future<Attachment> add(EntityType type, String ownerId, File source) async {
    if (!await source.exists()) {
      throw FileSystemException('The file no longer exists', source.path);
    }
    final dir = await _attachmentsDir();
    final id = newId();
    final folder = Directory(p.join(dir.path, id));
    await folder.create(recursive: true);
    final name = p.basename(source.path);
    final copy = await source.copy(p.join(folder.path, name));
    return _db
        .into(_db.attachments)
        .insertReturning(
          AttachmentsCompanion.insert(
            id: Value(id),
            ownerType: type,
            ownerId: ownerId,
            fileName: name,
            path: copy.path,
            sizeBytes: Value(await copy.length()),
          ),
        );
  }

  Future<void> remove(Attachment a) async {
    await (_db.delete(_db.attachments)..where((x) => x.id.equals(a.id))).go();
    final folder = Directory(p.dirname(a.path));
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
