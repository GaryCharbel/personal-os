import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';

import '../generated_migrations/app_database/generated/schema.dart';
import '../helpers/test_db.dart';

/// Guards the "never lose user data" rule:
/// - a fresh install produces exactly the exported current schema;
/// - every exported historical version upgrades to the current schema.
/// When `schemaVersion` is bumped, `dart run drift_dev make-migrations`
/// exports the new version and these tests cover the new step automatically.
void main() {
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('every schema version has an exported snapshot', () {
    final db = newTestDatabase();
    addTearDown(db.close);
    expect(
      GeneratedHelper.versions,
      contains(db.schemaVersion),
      reason: 'Run `dart run drift_dev make-migrations` after changing tables.',
    );
  });

  test('a fresh database matches the exported current schema', () async {
    final db = newTestDatabase();
    addTearDown(db.close);
    final current = GeneratedHelper.versions.last;
    // Opening runs onCreate; validate against the exported snapshot.
    await db.customSelect('SELECT 1').get();
    await verifier.migrateAndValidate(db, current);
  });

  for (final from in GeneratedHelper.versions) {
    test('upgrades from v$from to the current schema', () async {
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, db.schemaVersion);
    });
  }

  test('foreign keys are enforced', () async {
    final db = newTestDatabase();
    addTearDown(db.close);
    final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
    expect(fk.data.values.first, 1);
  });
}
