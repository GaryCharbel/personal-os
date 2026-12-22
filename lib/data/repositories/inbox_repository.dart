import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Thrown for Inbox text that can't be kept, with a message that says what
/// to do.
class InboxException implements Exception {
  const InboxException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Raw captures waiting to be organised: the Inbox. An item stays until it
/// is deleted or organised (made into a task, note, reminder or event).
class InboxRepository {
  InboxRepository(this._db);
  final AppDatabase _db;

  /// The most an item can hold (the column's limit).
  static const maxLength = 4000;

  /// [content]'s length as kept (trimmed) and as the database counts it:
  /// UTF-16 units, so an emoji counts as two. The editor's counter uses the
  /// same.
  static int lengthOf(String content) => content.trim().length;

  $InboxItemsTable get _i => _db.inboxItems;

  /// Waiting (not deleted, not processed), and with [env] on that side or
  /// on none (an item without a side belongs to both). The one rule for
  /// the list and its count.
  Expression<bool> _waiting($InboxItemsTable i, LifeEnvironment? env) {
    final open = i.deletedAt.isNull() & i.processedAt.isNull();
    if (env == null) return open;
    return open & (i.environment.equalsValue(env) | i.environment.isNull());
  }

  /// What's waiting, newest first. With [env], that side's items and the
  /// ones kept without a side (they belong to both).
  Stream<List<InboxItem>> watchOpen({LifeEnvironment? env}) {
    final s = _db.select(_i)..where((i) => _waiting(i, env));
    s.orderBy([
      (i) => OrderingTerm.desc(i.createdAt),
      // (captures in the same second: the later one first)
      (i) => OrderingTerm.desc(i.rowId),
    ]);
    return s.watch();
  }

  /// How many items [watchOpen] lists for [env].
  Stream<int> watchOpenCount({LifeEnvironment? env}) {
    final count = _i.id.count();
    final q = _db.selectOnly(_i)
      ..addColumns([count])
      ..where(_waiting(_i, env));
    return q.watchSingle().map((r) => r.read(count) ?? 0);
  }

  Future<InboxItem?> getItem(String id) =>
      (_db.select(_i)..where((i) => i.id.equals(id))).getSingleOrNull();

  /// Keeps [content] (trimmed) as a new item and returns its id. Throws an
  /// [InboxException] saying what to do when there's nothing to keep or it
  /// is longer than [maxLength].
  Future<String> add(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async {
    final text = content.trim();
    final length = lengthOf(text);
    if (text.isEmpty) {
      throw const InboxException(
        'There’s nothing to keep: type what you want to remember first.',
      );
    }
    if (length > maxLength) {
      throw InboxException(
        'That’s $length characters; an Inbox item holds up to '
        '$maxLength. Shorten it, or keep it as a note instead.',
      );
    }
    final id = newId();
    await _db
        .into(_i)
        .insert(
          InboxItemsCompanion.insert(
            id: Value(id),
            content: text,
            kind: Value(kind),
            environment: Value(env),
          ),
        );
    return id;
  }

  /// Makes waiting item [id] into a [type] (a task, note, reminder or
  /// event): runs [create], which adds it and returns its id, and marks the
  /// item processed, linked to it, in one transaction, so either both
  /// happen or neither does (nothing duplicated, nothing lost). Returns the
  /// new id, or null when the item isn't waiting any more (organised or
  /// deleted meanwhile, or gone): then [create] isn't run. An error from
  /// [create] undoes everything and is passed on.
  Future<String?> organise(
    String id,
    EntityType type,
    Future<String> Function() create,
  ) => _db.transaction(() async {
    final item = await getItem(id);
    if (item == null || item.deletedAt != null || item.processedAt != null) {
      return null;
    }
    final resultId = await create();
    final now = DateTime.now();
    await (_db.update(_i)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(
        processedAt: Value(now),
        updatedAt: Value(now),
        resultType: Value(type),
        resultId: Value(resultId),
      ),
    );
    return resultId;
  });

  /// Undoes [organise] on item [id]: runs [remove] on what it became and
  /// puts the item back in the Inbox, in one transaction. False when the
  /// item isn't organised (already back, or gone): then [remove] isn't run.
  /// An error from [remove] undoes everything and is passed on.
  Future<bool> unorganise(
    String id,
    Future<void> Function(EntityType type, String resultId) remove,
  ) => _db.transaction(() async {
    final item = await getItem(id);
    final type = item?.resultType, resultId = item?.resultId;
    if (item == null ||
        item.processedAt == null ||
        type == null ||
        resultId == null) {
      return false;
    }
    await remove(type, resultId);
    await (_db.update(_i)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(
        processedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
        resultType: const Value(null),
        resultId: const Value(null),
      ),
    );
    return true;
  });

  /// Deletes item [id] (it can be restored). False when it's already gone.
  Future<bool> softDelete(String id) async {
    final n =
        await (_db.update(_i)
              ..where((i) => i.id.equals(id) & i.deletedAt.isNull()))
            .write(InboxItemsCompanion(deletedAt: Value(DateTime.now())));
    return n > 0;
  }

  /// Brings a deleted item back to the Inbox, waiting. False when it isn't
  /// deleted (already back, or deleted for good): then nothing is written.
  Future<bool> restore(String id) async {
    final n =
        await (_db.update(_i)
              ..where((i) => i.id.equals(id) & i.deletedAt.isNotNull()))
            .write(const InboxItemsCompanion(deletedAt: Value(null)));
    return n > 0;
  }

  /// Deleted items (the Archive's), the most recently deleted first. A
  /// processed one (organised into a task, note or event) isn't a deleted
  /// item, so it's left out even if it was deleted.
  Stream<List<InboxItem>> watchDeleted() =>
      (_db.select(_i)
            ..where((i) => i.deletedAt.isNotNull() & i.processedAt.isNull())
            ..orderBy([(i) => OrderingTerm.desc(i.deletedAt)]))
          .watch();
}
