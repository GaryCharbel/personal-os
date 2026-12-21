import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late NoteRepository notes;

  setUp(() {
    db = newTestDatabase();
    notes = NoteRepository(db, ActivityRepository(db));
  });
  tearDown(() => db.close());

  Future<String> add(String title, {String body = ''}) =>
      notes.create(environment: LifeEnvironment.work, title: title, body: body);

  /// Puts note [id]'s "edited" time in the past, so a later change shows.
  Future<DateTime> age(String id) async {
    final then = DateTime(2026, 1, 5, 10);
    await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
      NotesCompanion(updatedAt: Value(then)),
    );
    return then;
  }

  test('a new note is saved trimmed, and logged', () async {
    final id = await add('  Trip  ', body: 'Book flights\n');
    final n = (await notes.getNote(id))!;
    expect(n.title, 'Trip');
    expect(n.body, 'Book flights\n');
    expect(n.pinned, isFalse);
    final log = await db.select(db.activityLogs).get();
    expect(log.single.action, 'created');
    expect(log.single.details, 'Trip');
  });

  test('pinned first, then most recently edited; by side', () async {
    final a = await add('A');
    final b = await add('B');
    final c = await add('C');
    await age(a);
    await (db.update(db.notes)..where((n) => n.id.equals(b))).write(
      NotesCompanion(updatedAt: Value(DateTime(2026, 1, 7))),
    );
    await (db.update(db.notes)..where((n) => n.id.equals(c))).write(
      NotesCompanion(updatedAt: Value(DateTime(2026, 1, 6))),
    );
    await notes.setPinned(a, pinned: true);
    await notes.create(environment: LifeEnvironment.personal, title: 'Mine');
    expect((await notes.watchAll().first).map((n) => n.title), [
      'A',
      'Mine',
      'B',
      'C',
    ]);
    expect(
      (await notes.watchAll(environment: LifeEnvironment.work).first).map(
        (n) => n.title,
      ),
      ['A', 'B', 'C'],
    );
  });

  test('editing changes the text and the "edited" time', () async {
    final id = await add('Trip', body: 'Book flights');
    final then = await age(id);
    expect(await notes.edit(id, title: ' Trip to Rome ', body: 'Done'), isTrue);
    final n = (await notes.getNote(id))!;
    expect(n.title, 'Trip to Rome');
    expect(n.body, 'Done');
    expect(n.updatedAt.isAfter(then), isTrue);
  });

  test('saving a note as it was is not an edit', () async {
    final id = await add('Trip', body: 'Book flights');
    final then = await age(id);
    expect(await notes.edit(id, title: 'Trip ', body: 'Book flights'), isTrue);
    expect((await notes.getNote(id))!.updatedAt, then);
  });

  test('pinning is not an edit either', () async {
    final id = await add('Trip');
    final then = await age(id);
    expect(await notes.setPinned(id, pinned: true), isTrue);
    final n = (await notes.getNote(id))!;
    expect(n.pinned, isTrue);
    expect(n.updatedAt, then);
    expect(await notes.setPinned(id, pinned: false), isTrue);
    expect((await notes.getNote(id))!.pinned, isFalse);
  });

  test('deleting hides it; restoring puts it back as it was', () async {
    final id = await add('Trip');
    final then = await age(id);
    expect(await notes.softDelete(id), isTrue);
    expect(await notes.watchAll().first, isEmpty);
    expect((await notes.watchDeleted().first).single.id, id);
    expect(await notes.restore(id), isTrue);
    final n = (await notes.watchAll().first).single;
    expect(n.deletedAt, isNull);
    expect(n.updatedAt, then);
  });

  test('a deleted or missing note is not changed, and says so', () async {
    final id = await add('Trip', body: 'Text');
    await notes.softDelete(id);
    expect(await notes.edit(id, title: 'Other', body: 'x'), isFalse);
    expect(await notes.setPinned(id, pinned: true), isFalse);
    expect(await notes.softDelete(id), isFalse);
    final n = (await notes.getNote(id))!;
    expect(n.title, 'Trip');
    expect(n.pinned, isFalse);

    expect(await notes.edit('nope', title: 'x', body: 'y'), isFalse);
    expect(await notes.setPinned('nope', pinned: true), isFalse);
    expect(await notes.softDelete('nope'), isFalse);
    expect(await notes.restore('nope'), isFalse);
  });
  group('tags', () {
    Future<List<String>> names(String id) async => [
      for (final t in await notes.getNoteTags(id)) t.name,
    ];

    test(
      'a new note with tags: made once per side, whatever the capitals',
      () async {
        final a = await notes.create(
          environment: LifeEnvironment.work,
          title: 'A',
          tags: ['#Travel', ' école ', 'travel', ''],
        );
        final b = await notes.create(
          environment: LifeEnvironment.work,
          title: 'B',
          tags: ['TRAVEL', 'École'],
        );
        expect(await names(a), ['Travel', 'école']);
        expect(await names(b), ['Travel', 'école']);
        expect(await db.select(db.tags).get(), hasLength(2));
        // The other side has its own.
        final c = await notes.create(
          environment: LifeEnvironment.personal,
          title: 'C',
          tags: ['travel'],
        );
        expect(await db.select(db.tags).get(), hasLength(3));
        expect(
          (await notes.getNoteTags(c)).single.environment,
          LifeEnvironment.personal,
        );
      },
    );

    test('editing sets the tags to exactly those given; not an edit', () async {
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'A',
        body: 'B',
        tags: ['one', 'two'],
      );
      final then = await age(id);
      expect(
        await notes.edit(id, title: 'A', body: 'B', tags: ['two', 'three']),
        isTrue,
      );
      expect(await names(id), ['three', 'two']);
      expect((await notes.getNote(id))!.updatedAt, then);
      // Without tags given, they stay.
      expect(await notes.edit(id, title: 'A', body: 'B2'), isTrue);
      expect(await names(id), ['three', 'two']);
      // A tag taken off stays for other notes.
      expect(await db.select(db.tags).get(), hasLength(3));
    });

    test('tags by note, live', () async {
      final a = await notes.create(
        environment: LifeEnvironment.work,
        title: 'A',
        tags: ['b', 'a'],
      );
      await add('No tags');
      final map = await notes.watchTagsByNote().first;
      expect(map.keys, [a]);
      expect(map[a]!.map((t) => t.name), ['a', 'b']);
    });

    test('a deleted note takes no tags', () async {
      final id = await add('A');
      await notes.softDelete(id);
      expect(await notes.edit(id, title: 'A', body: '', tags: ['x']), isFalse);
      expect(await db.select(db.tags).get(), isEmpty);
    });
  });
  group('a note and its project', () {
    late ProjectRepository projects;
    setUp(() => projects = ProjectRepository(db, ActivityRepository(db)));

    Future<String> project(
      String name, {
      LifeEnvironment env = LifeEnvironment.work,
    }) => projects.create(name: name, environment: env);

    test('linked when written, changed and taken off; not an edit', () async {
      final site = await project('Website');
      final app = await project('App');
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Plan',
        projectId: site,
      );
      expect((await notes.getNote(id))!.projectId, site);
      final then = await age(id);
      expect(
        await notes.edit(id, title: 'Plan', body: '', projectId: Value(app)),
        isTrue,
      );
      expect((await notes.getNote(id))!.projectId, app);
      expect((await notes.watchAll(projectId: app).first).single.id, id);
      expect(await notes.watchAll(projectId: site).first, isEmpty);
      expect(
        await notes.edit(
          id,
          title: 'Plan',
          body: '',
          projectId: const Value(null),
        ),
        isTrue,
      );
      final n = (await notes.getNote(id))!;
      expect(n.projectId, isNull);
      expect(n.updatedAt, then);
      // Not given: stays as it is.
      await notes.edit(id, title: 'Plan', body: '', projectId: Value(site));
      await notes.edit(id, title: 'Plan 2', body: '');
      expect((await notes.getNote(id))!.projectId, site);
    });

    test('each project’s history says a note came or went', () async {
      final site = await project('Website');
      final app = await project('App');
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Plan',
        projectId: site,
      );
      await notes.edit(id, title: 'Plan', body: '', projectId: Value(app));
      await notes.edit(
        id,
        title: 'Plan',
        body: '',
        projectId: const Value(null),
      );
      // (saving again as it is logs nothing)
      await notes.edit(
        id,
        title: 'Plan',
        body: '',
        projectId: const Value(null),
      );
      List<String> of(List<ActivityLog> log, String projectId) => [
        for (final a in log)
          if (a.projectId == projectId && a.entityType == EntityType.note)
            '${a.action} ${a.details}',
      ];
      final log = await db.select(db.activityLogs).get();
      expect(of(log, site), ['created Plan', 'unlinked Plan']);
      expect(of(log, app), ['linked Plan', 'unlinked Plan']);
    });

    test(
      'a project on the other side, or gone, is refused; nothing changes',
      () async {
        final home = await project('Home', env: LifeEnvironment.personal);
        final gone = await project('Gone');
        await projects.softDelete(gone);
        final id = await add('Plan');
        await expectLater(
          notes.edit(id, title: 'Changed', body: '', projectId: Value(home)),
          throwsA(
            isA<NoteLinkException>().having(
              (e) => e.message,
              'message',
              allOf(contains('Personal project'), contains('Work note')),
            ),
          ),
        );
        await expectLater(
          notes.edit(id, title: 'Changed', body: '', projectId: Value(gone)),
          throwsA(isA<NoteLinkException>()),
        );
        await expectLater(
          notes.create(
            environment: LifeEnvironment.work,
            title: 'New',
            projectId: home,
          ),
          throwsA(isA<NoteLinkException>()),
        );
        final n = (await notes.getNote(id))!;
        expect(n.title, 'Plan');
        expect(n.projectId, isNull);
        expect(await notes.watchAll().first, hasLength(1));
      },
    );

    test(
      'a note keeps its link when its project is deleted (for Undo)',
      () async {
        final site = await project('Website');
        final id = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Plan',
          projectId: site,
        );
        await projects.softDelete(site);
        // Saving it as it is doesn't trip over the deleted project.
        expect(
          await notes.edit(
            id,
            title: 'Plan',
            body: 'x',
            projectId: Value(site),
          ),
          isTrue,
        );
        expect((await notes.getNote(id))!.projectId, site);
      },
    );
  });
  group('a note and its task', () {
    late TaskRepository tasks;
    setUp(() => tasks = TaskRepository(db, ActivityRepository(db)));

    test('linked when written, taken off later; not an edit', () async {
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
      );
      expect((await notes.watchAll(taskId: task).first).single.id, id);
      final then = await age(id);
      // Not given: stays.
      await notes.edit(id, title: 'Venue options', body: 'x');
      expect((await notes.getNote(id))!.taskId, task);
      await age(id);
      expect(
        await notes.edit(
          id,
          title: 'Venue options',
          body: 'x',
          taskId: const Value(null),
        ),
        isTrue,
      );
      final n = (await notes.getNote(id))!;
      expect(n.taskId, isNull);
      expect(n.updatedAt, then);
      expect(await notes.watchAll(taskId: task).first, isEmpty);
    });

    test('a task on the other side, or deleted, is refused', () async {
      final mine = await tasks.create(
        title: 'Dentist',
        environment: LifeEnvironment.personal,
      );
      final gone = await tasks.create(
        title: 'Old',
        environment: LifeEnvironment.work,
      );
      await tasks.softDelete([gone]);
      await expectLater(
        notes.create(
          environment: LifeEnvironment.work,
          title: 'N',
          taskId: mine,
        ),
        throwsA(
          isA<NoteLinkException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Personal task'), contains('Work note')),
          ),
        ),
      );
      await expectLater(
        notes.create(
          environment: LifeEnvironment.work,
          title: 'N',
          taskId: gone,
        ),
        throwsA(isA<NoteLinkException>()),
      );
      expect(await notes.watchAll().first, isEmpty);
    });

    test(
      'linking by edit checks the task too; a refusal changes nothing',
      () async {
        final mine = await tasks.create(
          title: 'Dentist',
          environment: LifeEnvironment.personal,
        );
        final ok = await tasks.create(
          title: 'Book venue',
          environment: LifeEnvironment.work,
        );
        final id = await add('Plan');
        await expectLater(
          notes.edit(id, title: 'Changed', body: '', taskId: Value(mine)),
          throwsA(isA<NoteLinkException>()),
        );
        expect((await notes.getNote(id))!.title, 'Plan');
        expect(
          await notes.edit(id, title: 'Plan', body: '', taskId: Value(ok)),
          isTrue,
        );
        expect((await notes.getNote(id))!.taskId, ok);
      },
    );

    test('a task moved to the other side takes its notes along', () async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
        projectId: site,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
        projectId: site,
        tags: ['venues'],
      );
      final other = await add('Stays');
      final then = await age(id);
      await tasks.moveToEnvironment([task], LifeEnvironment.personal);
      final n = (await notes.getNote(id))!;
      expect(n.environment, LifeEnvironment.personal);
      expect(n.taskId, task);
      // (the project and the tag stay on the Work side)
      expect(n.projectId, isNull);
      expect(await notes.getNoteTags(id), isEmpty);
      expect(n.updatedAt, then);
      expect((await notes.getNote(other))!.environment, LifeEnvironment.work);
      // The project's history says the note left it.
      final log = await (db.select(
        db.activityLogs,
      )..where((l) => l.action.equals('unlinked'))).get();
      expect(log.single.entityId, id);
      expect(log.single.projectId, site);
      expect(log.single.details, 'Venue options');
      // And that the task left it.
      final moved =
          (await (db.select(
            db.activityLogs,
          )..where((l) => l.entityId.equals(task))).get()).where(
            (l) => l.action == 'moved to Personal',
          );
      expect(moved.single.projectId, site);
    });

    test(
      'a project moved to the other side takes its tasks’ notes along',
      () async {
        final projects = ProjectRepository(db, ActivityRepository(db));
        final site = await projects.create(
          name: 'Website',
          environment: LifeEnvironment.work,
        );
        final task = await tasks.create(
          title: 'Book venue',
          environment: LifeEnvironment.work,
          projectId: site,
        );
        // Linked to the task only, and to the project only.
        final ofTask = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Venue options',
          taskId: task,
          tags: ['venues'],
        );
        final ofProject = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Plan',
          projectId: site,
        );
        // Linked to the task and to another project.
        final shop = await projects.create(
          name: 'Shop',
          environment: LifeEnvironment.work,
        );
        final ofTaskElsewhere = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Catering',
          taskId: task,
          projectId: shop,
        );
        // Linked to the task and to the project itself.
        final ofBoth = await notes.create(
          environment: LifeEnvironment.work,
          title: 'Guest list',
          taskId: task,
          projectId: site,
        );
        Future<List<ActivityLog>> logOf(String note) => (db.select(
          db.activityLogs,
        )..where((l) => l.entityId.equals(note))).get();
        final bothBefore = await logOf(ofBoth);
        await projects.moveToEnvironment(site, LifeEnvironment.personal);
        final a = (await notes.getNote(ofTask))!;
        expect(a.environment, LifeEnvironment.personal);
        expect(a.taskId, task);
        expect(await notes.getNoteTags(ofTask), isEmpty);
        final b = (await notes.getNote(ofProject))!;
        expect(b.environment, LifeEnvironment.personal);
        expect(b.projectId, site);
        final c = (await notes.getNote(ofTaskElsewhere))!;
        expect(c.environment, LifeEnvironment.personal);
        expect(c.projectId, isNull);
        // Only the project it left says so.
        final log = await (db.select(
          db.activityLogs,
        )..where((l) => l.action.equals('unlinked'))).get();
        expect(log.single.entityId, ofTaskElsewhere);
        expect(log.single.projectId, shop);
        expect(log.single.details, 'Catering');
        // In both: moves once, keeps both links, and its history is as it was.
        final d = (await notes.getNote(ofBoth))!;
        expect(d.environment, LifeEnvironment.personal);
        expect(d.taskId, task);
        expect(d.projectId, site);
        expect(
          (await logOf(ofBoth)).map((l) => l.id),
          bothBefore.map((l) => l.id),
        );
      },
    );

    test('a project moved to the other side leaves a note of another task with '
        'its task, off the project', () async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final site = await projects.create(
        name: 'Website',
        environment: LifeEnvironment.work,
      );
      // A task outside the project; the note is in both.
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
        projectId: site,
        tags: ['venues'],
      );
      final then = await age(id);
      await projects.moveToEnvironment(site, LifeEnvironment.personal);
      final n = (await notes.getNote(id))!;
      expect(n.environment, LifeEnvironment.work);
      expect(n.taskId, task);
      expect(n.projectId, isNull);
      expect((await notes.getNoteTags(id)).map((t) => t.name), ['venues']);
      expect(n.updatedAt, then);
      // The project's history says the note left it.
      final log = await (db.select(
        db.activityLogs,
      )..where((l) => l.action.equals('unlinked'))).get();
      expect(log.single.entityId, id);
      expect(log.single.projectId, site);
      expect(log.single.details, 'Venue options');
    });

    test('a note keeps its link when its task is deleted (for Undo)', () async {
      final task = await tasks.create(
        title: 'Book venue',
        environment: LifeEnvironment.work,
      );
      final id = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Venue options',
        taskId: task,
      );
      await tasks.softDelete([task]);
      expect(
        await notes.edit(id, title: 'Venue', body: '', taskId: Value(task)),
        isTrue,
      );
      expect((await notes.getNote(id))!.taskId, task);
    });
  });
}
