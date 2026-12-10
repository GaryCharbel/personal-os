import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

String newId() => _uuid.v7();

/// Every entity row: UUIDv7 primary key + created/updated timestamps.
///
/// Timestamps are stored as UTC epoch seconds (drift's default), so they are
/// unambiguous across timezone changes; the UI converts to local time.
mixin EntityColumns on Table {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
  DateTimeColumn get updatedAt => dateTime().clientDefault(DateTime.now)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Soft deletion: rows with a `deletedAt` are hidden everywhere and purged
/// from the Archive screen.
mixin SoftDelete on Table {
  DateTimeColumn get deletedAt => dateTime().nullable()();
}
