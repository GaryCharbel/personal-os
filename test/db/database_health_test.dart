import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    tmp = await Directory.systemTemp.createTemp('pos_health_test');
  });
  tearDown(() => tmp.delete(recursive: true));

  AppDatabase open(File f) => AppDatabase(NativeDatabase(f));

  test('a healthy database passes the startup check', () async {
    final file = File(p.join(tmp.path, 'ok.sqlite'));
    final db = open(file);
    await TaskRepository(
      db,
      ActivityRepository(db),
    ).create(title: 'Fine', environment: LifeEnvironment.work);
    await db.verifyReadable();
    await db.close();
  });

  test('a damaged table page fails the startup check', () async {
    final file = File(p.join(tmp.path, 'damaged.sqlite'));
    final db = open(file);
    final tasks = TaskRepository(db, ActivityRepository(db));
    for (var i = 0; i < 300; i++) {
      await tasks.create(
        title: 'Task $i ${'x' * 200}',
        environment: LifeEnvironment.work,
      );
    }
    await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.close();

    // Overwrite the middle of the file: the header (page 1) stays valid, so a
    // plain "SELECT 1" would still succeed.
    final bytes = await file.readAsBytes();
    final pageSize = (bytes[16] << 8) | bytes[17];
    final start = pageSize * ((bytes.length ~/ pageSize) ~/ 2);
    final damaged = Uint8List.fromList(bytes)
      ..fillRange(start, start + pageSize * 3, 0x5A);
    await file.writeAsBytes(damaged, flush: true);

    final reopened = open(file);
    await expectLater(reopened.verifyReadable(), throwsA(anything));
    await reopened.close();
  });
}
