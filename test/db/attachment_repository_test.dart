import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late Directory store;
  late AttachmentRepository repo;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_attach_test');
    store = Directory(p.join(tmp.path, 'attachments'));
    repo = AttachmentRepository(db, () async => store, maxBytes: 1024);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<File> source(String name, String content) async =>
      File(p.join(tmp.path, name))..writeAsStringSync(content);

  test('adds a copy, stored relative to the attachments folder', () async {
    final original = await source('brief.txt', 'hello');
    final a = await repo.add(EntityType.task, 't1', original);
    expect(a.path, '${a.id}/brief.txt', reason: 'relative, portable');
    expect(a.sizeBytes, 5);
    final copy = await repo.fileOf(a);
    expect(copy.readAsStringSync(), 'hello');
    expect(p.isWithin(store.path, copy.path), isTrue);

    original.deleteSync();
    expect(copy.existsSync(), isTrue, reason: 'independent of the original');
  });

  test('older rows with an absolute path still resolve', () async {
    final a = await repo.add(EntityType.task, 't1', await source('a.txt', 'x'));
    final absolute = (await repo.fileOf(a)).path;
    final legacy = a.copyWith(path: absolute);
    expect((await repo.fileOf(legacy)).path, absolute);
  });

  test('removing deletes only that attachment’s own folder', () async {
    final keep = await repo.add(
      EntityType.task,
      't1',
      await source('k.txt', 'k'),
    );
    final gone = await repo.add(
      EntityType.task,
      't1',
      await source('g.txt', 'g'),
    );
    await repo.remove(gone);
    expect((await repo.fileOf(gone)).existsSync(), isFalse);
    expect((await repo.fileOf(keep)).existsSync(), isTrue);
    expect(await repo.watchFor(EntityType.task, 't1').first, hasLength(1));
  });

  test('counts per task', () async {
    await repo.add(EntityType.task, 't1', await source('1.txt', '1'));
    await repo.add(EntityType.task, 't1', await source('2.txt', '2'));
    await repo.add(EntityType.task, 't2', await source('3.txt', '3'));
    await repo.add(EntityType.note, 'n1', await source('4.txt', '4'));
    expect(await repo.watchCounts(EntityType.task).first, {'t1': 2, 't2': 1});
  });

  test(
    'refuses files over the limit, and missing ones, with a reason',
    () async {
      final big = await source('big.bin', 'x' * 2048);
      expect(
        () => repo.add(EntityType.task, 't1', big),
        throwsA(
          isA<AttachmentException>().having(
            (e) => e.message,
            'message',
            contains('can be up to'),
          ),
        ),
      );
      expect(
        () =>
            repo.add(EntityType.task, 't1', File(p.join(tmp.path, 'nope.txt'))),
        throwsA(isA<AttachmentException>()),
      );
      expect(await repo.watchFor(EntityType.task, 't1').first, isEmpty);
    },
  );

  group('regressions from the attachments review', () {
    test('a path leading outside the folder is treated as missing', () async {
      final a = await repo.add(
        EntityType.task,
        't1',
        await source('a.txt', 'a'),
      );
      final evil = a.copyWith(path: '../../outside.txt');
      final f = await repo.fileOf(evil);
      expect(p.isWithin(store.path, f.path), isTrue);
      expect(f.existsSync(), isFalse);
    });

    test('purging a task removes its attachments', () async {
      final tasks = TaskRepository(
        db,
        ActivityRepository(db),
        attachments: repo,
      );
      final id = await tasks.create(
        title: 'T',
        environment: LifeEnvironment.work,
      );
      final a = await repo.add(EntityType.task, id, await source('x.txt', 'x'));
      final copy = await repo.fileOf(a);
      await tasks.softDelete([id]);
      await ArchivePurgeRepository(db, repo).purge(EntityType.task, id);
      expect(copy.existsSync(), isFalse);
      expect(await repo.watchFor(EntityType.task, id).first, isEmpty);
    });

    test(
      'a copy that can’t be deleted keeps its record (Windows locks open files)',
      () async {
        final a = await repo.add(
          EntityType.task,
          't1',
          await source('l.txt', 'l'),
        );
        final handle = (await repo.fileOf(a)).openSync(mode: FileMode.append);
        try {
          await expectLater(
            repo.remove(a),
            throwsA(isA<FileSystemException>()),
          );
          expect(
            await repo.watchFor(EntityType.task, 't1').first,
            hasLength(1),
          );
        } finally {
          handle.closeSync();
        }
        await repo.remove(a);
        expect(await repo.watchFor(EntityType.task, 't1').first, isEmpty);
      },
      skip: Platform.isWindows ? false : 'only Windows locks open files',
    );
  });
}
