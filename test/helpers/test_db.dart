import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:personal_os/data/db/app_database.dart';

/// Fresh in-memory database with the production schema and pragmas.
AppDatabase newTestDatabase() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return AppDatabase(NativeDatabase.memory());
}
