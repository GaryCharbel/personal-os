import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/purge_impact.dart';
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
  String? taskId,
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
  taskId: taskId,
);

Note _note(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
  String title = '',
  String body = '',
  String? projectId,
  String? taskId,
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
  taskId: taskId,
);

Habit _habit(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _work,
  HabitSchedule schedule = HabitSchedule.daily,
  int timesPerWeek = 3,
  DateTime? archivedAt,
}) => Habit(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  name: 'Habit $id',
  environment: env,
  icon: 0xe5ca,
  color: 0xFF4D8DFF,
  schedule: schedule,
  timesPerWeek: timesPerWeek,
  weekdayMask: 127,
  sortOrder: 0,
  archivedAt: archivedAt,
);

InboxItem _inbox(
  String id,
  DateTime? deletedAt, {
  String content = 'Call the plumber',
  InboxKind kind = InboxKind.task,
  LifeEnvironment? env,
  DateTime? processedAt,
}) => InboxItem(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  content: content,
  kind: kind,
  environment: env,
  processedAt: processedAt,
);

MoneyTransaction _money(
  String id,
  DateTime? deletedAt, {
  LifeEnvironment env = _personal,
  MoneyDirection direction = MoneyDirection.expense,
  int minor = 4250,
  String currency = 'USD',
  String category = 'Groceries',
  String description = '',
  String day = '2026-11-20',
}) => MoneyTransaction(
  id: id,
  createdAt: _made,
  updatedAt: _made,
  deletedAt: deletedAt,
  environment: env,
  direction: direction,
  amountMinor: minor,
  currency: currency,
  category: category,
  description: description,
  day: day,
);

