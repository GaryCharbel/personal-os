import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/archive/application/archive.dart';

final _made = DateTime(2026, 11, 1);
const _work = LifeEnvironment.work;
const _personal = LifeEnvironment.personal;

Task _task(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
  String? projectId,
}) => Task(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  title: 'Task $id',
  description: '',
  environment: env,
  projectId: projectId,
  priority: Priority.none,
  status: TaskStatus.todo,
  hasDueTime: false,
  notes: '',
  sortOrder: 0,
);

Project _project(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
}) => Project(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  name: 'Project $id',
  description: '',
  environment: env,
  status: ProjectStatus.active,
  priority: Priority.none,
  color: 0xFF4D8DFF,
  notes: '',
  sortOrder: 0,
);

Event _event(String id, DateTime? deletedAt, {LifeEnvironment env = _work}) =>
    Event(
      id: id,
      createdAt: _made,
      updatedAt: _made,
      deletedAt: deletedAt,
      title: 'Event $id',
      description: '',
      environment: env,
      location: '',
      startAt: _made,
      endAt: _made.add(const Duration(hours: 1)),
      allDay: false,
    );

Reminder _reminder(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
  String? eventId,
}) => Reminder(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  title: 'Reminder $id',
  notes: '',
  environment: env,
  type: ReminderType.oneTime,
  status: ReminderStatus.active,
  remindAt: _made,
  eventId: eventId,
);

Note _note(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
  String title = '',
  String body = '',
  String? projectId,
}) => Note(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  title: title,
  body: body,
  environment: env,
  pinned: false,
  projectId: projectId,
);

void main() {
  DateTime day(int d, [int hour = 9]) => DateTime(2026, 12, d, hour);

  group('archiveGroupsOf', () {
    test('groups by kind in a fixed order, empty groups left out', () {
      final groups = archiveGroupsOf(
        notes: [_note('n', day(3), title: 'Ideas')],
        reminders: [_reminder('r', day(3))],
        tasks: [_task('t', day(3))],
        projects: [_project('p', day(3))],
      );
      expect(groups.map((g) => g.kind), [
        ArchiveKind.task,
        ArchiveKind.project,
        ArchiveKind.reminder,
        ArchiveKind.note,
      ]);
      expect(archiveGroupsOf(), isEmpty);
    });

    test('only deleted things, most recently deleted first', () {
      final groups = archiveGroupsOf(
        tasks: [
          _task('old', day(1)),
          _task('live', null),
          _task('new', day(9)),
          _task('mid', day(5)),
        ],
      );
      expect(groups.single.entries.map((e) => e.id), ['new', 'mid', 'old']);
      final e = groups.single.entries.first;
      expect(e.title, 'Task new');
      expect(e.environment, _work);
      expect(e.deletedAt, day(9));
      expect(e.key, 'task:new');
    });

    test('follows the Work/Personal view', () {
      final tasks = [_task('w', day(2)), _task('p', day(1), env: _personal)];
      final events = [_event('e', day(2), env: _personal)];
      List<String> ids(LifeEnvironment? env) => [
        for (final g in archiveGroupsOf(tasks: tasks, events: events, env: env))
          for (final e in g.entries) e.key,
      ];
      expect(ids(null), ['task:w', 'task:p', 'event:e']);
      expect(ids(_work), ['task:w']);
      expect(ids(_personal), ['task:p', 'event:e']);
    });

    test('a task or note whose project is deleted too says so', () {
      final groups = archiveGroupsOf(
        projects: [_project('gone', day(4)), _project('live', null)],
        tasks: [
          _task('a', day(4), projectId: 'gone'),
          _task('b', day(3), projectId: 'live'),
          _task('c', day(2)),
        ],
        notes: [_note('n', day(4), title: 'Plan', projectId: 'gone')],
      );
      final tasks = groups.first.entries;
      expect(tasks.map((e) => e.parentDeleted), [true, false, false]);
      expect(tasks.first.parentTitle, 'Project gone');
      expect(tasks.first.parentId, 'gone');
      expect(tasks[1].parentTitle, isNull);
      final note = groups.last.entries.single;
      expect(note.parentDeleted, isTrue);
      expect(note.parentTitle, 'Project gone');
      // The live project isn't in the Archive.
      expect(groups[1].entries.map((e) => e.id), ['gone']);
    });

    test('an event reminder is left out: it follows its event', () {
      final groups = archiveGroupsOf(
        reminders: [
          _reminder('own', day(2)),
          _reminder('ev', day(2), eventId: 'e1'),
        ],
      );
      expect(groups.single.entries.map((e) => e.id), ['own']);
    });

    test('a note without a title shows its first line', () {
      final groups = archiveGroupsOf(
        notes: [_note('n', day(2), body: 'Shopping list\nmilk')],
      );
      expect(groups.single.entries.single.title, 'Shopping list');
    });
  });

  group('relativeAgo', () {
    final now = DateTime(2026, 12, 22, 14, 30);

    test('within today, by the clock', () {
      expect(relativeAgo(now, now), 'just now');
      expect(relativeAgo(now.add(const Duration(minutes: 5)), now), 'just now');
      expect(relativeAgo(DateTime(2026, 12, 22, 14, 29, 30), now), 'just now');
      expect(relativeAgo(DateTime(2026, 12, 22, 14, 29), now), '1 minute ago');
      expect(relativeAgo(DateTime(2026, 12, 22, 14, 5), now), '25 minutes ago');
      expect(relativeAgo(DateTime(2026, 12, 22, 13, 20), now), '1 hour ago');
      expect(relativeAgo(DateTime(2026, 12, 22, 0, 10), now), '14 hours ago');
    });

    test('before today, by calendar days', () {
      expect(
        relativeAgo(
          DateTime(2026, 12, 21, 23, 50),
          DateTime(2026, 12, 22, 0, 10),
        ),
        'yesterday',
      );
      expect(relativeAgo(DateTime(2026, 12, 21, 8), now), 'yesterday');
      expect(relativeAgo(DateTime(2026, 12, 19, 20), now), '3 days ago');
      expect(relativeAgo(DateTime(2026, 12, 9), now), '13 days ago');
      expect(relativeAgo(DateTime(2026, 12, 8), now), '2 weeks ago');
      expect(relativeAgo(DateTime(2026, 11, 1), now), '7 weeks ago');
      expect(relativeAgo(DateTime(2026, 10, 1), now), '2 months ago');
      expect(relativeAgo(DateTime(2025, 12, 22), now), '1 year ago');
      expect(relativeAgo(DateTime(2023, 6, 1), now), '3 years ago');
    });
  });
}
