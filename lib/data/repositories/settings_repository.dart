import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/models/app_settings.dart';
import '../db/app_database.dart';

class SettingsRepository {
  SettingsRepository(this._db);
  final AppDatabase _db;

  static const _key = 'app';

  /// Loads settings; unknown/corrupt values fall back to defaults so a bad
  /// settings row can never block startup.
  Future<AppSettings> load() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_key))).getSingleOrNull();
    if (row == null) return const AppSettings();
    try {
      return AppSettings.fromJson(
        jsonDecode(row.value) as Map<String, dynamic>,
      );
    } on Object {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: _key,
          value: jsonEncode(settings.toJson()),
          updatedAt: Value(DateTime.now()),
        ),
      );
}