void main() {
  DateTime day(int d, [int hour = 9]) => DateTime(2026, 12, d, hour);

  group('deleted Finance entries', () {
    test('a group after Inbox, before archived tasks, newest first', () {
      final groups = archiveGroupsOf(
        inboxItems: [_inbox('i', day(2))],
        archivedTasks: [_task('a', null).copyWith(status: TaskStatus.archived)],
        financeEntries: [
          _money('old', day(1)),
          _money('live', null),
          _money('new', day(5), env: _work),
        ],
      );
      expect(groups.map((g) => g.kind), [
        ArchiveKind.inbox,
        ArchiveKind.finance,
        ArchiveKind.archivedTask,
      ]);
      expect(groups[1].entries.map((e) => e.key), [
        'finance:new',
        'finance:old',
      ]);
      expect(ArchiveKind.finance.label, 'Finance');
    });

    test('a row says what it was, as the Finance page does', () {
      final rows = archiveGroupsOf(
        financeEntries: [
          _money(
            'e',
            day(3),
            minor: 123450,
            category: 'Groceries',
            description: 'Weekly shop',
          ),
          _money(
            'i',
            day(2),
            env: _work,
            direction: MoneyDirection.income,
            minor: 150000,
            currency: 'JPY',
            category: 'Client invoice',
            day: '2026-10-01',
          ),
        ],
      ).single.entries;
      final expense = rows.first;
      expect(expense.title, 'Groceries');
      expect(expense.environment, _personal);
      expect(
        expense.detail,
        '-1,234.50 USD · Expense · 20 Nov 2026 · Weekly shop',
      );
      expect(expense.hoverText, 'Groceries: Weekly shop');
      expect(expense.quote, '1,234.50 USD, Groceries');
      expect(expense.heading, '1,234.50 USD, Groceries');
      // An income: a plus sign, in its own currency's decimals.
      final income = rows.last;
      expect(income.detail, '+150,000 JPY · Income · 1 Oct 2026');
      expect(income.hoverText, 'Client invoice');
      expect(income.environment, _work);
    });

    test('follows the Work/Personal view', () {
      final entries = [
        _money('w', day(2), env: _work),
        _money('p', day(3), env: _personal),
      ];
      List<String> ids(LifeEnvironment? env) => [
        for (final g in archiveGroupsOf(financeEntries: entries, env: env))
          for (final e in g.entries) e.id,
      ];
      expect(ids(null), ['p', 'w']);
      expect(ids(_work), ['w']);
      expect(ids(_personal), ['p']);
    });

    test('in words: restored onto its month, counted by Empty', () {
      final e = archiveGroupsOf(
        financeEntries: [_money('e', day(2), day: '2026-03-10')],
      ).single.entries.single;
      expect(
        restoredMessage(e),
        'Restored “42.50 USD, Groceries”. It’s back in Finance, in March '
        '2026.',
      );
      expect(
        emptyItems(
          const EmptyImpact(items: {EntityType.finance: 2, EntityType.note: 1}),
        ),
        ['1 note', '2 Finance entries'],
      );
      expect(emptyItems(const EmptyImpact(items: {EntityType.finance: 1})), [
        '1 Finance entry',
      ]);
      expect(
        emptyTitle(
          const EmptyImpact(items: {EntityType.finance: 3}),
          LifeEnvironment.work,
        ),
        'Delete all 3 Work items in the Archive forever?',
      );
    });
  });

  group('deleted Inbox items', () {
    test('a group after habits, before archived tasks, newest first', () {
      final groups = archiveGroupsOf(
        habits: [(habit: _habit('h', day(2)), loggedDays: 1)],
        archivedTasks: [_task('a', null).copyWith(status: TaskStatus.archived)],
        inboxItems: [
          _inbox('old', day(1), env: _work, kind: InboxKind.idea),
          _inbox('live', null),
          _inbox('new', day(5), content: 'Buy stamps\nand envelopes'),
        ],
      );
      expect(groups.map((g) => g.kind), [
        ArchiveKind.habit,
        ArchiveKind.inbox,
        ArchiveKind.archivedTask,
      ]);
      final rows = groups[1].entries;
      expect(rows.map((e) => e.key), ['inbox:new', 'inbox:old']);
      // The first line as its title, the whole text in its tooltip.
      expect(rows.first.title, 'Buy stamps');
      expect(rows.first.fullText, 'Buy stamps\nand envelopes');
      expect(rows.first.environment, isNull);
      expect(rows.first.detail, 'Task · no side, so in both views');
      expect(rows.last.detail, 'Idea');
      expect(rows.last.environment, _work);
      expect(ArchiveKind.inbox.label, 'Inbox');
    });

    test('a processed item is not a deleted one: left out', () {
      final groups = archiveGroupsOf(
        inboxItems: [_inbox('p', day(3), processedAt: day(2))],
      );
      expect(groups, isEmpty);
    });

    test('one with no side shows in both views', () {
      final items = [
        _inbox('w', day(2), env: _work),
        _inbox('p', day(2), env: _personal),
        _inbox('n', day(2)),
      ];
      List<String> ids(LifeEnvironment? env) => [
        for (final g in archiveGroupsOf(inboxItems: items, env: env))
          for (final e in g.entries) e.id,
      ];
      expect(ids(null), unorderedEquals(['w', 'p', 'n']));
      expect(ids(_work), unorderedEquals(['w', 'n']));
      expect(ids(_personal), unorderedEquals(['p', 'n']));
    });

    test('emptying one view with no-side Inbox items: every text true', () {
      // In the Work view: 1 note, and 3 Inbox items of which 2 have no side
      // (they show in Personal too, and go).
      const impact = EmptyImpact(
        items: {EntityType.note: 1, EntityType.inbox: 3},
        noSide: 2,
      );
      const work = LifeEnvironment.work;
      expect(
        emptyTitle(impact, work),
        'Delete all 4 items shown in Work forever?',
      );
      expect(emptyItems(impact, work), [
        '1 note',
        '3 Inbox items, 2 with no side (also shown in Personal)',
      ]);
      expect(emptyKept(impact, work), [
        'Everything else deleted in Personal stays in the Archive',
      ]);
      expect(
        emptyDone(4, work, noSide: 2),
        'Deleted 4 items shown in Work forever, 2 of them with no side. '
        'Nothing shown in Work is left in the Archive.',
      );
      const one = EmptyImpact(items: {EntityType.inbox: 1}, noSide: 1);
      expect(
        emptyTitle(one, LifeEnvironment.personal),
        'Delete the item shown in Personal forever?',
      );
      expect(emptyItems(one, LifeEnvironment.personal), [
        '1 Inbox item, with no side (also shown in Work)',
      ]);
      expect(
        emptyDone(1, LifeEnvironment.personal, noSide: 1),
        'Deleted 1 item shown in Personal forever, with no side. Nothing '
        'shown in Personal is left in the Archive.',
      );
      // None without a side: the wording as before.
      const plain = EmptyImpact(items: {EntityType.inbox: 2});
      expect(
        emptyTitle(plain, work),
        'Delete all 2 Work items in the Archive forever?',
      );
      expect(emptyItems(plain, work), ['2 Inbox items']);
      expect(emptyKept(plain, work), [
        'Everything deleted in Personal stays in the Archive',
      ]);
      expect(
        emptyDone(2, work),
        'Deleted 2 Work items forever. Nothing in Work is left in the '
        'Archive.',
      );
      // A no-side count is a change too.
      expect(
        impact ==
            const EmptyImpact(items: {EntityType.note: 1, EntityType.inbox: 3}),
        isFalse,
      );
    });

    test('a long text is capped for its tooltip and screen reader', () {
      final long = 'x' * 4000;
      final e = archiveGroupsOf(
        inboxItems: [_inbox('i', day(2), content: long)],
      ).single.entries.single;
      expect(e.hoverText, '${'x' * 500}…');
      final short = archiveGroupsOf(
        inboxItems: [_inbox('s', day(2), content: 'Buy stamps')],
      ).single.entries.single;
      expect(short.hoverText, 'Buy stamps');
      expect(
        archiveGroupsOf(
          tasks: [_task('t', day(2))],
        ).single.entries.single.hoverText,
        'Task t',
      );
    });

    test('in words: quoted short, restored as waiting, counted', () {
      const long =
          'Ask the landlord about the boiler service and the window '
          'in the back room';
      final e = archiveGroupsOf(
        inboxItems: [_inbox('i', day(2), content: long)],
      ).single.entries.single;
      expect(e.quote, 'Ask the landlord about the boiler servi…');
      expect(
        restoredMessage(e),
        'Restored “Ask the landlord about the boiler servi…”. It’s back in '
        'your Inbox, waiting.',
      );
      expect(
        emptyItems(
          const EmptyImpact(items: {EntityType.inbox: 2, EntityType.note: 1}),
        ),
        ['1 note', '2 Inbox items'],
      );
      expect(emptyItems(const EmptyImpact(items: {EntityType.inbox: 1})), [
        '1 Inbox item',
      ]);
    });
  });

  group('archived tasks', () {
    Task archived(
      String id,
      DateTime at, {
      TaskStatus from = TaskStatus.inProgress,
      LifeEnvironment env = _work,
      String? projectId,
    }) => _task(id, null, env: env, projectId: projectId).copyWith(
      status: TaskStatus.archived,
      archivedAt: Value(at),
      archivedFrom: Value(from),
    );

    test('their own group, last, apart from deleted tasks', () {
      final groups = archiveGroupsOf(
        tasks: [_task('gone', day(3))],
        habits: [(habit: _habit('h', day(2)), loggedDays: 1)],
        archivedTasks: [
          archived('old', day(1), from: TaskStatus.waiting),
          archived('new', day(5)),
        ],
      );
      expect(groups.map((g) => g.kind), [
        ArchiveKind.task,
        ArchiveKind.habit,
        ArchiveKind.archivedTask,
      ]);
      final rows = groups.last.entries;
      expect(rows.map((e) => e.key), ['archivedTask:new', 'archivedTask:old']);
      expect(rows.first.deletedAt, day(5));
      expect(rows.first.detail, 'Unarchived, it goes back to In Progress');
      expect(rows.last.detail, 'Unarchived, it goes back to Waiting');
      expect(ArchiveKind.archivedTask.label, 'Archived tasks');
      expect(ArchiveKind.archivedTask.isDeleted, isFalse);
      expect(ArchiveKind.task.isDeleted, isTrue);
    });

    test('one whose project is deleted says so', () {
      final e = archiveGroupsOf(
        projects: [_project('p', day(2))],
        archivedTasks: [archived('a', day(1), projectId: 'p')],
      ).last.entries.single;
      expect(e.parentDeleted, isTrue);
      expect(e.parentKey, 'project:p');
    });

    test('follows the Work/Personal view', () {
      final list = [
        archived('w', day(1)),
        archived('p', day(1), env: _personal),
      ];
      expect(
        archiveGroupsOf(
          archivedTasks: list,
          env: _personal,
        ).single.entries.single.id,
        'p',
      );
    });

    test('a deleted task that was archived: restored, still archived', () {
      final e = archiveGroupsOf(
        tasks: [_task('t', day(3)).copyWith(status: TaskStatus.archived)],
      ).single.entries.single;
      expect(e.wasArchived, isTrue);
      expect(
        restoredMessage(e),
        'Restored “Task t”, still archived: it’s back among your archived '
        'tasks.',
      );
      expect(
        archiveGroupsOf(
          tasks: [_task('u', day(3))],
        ).single.entries.single.wasArchived,
        isFalse,
      );
    });

    test('in words: archived, unarchived, and kept by Empty', () {
      final e = archiveGroupsOf(
        archivedTasks: [archived('a', day(1))],
      ).single.entries.single;
      expect(archiveVerb(e), 'archived');
      expect(
        restoredMessage(e),
        'Unarchived “Task a”: it’s back in your tasks, In Progress.',
      );
      expect(
        archiveKindsInWords(),
        'tasks, projects, events, reminders, notes, habits, Inbox items and '
        'Finance entries',
      );
      expect(
        emptyItems(
          const EmptyImpact(
            items: {EntityType.task: 2},
            kept: {PurgePart.archivedTask: 3},
          ),
        ),
        ['2 tasks'],
      );
      expect(
        emptyKept(const EmptyImpact(kept: {PurgePart.archivedTask: 3}), null),
        ['3 archived tasks stay: they aren’t deleted'],
      );
      expect(
        emptyKept(const EmptyImpact(kept: {PurgePart.archivedTask: 1}), null),
        ['1 archived task stays: it isn’t deleted'],
      );
    });
  });

  group('deleted habits', () {
    test('a group of their own, last, newest first, with their details', () {
      final groups = archiveGroupsOf(
        notes: [_note('n', day(3), title: 'Ideas')],
        habits: [
          (habit: _habit('old', day(1)), loggedDays: 1),
          (habit: _habit('live', null), loggedDays: 9),
          (
            habit: _habit(
              'new',
              day(5),
              schedule: HabitSchedule.weekly,
              env: _personal,
            ),
            loggedDays: 12,
          ),
        ],
      );
      expect(groups.map((g) => g.kind), [ArchiveKind.note, ArchiveKind.habit]);
      final habits = groups.last.entries;
      expect(habits.map((e) => e.key), ['habit:new', 'habit:old']);
      expect(habits.first.title, 'Habit new');
      expect(habits.first.environment, _personal);
      expect(habits.first.detail, '3 times a week · 12 logged days');
      expect(habits.last.detail, 'Every day · 1 logged day');
      expect(habits.first.wasArchived, isFalse);
      expect(ArchiveKind.habit.label, 'Habits');
      expect(ArchiveKind.habit.noun, 'habit');
    });

    test('one that was archived before it was deleted says so', () {
      final e = archiveGroupsOf(
        habits: [
          (habit: _habit('h', day(4), archivedAt: day(2)), loggedDays: 0),
        ],
      ).single.entries.single;
      expect(e.wasArchived, isTrue);
      expect(e.detail, 'Every day · no logged days');
    });

    test('follows the Work/Personal view', () {
      final habits = [
        (habit: _habit('w', day(2)), loggedDays: 1),
        (habit: _habit('p', day(2), env: _personal), loggedDays: 1),
      ];
      expect(
        archiveGroupsOf(habits: habits, env: _work).single.entries.single.id,
        'w',
      );
    });

    test('restored: an archived one says where it went back to', () {
      final plain = archiveGroupsOf(
        habits: [(habit: _habit('h', day(4)), loggedDays: 2)],
      ).single.entries.single;
      final archived = archiveGroupsOf(
        habits: [
          (habit: _habit('h', day(4), archivedAt: day(1)), loggedDays: 2),
        ],
      ).single.entries.single;
      // A live one: the days it spent deleted count against it.
      expect(
        restoredMessage(plain),
        'Restored “Habit h”. Days while it was deleted count as missed; tick '
        'any you did.',
      );
      expect(
        restoredMessage(archived),
        'Restored “Habit h”, still archived: Habits page → Show archived '
        'habits.',
      );
      final task = archiveGroupsOf(
        tasks: [_task('t', day(4))],
      ).single.entries.single;
      expect(restoredMessage(task), 'Restored “Task t”.');
      expect(
        restoredMessage(task, quiet: true),
        'Restored “Task t”. Its time passed while it was deleted, so it '
        'won\'t go off.',
      );
    });

    test('the kinds the Archive holds, in words', () {
      expect(
        archiveKindsInWords(),
        'tasks, projects, events, reminders, notes, habits, Inbox items and '
        'Finance entries',
      );
    });

    test('deleting one forever: how many logged days go with it', () {
      expect(purgeGoes(const PurgeImpact(goes: {PurgePart.habitLog: 12})), [
        '12 logged days',
      ]);
      expect(purgeGoes(const PurgeImpact(goes: {PurgePart.habitLog: 1})), [
        '1 logged day',
      ]);
      expect(
        emptyItems(
          const EmptyImpact(items: {EntityType.habit: 2, EntityType.task: 1}),
        ),
        ['1 task', '2 habits'],
      );
    });
  });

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
      expect(tasks.first.parentKind, ArchiveKind.project);
      expect(tasks.first.parentKey, 'project:gone');
      expect(tasks[1].parentTitle, isNull);
      final note = groups.last.entries.single;
      expect(note.parentDeleted, isTrue);
      expect(note.parentTitle, 'Project gone');
      // The live project isn't in the Archive.
      expect(groups[1].entries.map((e) => e.id), ['gone']);
    });

    test('a reminder or note whose task is deleted too says so', () {
      final groups = archiveGroupsOf(
        tasks: [_task('gone', day(4))],
        projects: [_project('p', day(4))],
        reminders: [
          _reminder('r', day(3), taskId: 'gone'),
          _reminder('free', day(2), taskId: 'live'),
        ],
        notes: [
          // Both deleted: the task is the nearer one.
          _note('n', day(3), title: 'Plan', taskId: 'gone', projectId: 'p'),
        ],
      );
      final reminder = groups[2].entries.first;
      expect(groups[2].kind, ArchiveKind.reminder);
      expect(reminder.parentDeleted, isTrue);
      expect(reminder.parentKind, ArchiveKind.task);
      expect(reminder.parentTitle, 'Task gone');
      expect(reminder.parentId, 'gone');
      expect(reminder.parentKey, 'task:gone');
      expect(groups[2].entries.last.parentDeleted, isFalse);
      final note = groups[3].entries.single;
      expect(note.parentKind, ArchiveKind.task);
      expect(note.parentKey, 'task:gone');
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

  group('timeAgo', () {
    final now = DateTime(2026, 12, 22, 14, 30);
    String ago(Duration d) => timeAgo(now.subtract(d), now);

    test('under a minute, or ahead of the clock, is just now', () {
      expect(timeAgo(now, now), 'just now');
      expect(ago(const Duration(seconds: 59)), 'just now');
      expect(timeAgo(now.add(const Duration(minutes: 5)), now), 'just now');
    });

    test('under a day, by the clock', () {
      expect(ago(const Duration(minutes: 1)), '1 minute ago');
      expect(ago(const Duration(minutes: 20)), '20 minutes ago');
      expect(ago(const Duration(hours: 1)), '1 hour ago');
      expect(ago(const Duration(hours: 3, minutes: 50)), '3 hours ago');
      // 23:50 yesterday at 00:10 is still minutes, not "yesterday".
      expect(
        timeAgo(DateTime(2026, 12, 21, 23, 50), DateTime(2026, 12, 22, 0, 10)),
        '20 minutes ago',
      );
      expect(ago(const Duration(hours: 23, minutes: 59)), '23 hours ago');
    });

    test('from a day, by local calendar days', () {
      expect(timeAgo(DateTime(2026, 12, 21, 14, 30), now), 'yesterday');
      expect(timeAgo(DateTime(2026, 12, 20, 23), now), '2 days ago');
      expect(timeAgo(DateTime(2026, 12, 16, 9), now), '6 days ago');
    });

    test('weeks, months, years', () {
      expect(timeAgo(DateTime(2026, 12, 15, 9), now), '1 week ago');
      expect(timeAgo(DateTime(2026, 11, 24, 9), now), '4 weeks ago');
      expect(timeAgo(DateTime(2026, 11, 22, 9), now), '1 month ago');
      expect(timeAgo(DateTime(2026, 6, 22), now), '6 months ago');
      expect(timeAgo(DateTime(2025, 12, 22), now), '1 year ago');
      expect(timeAgo(DateTime(2023, 6, 1), now), '3 years ago');
    });

    test('never 12 months: up to 364 days is at most 11 months', () {
      String days(int n) =>
          timeAgo(DateTime(now.year, now.month, now.day - n, 9), now);
      expect(days(329), '10 months ago');
      expect(days(330), '11 months ago');
      expect(days(360), '11 months ago');
      expect(days(364), '11 months ago');
      expect(days(365), '1 year ago');
    });
  });

  group('what a purge takes, in words', () {
    test('a task: what goes, in a fixed order, one or many', () {
      const impact = PurgeImpact(
        goes: {
          PurgePart.history: 4,
          PurgePart.attachment: 1,
          PurgePart.subtask: 2,
          PurgePart.checklistItem: 1,
          PurgePart.reminder: 1,
          PurgePart.tag: 2,
          PurgePart.dependency: 1,
        },
        kept: {
          PurgePart.note: 1,
          PurgePart.event: 2,
          PurgePart.focusSession: 3,
        },
      );
      expect(purgeGoes(impact), [
        '2 subtasks',
        '1 checklist item',
        '1 reminder',
        '1 attached file, removed from disk',
        '1 dependency link',
        '2 tags taken off (the tags themselves stay)',
        '4 history entries',
      ]);
      expect(purgeKept(impact), [
        '1 linked note stays, without the link',
        '2 linked events stay, without the link',
        '3 focus sessions stay in your stats, without the link',
      ]);
    });

    test('a project: its tasks stay, deleted ones in the Archive', () {
      const impact = PurgeImpact(
        goes: {PurgePart.milestone: 1},
        kept: {PurgePart.liveTask: 1, PurgePart.deletedTask: 3},
      );
      expect(purgeGoes(impact), ['1 milestone']);
      expect(purgeKept(impact), [
        '1 task stays, without a project',
        '3 deleted tasks stay in the Archive, without a project',
      ]);
      expect(purgeKept(const PurgeImpact(kept: {PurgePart.deletedTask: 1})), [
        '1 deleted task stays in the Archive, without a project',
      ]);
    });

    test('a repeating event: the whole series first', () {
      const impact = PurgeImpact(
        repeats: true,
        goes: {PurgePart.queuedNotification: 1},
        kept: {PurgePart.skippedOccurrence: 2},
      );
      expect(purgeGoes(impact), [
        'every occurrence of the series',
        '1 queued notification',
      ]);
      expect(purgeKept(impact), [
        'Any occurrence changed on its own stays, as a separate event',
      ]);
      // No dates left out: nothing can have been changed on its own.
      expect(purgeKept(const PurgeImpact(repeats: true)), isEmpty);
    });

    test('a note: its task and project stay', () {
      const impact = PurgeImpact(
        kept: {PurgePart.ownTask: 1, PurgePart.ownProject: 1},
      );
      expect(purgeGoes(impact), isEmpty);
      expect(purgeKept(impact), ['Its task stays', 'Its project stays']);
    });

    test('files left on disk: where, and what to do for each reason', () {
      expect(
        leftFilesMessage('Invoice', const [
          LeftFile(r'C:\data\attachments\a1', LeftFileReason.inUse),
        ]),
        'Deleted “Invoice” forever. 1 attached file couldn’t be removed from '
        r'disk (open in another app?): C:\data\attachments\a1. Close the '
        'app using it, then delete that folder by hand.',
      );
      final outside = leftFilesMessage('Invoice', const [
        LeftFile(r'D:\old\scan.pdf', LeftFileReason.outsideFolder),
      ]);
      expect(outside, contains('outside Personal OS’s attachments folder'));
      expect(outside, contains('was left alone'));
      expect(outside, isNot(contains('Close the app')));
      final noFolder = leftFilesMessage('Invoice', const [
        LeftFile(
          'a1/scan.pdf',
          LeftFileReason.noFolder,
          error: 'access denied',
        ),
        LeftFile(
          'a2/memo.txt',
          LeftFileReason.noFolder,
          error: 'access denied',
        ),
      ]);
      expect(
        noFolder,
        contains(
          'the “attachments” folder in its data folder: access denied), so 2 '
          'attached files are still there, under a1/scan.pdf; a2/memo.txt',
        ),
      );
    });

    test('emptying: the totals per kind, what goes and what stays', () {
      const impact = EmptyImpact(
        items: {EntityType.note: 1, EntityType.task: 12, EntityType.event: 2},
        repeating: 2,
        goes: {PurgePart.subtask: 30, PurgePart.history: 1},
        kept: {
          PurgePart.liveTask: 1,
          PurgePart.ownTask: 2,
          PurgePart.ownProject: 1,
        },
      );
      expect(impact.total, 15);
      expect(
        emptyTitle(impact, null),
        'Delete all 15 items in the Archive forever?',
      );
      expect(
        emptyTitle(
          const EmptyImpact(items: {EntityType.task: 1}),
          LifeEnvironment.work,
        ),
        'Delete the Work item in the Archive forever?',
      );
      expect(
        emptyTitle(const EmptyImpact(items: {EntityType.note: 1}), null),
        'Delete the item in the Archive forever?',
      );
      expect(emptyItems(impact), ['12 tasks', '2 events', '1 note']);
      expect(emptyGoes(impact), [
        'every occurrence of 2 repeating events',
        '30 subtasks',
        '1 history entry',
      ]);
      expect(emptyKept(impact, null), [
        '1 task stays, without a project',
        '2 tasks the notes belong to stay',
        '1 project the notes belong to stays',
      ]);
      expect(emptyKept(const EmptyImpact(), LifeEnvironment.work), [
        'Everything deleted in Personal stays in the Archive',
      ]);
      expect(
        emptyKept(
          const EmptyImpact(kept: {PurgePart.otherSideReminder: 2}),
          LifeEnvironment.personal,
        ),
        [
          'Everything deleted in Work stays in the Archive',
          '2 reminders of these tasks from Work stay, without their task',
        ],
      );
      expect(
        emptyDone(15, null),
        'Deleted 15 items forever. The Archive is empty.',
      );
      expect(
        emptyDone(1, LifeEnvironment.personal),
        'Deleted 1 Personal item forever. Nothing in Personal is left in the '
        'Archive.',
      );
      expect(
        leftFilesMessage('', const [
          LeftFile('a1', LeftFileReason.inUse),
        ], done: emptyDone(3, null)),
        startsWith(
          'Deleted 3 items forever. The Archive is empty. 1 attached file '
          'couldn’t be removed',
        ),
      );
    });

    test('emptying: a swap with the same totals is still a change', () {
      const a = EmptyImpact(items: {EntityType.task: 1}, keys: {'task:a'});
      const b = EmptyImpact(items: {EntityType.task: 1}, keys: {'task:b'});
      expect(a == b, isFalse);
      expect(
        a,
        const EmptyImpact(items: {EntityType.task: 1}, keys: {'task:a'}),
      );
    });

    test('each deleted kind maps to its own entity type', () {
      expect(
        [
          for (final k in ArchiveKind.values)
            if (k.isDeleted) k.type,
        ],
        [
          EntityType.task,
          EntityType.project,
          EntityType.event,
          EntityType.reminder,
          EntityType.note,
          EntityType.habit,
          EntityType.inbox,
          EntityType.finance,
        ],
      );
    });
  });
}
