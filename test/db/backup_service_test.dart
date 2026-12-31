import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/backup/backup_service.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late BackupService backup;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_backup_test');
    backup = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
    );
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> seed() async {
    final activity = ActivityRepository(db);
    final projectId = await ProjectRepository(
      db,
      activity,
    ).create(name: 'Acme', environment: LifeEnvironment.work);
    final tag = await TagRepository(
      db,
    ).getOrCreate('dev', LifeEnvironment.work);
    final tasks = TaskRepository(db, activity);
    final t = await tasks.create(
      title: 'Ship landing page',
      environment: LifeEnvironment.work,
      projectId: projectId,
      tagIds: [tag.id],
      dueAt: DateTime(2026, 12, 11, 15),
      hasDueTime: true,
    );
    await tasks.addSubtask(t, 'Hero section');
    await SettingsRepository(
      db,
    ).save(const AppSettings(userName: 'Sam', use24h: true));
  }

  test('export → wipe → import restores every row exactly', () async {
    await seed();
    final before = await backup.exportData();
    final file = await backup.exportToFile(p.join(tmp.path, 'export.json'));
    await db.clearAll();
    expect(await db.select(db.tasks).get(), isEmpty);

    final count = await backup.importFromFile(file.path);
    expect(count, greaterThan(5));
    final after = await backup.exportData();
    expect(after['tables'], before['tables']);
    final task = (await db.select(db.tasks).get()).single;
    expect(task.dueAt!.toLocal(), DateTime(2026, 12, 11, 15));
    expect((await SettingsRepository(db).load()).use24h, isTrue);
  });

  test(
    'rejects files that are not backups, newer schemas, and broken links',
    () async {
      await seed();
      expect(
        () => backup.importData({'format': 'other'}),
        throwsA(isA<BackupException>()),
      );
      expect(
        () => backup.importData({
          'format': BackupService.format,
          'schemaVersion': 999,
          'tables': <String, Object?>{},
        }),
        throwsA(isA<BackupException>()),
      );
      final data = await backup.exportData();
      final tables = Map<String, Object?>.from(data['tables']! as Map);
      tables['projects'] = <Object?>[]; // task now points at a missing project
      await expectLater(
        backup.importData({...data, 'tables': tables}),
        throwsA(isA<BackupException>()),
      );
      // Failed import is rolled back: original data still there.
      expect(await db.select(db.tasks).get(), hasLength(1));
      expect(await db.select(db.projects).get(), hasLength(1));
    },
  );

  group('regressions from PR #9 review', () {
    test('restoring refreshes open lists', () async {
      await seed();
      final data = await backup.exportData();
      await db.clearAll();
      final seen = <int>[];
      final sub = db.select(db.tasks).watch().listen((r) => seen.add(r.length));
      await pumpEventQueue();
      expect(seen.last, 0);
      await backup.importData(data);
      await pumpEventQueue();
      expect(seen.last, 1, reason: 'watchers see the restored rows');
      await sub.cancel();
    });

    test('a schema v1 backup gets the v2 series start backfill', () async {
      await seed();
      final due = DateTime(2027, 1, 31, 10);
      await TaskRepository(db, ActivityRepository(db)).create(
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        dueAt: due,
        hasDueTime: true,
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
        ),
      );
      final data = await backup.exportData();
      // Make it look like a v1 file: no series_start column at all.
      final tables = Map<String, Object?>.from(data['tables']! as Map);
      tables['tasks'] = [
        for (final row in tables['tasks']! as List)
          Map<String, Object?>.from(row as Map)..remove('series_start'),
      ];
      await backup.importData({...data, 'schemaVersion': 1, 'tables': tables});
      final rent = (await db.select(db.tasks).get()).singleWhere(
        (t) => t.title == 'Pay rent',
      );
      expect(rent.seriesStart!.toLocal(), due);
      final plain = (await db.select(db.tasks).get()).singleWhere(
        (t) => t.title != 'Pay rent',
      );
      expect(plain.seriesStart, isNull, reason: 'only recurring tasks');
    });

    test('exporting over an existing file replaces it', () async {
      final path = p.join(tmp.path, 'export.json');
      await File(path).writeAsString('old');
      await seed();
      final file = await backup.exportToFile(path);
      expect(await file.readAsString(), contains(BackupService.format));
      expect(File('$path.tmp').existsSync(), isFalse);
    });
  });

  test('createBackup rotates old files', () async {
    await seed();
    for (var i = 0; i < 4; i++) {
      await backup.createBackup(keep: 2, now: DateTime(2026, 12, 1 + i));
    }
    final files = await backup.listBackups();
    expect(files, hasLength(2));
    expect(p.basename(files.first.path), contains('2026-12-04'));
  });

  test('beforeReplace runs once a valid backup is about to replace the data, '
      'while the old rows are still there; never for a refused file', () async {
    // An empty backup, restored over seeded data: tasks the hook sees can
    // only be the current ones.
    final data = await backup.exportData();
    await seed();
    final tasksBefore = (await db.select(db.tasks).get()).length;
    final tasksSeen = <int>[];
    final hooked = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
      beforeReplace: () async =>
          tasksSeen.add((await db.select(db.tasks).get()).length),
    );
    await expectLater(
      hooked.importData({'format': 'other'}),
      throwsA(isA<BackupException>()),
    );
    expect(tasksSeen, isEmpty);
    await hooked.importData(data);
    expect(tasksBefore, greaterThan(0));
    expect(tasksSeen, [tasksBefore]);
    expect(await db.select(db.tasks).get(), isEmpty);
  });

  test('afterReplace runs once the backup has replaced the data, before open '
      'views re-read; never for a refused file', () async {
    final data = await backup.exportData();
    await seed();
    final tasksSeen = <int>[];
    final hooked = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
      afterReplace: () async =>
          tasksSeen.add((await db.select(db.tasks).get()).length),
    );
    await expectLater(
      hooked.importData({'format': 'other'}),
      throwsA(isA<BackupException>()),
    );
    expect(tasksSeen, isEmpty);
    await hooked.importData(data);
    expect(tasksSeen, [0]);
  });

  test('a failing afterReplace never fails the restore', () async {
    final data = await backup.exportData();
    await seed();
    final hooked = BackupService(
      db,
      backupDir: () async => Directory(p.join(tmp.path, 'backups')),
      afterReplace: () async => throw StateError('made up'),
    );
    await hooked.importData(data);
    expect(await db.select(db.tasks).get(), isEmpty);
  });

  test('an export holds only the database tables (never the spend file)', () {
    return backup.exportData().then((data) {
      expect(
        data.keys,
        unorderedEquals(['format', 'schemaVersion', 'exportedAt', 'tables']),
      );
      expect(
        (data['tables']! as Map).keys,
        unorderedEquals(db.allTables.map((t) => t.actualTableName)),
      );
    });
  });

  test('isDue respects the frequency', () {
    final now = DateTime(2026, 12, 10);
    expect(BackupService.isDue(null, 1, now), isTrue);
    expect(
      BackupService.isDue(now.subtract(const Duration(hours: 5)), 1, now),
      isFalse,
    );
    expect(
      BackupService.isDue(now.subtract(const Duration(days: 2)), 1, now),
      isTrue,
    );
    expect(
      BackupService.isDue(now.subtract(const Duration(days: 2)), 7, now),
      isFalse,
    );
  });
}
