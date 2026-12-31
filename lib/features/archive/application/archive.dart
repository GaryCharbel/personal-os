import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/habit_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/models/purge_impact.dart';
import '../../habits/application/habits.dart';
import '../../inbox/application/inbox_actions.dart';
import '../../notes/application/notes.dart';

/// The kinds of things the Archive holds, in the order the page shows them.
/// A new kind is added here and to [archiveGroupsOf], with its provider in
/// [archiveProvider] and its restore in ArchiveActions.
enum ArchiveKind {
  task('Tasks', 'task', EntityType.task),
  project('Projects', 'project', EntityType.project),
  event('Events', 'event', EntityType.event),
  reminder('Reminders', 'reminder', EntityType.reminder),
  note('Notes', 'note', EntityType.note),

  /// Deleted habits (an archived habit isn't here: it stays on the Habits
  /// page, under Show archived habits).
  habit('Habits', 'habit', EntityType.habit),

  /// Deleted Inbox items (not processed ones: those were organised).
  inbox('Inbox', 'Inbox item', EntityType.inbox, plural: 'Inbox items'),

  /// Deleted Finance entries (one income or expense each).
  finance(
    'Finance',
    'Finance entry',
    EntityType.finance,
    plural: 'Finance entries',
  ),

  /// Archived tasks: not deleted (they stay out of the Tasks page until
  /// unarchived), so never deleted forever or emptied from here.
  archivedTask(
    'Archived tasks',
    'archived task',
    EntityType.task,
    isDeleted: false,
  );

  const ArchiveKind(
    this.label,
    this.noun,
    this.type, {
    this.isDeleted = true,
    this.plural,
  });

  /// The group's title.
  final String label;

  /// One of them, in a sentence ("this task").
  final String noun;

  /// Its kind in the database (attachments, history, purging).
  final EntityType type;

  /// Deleted things (Restore, Delete forever, Empty); false for archived
  /// tasks (Unarchive only).
  final bool isDeleted;

  /// Several of them in a sentence, when it isn't the [label] in lower case.
  final String? plural;

  /// Several of them in a sentence ("tasks", "Inbox items").
  String get inWords => plural ?? label.toLowerCase();
}

/// One deleted thing on the Archive page.
class ArchiveEntry {
  const ArchiveEntry({
    required this.kind,
    required this.id,
    required this.title,
    required this.environment,
    required this.deletedAt,
    this.parentDeleted = false,
    this.parentTitle,
    this.parentId,
    this.parentKind,
    this.detail,
    this.wasArchived = false,
    this.backTo,
    this.fullText,
    this.quoteText,
    this.day,
  });

  final ArchiveKind kind;
  final String id;
  final String title;

  /// Its side; null for an Inbox item kept without one (it belongs to
  /// both views).
  final LifeEnvironment? environment;

  /// When it was deleted (for an archived task, when it was archived).
  final DateTime deletedAt;

  /// What it belongs to is deleted too (a task's or note's project, a
  /// reminder's or note's task): restoring it doesn't bring that back, so
  /// the page points to that one's own row.
  final bool parentDeleted;

  /// That one's name, id and kind (only when [parentDeleted]).
  final String? parentTitle;
  final String? parentId;
  final ArchiveKind? parentKind;

  /// More about it on its row (a habit's schedule and logged days).
  final String? detail;

  /// A habit or task that was archived before it was deleted: restored, it
  /// goes back among the archived ones (a task to Archived tasks, here).
  final bool wasArchived;

  /// An archived task: the status unarchiving gives it back.
  final TaskStatus? backTo;

  /// The whole text when [title] is only its first line (an Inbox item),
  /// or more than the title says (a Finance entry's category and note).
  final String? fullText;

  /// How a message names it when its [title] alone doesn't say which one
  /// (a Finance entry: "12.50 USD, Groceries", as the Finance page says it).
  final String? quoteText;

  /// A Finance entry's day (yyyy-MM-dd): restored, it's back on that
  /// day's month.
  final String? day;

  /// [title] as a message quotes it: an Inbox item's shortened (its first
  /// line can be very long), a Finance entry's with its amount.
  String get quote =>
      quoteText ?? (kind == ArchiveKind.inbox ? inboxQuote(title) : title);

  /// What the question before deleting it forever calls it: its [title],
  /// or its amount and category for a Finance entry.
  String get heading => quoteText ?? title;

  /// The most of [hoverText] a tooltip or screen reader is given.
  static const hoverMax = 500;

  /// What its tooltip and screen-reader label hold: the whole text (an
  /// Inbox item's can be 4,000 characters), cut at [hoverMax] with "…".
  String get hoverText {
    final t = fullText ?? title;
    return t.length <= hoverMax ? t : '${t.substring(0, hoverMax)}…';
  }

  /// Unique across kinds (ids are only unique within one table).
  String get key => '${kind.name}:$id';

  /// The [key] of the row [parentDeleted] points to, or null.
  String? get parentKey => parentKind == null || parentId == null
      ? null
      : '${parentKind!.name}:$parentId';

  @override
  bool operator ==(Object other) =>
      other is ArchiveEntry &&
      other.kind == kind &&
      other.id == id &&
      other.title == title &&
      other.environment == environment &&
      other.deletedAt == deletedAt &&
      other.parentDeleted == parentDeleted &&
      other.parentTitle == parentTitle &&
      other.parentId == parentId &&
      other.parentKind == parentKind &&
      other.detail == detail &&
      other.wasArchived == wasArchived &&
      other.backTo == backTo &&
      other.fullText == fullText &&
      other.quoteText == quoteText &&
      other.day == day;

  @override
  int get hashCode => Object.hash(
    kind,
    id,
    title,
    environment,
    deletedAt,
    parentDeleted,
    parentTitle,
    parentId,
    parentKind,
    detail,
    wasArchived,
    backTo,
    fullText,
    quoteText,
    day,
  );

  @override
  String toString() => 'ArchiveEntry($key, $title)';
}

/// One kind's deleted things, most recently deleted first.
typedef ArchiveGroup = ({ArchiveKind kind, List<ArchiveEntry> entries});

/// The Archive page: the deleted [tasks], [projects], [events], [reminders],
/// [notes], [habits] (each with its logged days), [inboxItems] (not
/// processed ones: those were organised, not deleted) and [financeEntries],
/// then the [archivedTasks] (archived, not deleted: their own group, last),
/// grouped by kind in [ArchiveKind] order, each group most recently deleted
/// first; only [env]'s when given, and empty groups left
/// out. A task or note whose project is in [projects], or a reminder or
/// note whose task is in [tasks] (deleted too), is marked
/// [ArchiveEntry.parentDeleted]; a note with both points to its task.
/// Reminders that belong to an event are left out: they come and go with
/// their event. Pure.
List<ArchiveGroup> archiveGroupsOf({
  List<Task> tasks = const [],
  List<Project> projects = const [],
  List<Event> events = const [],
  List<Reminder> reminders = const [],
  List<Note> notes = const [],
  List<DeletedHabit> habits = const [],
  List<InboxItem> inboxItems = const [],
  List<MoneyTransaction> financeEntries = const [],
  List<Task> archivedTasks = const [],
  LifeEnvironment? env,
}) {
  final deletedProjects = {
    for (final p in projects)
      if (p.deletedAt != null) p.id: p,
  };
  final deletedTasks = {
    for (final t in tasks)
      if (t.deletedAt != null) t.id: t,
  };
  ArchiveEntry entry(
    ArchiveKind kind,
    String id,
    String title,
    LifeEnvironment environment,
    DateTime deletedAt, {
    String? projectId,
    String? taskId,
    String? detail,
    TaskStatus? backTo,
    bool wasArchived = false,
  }) {
    final task = taskId == null ? null : deletedTasks[taskId];
    final project = projectId == null ? null : deletedProjects[projectId];
    final (parentKind, parentId, parentTitle) = task != null
        ? (ArchiveKind.task, task.id, task.title)
        : project != null
        ? (ArchiveKind.project, project.id, project.name)
        : (null, null, null);
    return ArchiveEntry(
      kind: kind,
      id: id,
      title: title,
      environment: environment,
      deletedAt: deletedAt,
      parentDeleted: parentKind != null,
      parentTitle: parentTitle,
      parentId: parentId,
      parentKind: parentKind,
      detail: detail,
      backTo: backTo,
      wasArchived: wasArchived,
    );
  }

  final all = <ArchiveEntry>[
    for (final t in tasks)
      if (t.deletedAt case final at?)
        entry(
          ArchiveKind.task,
          t.id,
          t.title,
          t.environment,
          at,
          projectId: t.projectId,
          wasArchived: t.status == TaskStatus.archived,
        ),
    for (final p in projects)
      if (p.deletedAt case final at?)
        entry(ArchiveKind.project, p.id, p.name, p.environment, at),
    for (final e in events)
      if (e.deletedAt case final at?)
        entry(ArchiveKind.event, e.id, e.title, e.environment, at),
    for (final r in reminders)
      if (r.deletedAt case final at? when r.eventId == null)
        entry(
          ArchiveKind.reminder,
          r.id,
          r.title,
          r.environment,
          at,
          taskId: r.taskId,
        ),
    for (final n in notes)
      if (n.deletedAt case final at?)
        entry(
          ArchiveKind.note,
          n.id,
          noteHeading(n),
          n.environment,
          at,
          projectId: n.projectId,
          taskId: n.taskId,
        ),
    for (final (:habit, :loggedDays) in habits)
      if (habit.deletedAt case final at?)
        ArchiveEntry(
          kind: ArchiveKind.habit,
          id: habit.id,
          title: habit.name,
          environment: habit.environment,
          deletedAt: at,
          detail: habitDetail(habit, loggedDays),
          wasArchived: habit.archivedAt != null,
        ),
    for (final i in inboxItems)
      if (i.deletedAt case final at? when i.processedAt == null)
        ArchiveEntry(
          kind: ArchiveKind.inbox,
          id: i.id,
          title: i.content.trim().split('\n').first.trim(),
          fullText: i.content,
          environment: i.environment,
          deletedAt: at,
          detail: [
            i.kind.label,
            if (i.environment == null) 'no side, so in both views',
          ].join(' · '),
        ),
    for (final t in financeEntries)
      if (t.deletedAt case final at?)
        ArchiveEntry(
          kind: ArchiveKind.finance,
          id: t.id,
          title: t.category,
          fullText: t.description.isEmpty
              ? null
              : '${t.category}: ${t.description}',
          quoteText: financeQuote(t),
          environment: t.environment,
          deletedAt: at,
          detail: financeDetail(t),
          day: t.day,
        ),
    for (final t in archivedTasks)
      if (t.deletedAt == null && t.status == TaskStatus.archived)
        entry(
          ArchiveKind.archivedTask,
          t.id,
          t.title,
          t.environment,
          t.archivedAt ?? t.updatedAt,
          projectId: t.projectId,
          detail:
              'Unarchived, it goes back to '
              '${TaskRepository.unarchivedStatusOf(t).label}',
          backTo: TaskRepository.unarchivedStatusOf(t),
        ),
  ];
  final by = <ArchiveKind, List<ArchiveEntry>>{};
  for (final e in all) {
    // (an Inbox item with no side is in both views)
    if (env != null && e.environment != null && e.environment != env) {
      continue;
    }
    by.putIfAbsent(e.kind, () => []).add(e);
  }
  for (final list in by.values) {
    list.sort((a, b) {
      final c = b.deletedAt.compareTo(a.deletedAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  }
  return [
    for (final k in ArchiveKind.values)
      if (by[k] case final list? when list.isNotEmpty) (kind: k, entries: list),
  ];
}

/// The kinds the Archive holds, in words, in the page's order ("tasks,
/// projects, … and habits"). Pure.
String archiveKindsInWords() {
  final all = [
    for (final k in ArchiveKind.values)
      if (k.isDeleted) k.inWords,
  ];
  return '${all.sublist(0, all.length - 1).join(', ')} and ${all.last}';
}

/// What happened to [e]: "deleted", or "archived" for an archived task.
/// Pure.
String archiveVerb(ArchiveEntry e) => e.kind.isDeleted ? 'deleted' : 'archived';

/// "1 subtask", "2 subtasks".
String _n(int n, String one, String many) => '$n ${n == 1 ? one : many}';

/// A deleted habit's row detail: its schedule and how many days it logged
/// ("Every day · 12 logged days"). Pure.
String habitDetail(Habit h, int loggedDays) =>
    '${scheduleLabel(h)} · '
    '${loggedDays == 0 ? 'no logged days' : _n(loggedDays, 'logged day', 'logged days')}';

/// [t]'s amount as the Finance page shows it: "+1,200.00 USD" for an
/// income, "-42.50 USD" for an expense, in its own currency. Pure.
String financeAmount(MoneyTransaction t) {
  final income = t.direction == MoneyDirection.income;
  final shown = formatAmount(
    income ? t.amountMinor : -t.amountMinor,
    t.currency,
  );
  return income ? '+$shown' : shown;
}

/// How a message names [t], as the Finance page does: "42.50 USD,
/// Groceries". Pure.
String financeQuote(MoneyTransaction t) =>
    '${formatAmount(t.amountMinor, t.currency)}, ${t.category}';

/// A deleted Finance entry's row detail: its signed amount, income or
/// expense, its day and its note ("-42.50 USD · Expense · 10 Mar 2030 ·
/// Weekly shop"). Pure.
String financeDetail(MoneyTransaction t) => [
  financeAmount(t),
  t.direction.label,
  DateFormat('d MMM yyyy').format(parseDayKey(t.day)),
  if (t.description.isNotEmpty) t.description,
].join(' · ');

/// The message after [e] was restored; [quiet]: a reminder whose time
/// passed while it was deleted (it won't go off). A habit or task that
/// was archived before it was deleted says where it went back to; a live
/// habit, that the days it spent deleted count as missed; an unarchived
/// task, with what status; a Finance entry, which month it's back on.
/// Pure.
String restoredMessage(ArchiveEntry e, {bool quiet = false}) =>
    e.kind == ArchiveKind.archivedTask
    ? 'Unarchived “${e.quote}”: it’s back in your tasks, '
          '${(e.backTo ?? TaskStatus.todo).label}.'
    : [
        if (!e.wasArchived)
          'Restored “${e.quote}”.'
        else if (e.kind == ArchiveKind.task)
          'Restored “${e.quote}”, still archived: it’s back among your '
              'archived tasks.'
        else
          'Restored “${e.quote}”, still archived: Habits page → Show archived '
              'habits.',
        if (e.kind == ArchiveKind.inbox) 'It’s back in your Inbox, waiting.',
        if (e.kind == ArchiveKind.finance && e.day != null)
          'It’s back in Finance, in '
              '${DateFormat('MMMM yyyy').format(parseDayKey(e.day!))}.',
        if (quiet) "Its time passed while it was deleted, so it won't go off.",
        // A live habit's figures run from the day it was added, so the days
        // it spent deleted count as missed.
        if (e.kind == ArchiveKind.habit && !e.wasArchived)
          'Days while it was deleted count as missed; tick any you did.',
      ].join(' ');

/// What deleting an item forever takes with it, one line each, in a fixed
/// order (the whole series first, history last). Pure.
List<String> purgeGoes(PurgeImpact impact) {
  final g = impact.goes;
  String? line(PurgePart part, String Function(int n) text) =>
      (g[part] ?? 0) > 0 ? text(g[part]!) : null;
  return [
    if (impact.repeats) 'every occurrence of the series',
    ?line(PurgePart.milestone, (n) => _n(n, 'milestone', 'milestones')),
    ?line(PurgePart.habitLog, (n) => _n(n, 'logged day', 'logged days')),
    ?line(PurgePart.subtask, (n) => _n(n, 'subtask', 'subtasks')),
    ?line(
      PurgePart.checklistItem,
      (n) => _n(n, 'checklist item', 'checklist items'),
    ),
    ?line(PurgePart.reminder, (n) => _n(n, 'reminder', 'reminders')),
    ?line(
      PurgePart.queuedNotification,
      (n) => _n(n, 'queued notification', 'queued notifications'),
    ),
    ?line(
      PurgePart.attachment,
      (n) => '${_n(n, 'attached file', 'attached files')}, removed from disk',
    ),
    ?line(
      PurgePart.dependency,
      (n) => _n(n, 'dependency link', 'dependency links'),
    ),
    ?line(
      PurgePart.tag,
      (n) =>
          '${_n(n, 'tag', 'tags')} taken off (the '
          '${n == 1 ? 'tag itself stays' : 'tags themselves stay'})',
    ),
    ?line(PurgePart.history, (n) => _n(n, 'history entry', 'history entries')),
  ];
}

/// What stays when an item is deleted forever, without its link to it. Pure.
List<String> purgeKept(PurgeImpact impact) {
  final k = impact.kept;
  String? line(PurgePart part, String Function(int n) text) =>
      (k[part] ?? 0) > 0 ? text(k[part]!) : null;
  String stays(int n) => n == 1 ? 'stays' : 'stay';
  return [
    ?line(
      PurgePart.liveTask,
      (n) => '${_n(n, 'task', 'tasks')} ${stays(n)}, without a project',
    ),
    ?line(
      PurgePart.deletedTask,
      (n) =>
          '${_n(n, 'deleted task', 'deleted tasks')} ${stays(n)} in the '
          'Archive, without a project',
    ),
    ?line(
      PurgePart.note,
      (n) =>
          '${_n(n, 'linked note', 'linked notes')} ${stays(n)}, without the '
          'link',
    ),
    ?line(
      PurgePart.event,
      (n) =>
          '${_n(n, 'linked event', 'linked events')} ${stays(n)}, without '
          'the link',
    ),
    ?line(
      PurgePart.focusSession,
      (n) =>
          '${_n(n, 'focus session', 'focus sessions')} ${stays(n)} in your '
          'stats, without the link',
    ),
    // ("Only this one" changes are separate events with no link back, so
    // they can't be told from deleted dates: said once there are any.)
    ?line(
      PurgePart.skippedOccurrence,
      (_) => 'Any occurrence changed on its own stays, as a separate event',
    ),
    ?line(PurgePart.ownTask, (_) => 'Its task stays'),
    ?line(PurgePart.ownProject, (_) => 'Its project stays'),
  ];
}

/// "8 items", "8 Work items": what emptying [env]'s view of the Archive
/// deletes, as one phrase.
String _items(int n, LifeEnvironment? env) =>
    '$n ${env == null ? '' : '${env.label} '}${n == 1 ? 'item' : 'items'}';

/// The other side's name in [env]'s view ("Personal" in Work).
String _otherSide(LifeEnvironment env) =>
    LifeEnvironment.values.firstWhere((e) => e != env).label;

/// The question before emptying the Archive (or [env]'s view of it). With
/// Inbox items that have no side among them (they show in both views),
/// it doesn't call them all [env]'s. Pure.
String emptyTitle(EmptyImpact impact, LifeEnvironment? env) {
  final n = impact.total;
  if (env != null && impact.noSide > 0) {
    return n == 1
        ? 'Delete the item shown in ${env.label} forever?'
        : 'Delete all $n items shown in ${env.label} forever?';
  }
  return n == 1
      ? 'Delete the ${env == null ? '' : '${env.label} '}item in the Archive '
            'forever?'
      : 'Delete all ${_items(n, env)} in the Archive forever?';
}

/// How many of each kind emptying the Archive (or [env]'s view of it)
/// deletes, one line each, in the page's order; in a view, how many Inbox
/// items have no side (shown in the other view too). Pure.
List<String> emptyItems(EmptyImpact impact, [LifeEnvironment? env]) => [
  for (final k in ArchiveKind.values)
    if (k.isDeleted && (impact.items[k.type] ?? 0) > 0)
      k == ArchiveKind.inbox && env != null && impact.noSide > 0
          ? '${_n(impact.items[k.type]!, k.noun, k.inWords)}, '
                '${impact.noSide == impact.items[k.type] && impact.noSide == 1 ? 'with' : '${impact.noSide} with'} '
                'no side (also shown in ${_otherSide(env)})'
          : _n(impact.items[k.type]!, k.noun, k.inWords),
];

/// What goes with the items when the Archive is emptied, one line each,
/// in the same order as for one item. Pure.
List<String> emptyGoes(EmptyImpact impact) => [
  if (impact.repeating > 0)
    'every occurrence of '
        '${impact.repeating == 1 ? 'its repeating event' : '${impact.repeating} repeating events'}',
  ...purgeGoes(PurgeImpact(goes: impact.goes)),
];

/// What stays when the Archive is emptied (in [env]'s view: the other
/// view's items, first), without its link to what goes. Pure.
List<String> emptyKept(EmptyImpact impact, LifeEnvironment? env) {
  final k = impact.kept;
  final rest = {
    for (final e in k.entries)
      if (e.key != PurgePart.ownTask &&
          e.key != PurgePart.ownProject &&
          e.key != PurgePart.otherSideReminder &&
          e.key != PurgePart.archivedTask)
        e.key: e.value,
  };
  String linked(int n, String one, String many) =>
      '${_n(n, one, many)} the notes belong to ${n == 1 ? 'stays' : 'stay'}';
  final other = env == null
      ? null
      : LifeEnvironment.values.firstWhere((e) => e != env);
  return [
    if (other != null)
      'Everything ${impact.noSide > 0 ? 'else ' : ''}deleted in '
          '${other.label} stays in the Archive',
    if ((k[PurgePart.otherSideReminder] ?? 0) > 0 && other != null)
      '${_n(k[PurgePart.otherSideReminder]!, 'reminder', 'reminders')} of '
          'these tasks from ${other.label} '
          '${k[PurgePart.otherSideReminder] == 1 ? 'stays, without its task' : 'stay, without their task'}',
    ...purgeKept(PurgeImpact(kept: rest)),
    if ((k[PurgePart.ownTask] ?? 0) > 0)
      linked(k[PurgePart.ownTask]!, 'task', 'tasks'),
    if ((k[PurgePart.ownProject] ?? 0) > 0)
      linked(k[PurgePart.ownProject]!, 'project', 'projects'),
    if (k[PurgePart.archivedTask] case final n? when n > 0)
      '${_n(n, 'archived task', 'archived tasks')} '
          '${n == 1 ? 'stays: it isn’t deleted' : 'stay: they aren’t deleted'}',
  ];
}

/// The message after the Archive (or [env]'s view of it) was emptied of
/// [total] items, [noSide] of them Inbox items with no side (shown in both
/// views). Pure.
String emptyDone(int total, LifeEnvironment? env, {int noSide = 0}) {
  if (env != null && noSide > 0) {
    final them = total == 1
        ? 'with no side'
        : '${noSide == 1 ? '1 of them' : '$noSide of them'} with no side';
    return 'Deleted $total ${total == 1 ? 'item' : 'items'} shown in '
        '${env.label} forever, $them. Nothing shown in ${env.label} is left '
        'in the Archive.';
  }
  return 'Deleted ${_items(total, env)} forever. '
      '${env == null ? 'The Archive is empty.' : 'Nothing in ${env.label} is left in the Archive.'}';
}

/// The message after "[title]" was deleted forever (or, with [done], what
/// that says was deleted) but some of the attachment files were left on
/// disk ([left], not empty): what was left where, and what to do about
/// each kind. Pure.
String leftFilesMessage(String title, List<LeftFile> left, {String? done}) {
  List<String> of(LeftFileReason r) => [
    for (final f in left)
      if (f.reason == r) f.path,
  ];
  String files(int n) => _n(n, 'attached file', 'attached files');
  final inUse = of(LeftFileReason.inUse);
  final outside = of(LeftFileReason.outsideFolder);
  final noFolder = [
    for (final f in left)
      if (f.reason == LeftFileReason.noFolder) f,
  ];
  return [
    done ?? 'Deleted “$title” forever.',
    if (inUse.isNotEmpty)
      '${files(inUse.length)} couldn’t be removed from disk (open in another '
          'app?): ${inUse.join('; ')}. Close the app using '
          '${inUse.length == 1 ? 'it' : 'them'}, then delete '
          '${inUse.length == 1 ? 'that folder' : 'those folders'} by hand.',
    if (outside.isNotEmpty)
      '${files(outside.length)} outside Personal OS’s attachments folder '
          '${outside.length == 1 ? 'was' : 'were'} left alone: '
          '${outside.join('; ')}. Delete '
          '${outside.length == 1 ? 'it' : 'them'} by hand if you no longer '
          'need ${outside.length == 1 ? 'it' : 'them'}.',
    if (noFolder.isNotEmpty)
      'Personal OS couldn’t open its attachments folder (the “attachments” '
          'folder in its data folder: ${noFolder.first.error}), so '
          '${files(noFolder.length)} '
          '${noFolder.length == 1 ? 'is' : 'are'} still there, under '
          '${noFolder.map((f) => f.path).join('; ')}. Delete '
          '${noFolder.length == 1 ? 'it' : 'them'} there by hand.',
  ].join(' ');
}

/// Deleted tasks, live.
final deletedTasksProvider = StreamProvider.autoDispose<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchDeleted(),
);

/// Deleted projects, live.
final deletedProjectsProvider = StreamProvider.autoDispose<List<Project>>(
  (ref) => ref.watch(projectRepositoryProvider).watchDeleted(),
);

/// Deleted events, live.
final deletedEventsProvider = StreamProvider.autoDispose<List<Event>>(
  (ref) => ref.watch(eventRepositoryProvider).watchDeleted(),
);

/// Deleted reminders, live.
final deletedRemindersProvider = StreamProvider.autoDispose<List<Reminder>>(
  (ref) => ref.watch(reminderRepositoryProvider).watchDeleted(),
);

/// Deleted notes, live.
final deletedNotesProvider = StreamProvider.autoDispose<List<Note>>(
  (ref) => ref.watch(noteRepositoryProvider).watchDeleted(),
);

/// Deleted habits with their logged days, live.
final deletedHabitsProvider = StreamProvider.autoDispose<List<DeletedHabit>>(
  (ref) => ref.watch(habitRepositoryProvider).watchDeletedWithLogs(),
);

/// Deleted Finance entries, live.
final deletedFinanceEntriesProvider =
    StreamProvider.autoDispose<List<MoneyTransaction>>(
      (ref) => ref.watch(financeRepositoryProvider).watchDeleted(),
    );

/// Archived (not deleted) tasks, live.
final archivedTasksProvider = StreamProvider.autoDispose<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchArchived(),
);

/// Deleted Inbox items (not processed ones), live.
final deletedInboxItemsProvider = StreamProvider.autoDispose<List<InboxItem>>(
  (ref) => ref.watch(inboxRepositoryProvider).watchDeleted(),
);

/// The Archive page, live, for the Work/Personal view: loading until every
/// kind is in, and an error in any one is the page's error.
final archiveProvider = Provider.autoDispose<AsyncValue<List<ArchiveGroup>>>((
  ref,
) {
  final env = ref.watch(environmentFilterProvider).environment;
  final tasks = ref.watch(deletedTasksProvider);
  final projects = ref.watch(deletedProjectsProvider);
  final events = ref.watch(deletedEventsProvider);
  final reminders = ref.watch(deletedRemindersProvider);
  final notes = ref.watch(deletedNotesProvider);
  final habits = ref.watch(deletedHabitsProvider);
  final inbox = ref.watch(deletedInboxItemsProvider);
  final finance = ref.watch(deletedFinanceEntriesProvider);
  final archived = ref.watch(archivedTasksProvider);
  for (final v in <AsyncValue<Object>>[
    tasks,
    projects,
    events,
    reminders,
    notes,
    habits,
    inbox,
    finance,
    archived,
  ]) {
    if (v.hasError) return AsyncError(v.error!, v.stackTrace!);
  }
  if (!tasks.hasValue ||
      !projects.hasValue ||
      !events.hasValue ||
      !reminders.hasValue ||
      !notes.hasValue ||
      !habits.hasValue ||
      !inbox.hasValue ||
      !finance.hasValue ||
      !archived.hasValue) {
    return const AsyncLoading();
  }
  return AsyncData(
    archiveGroupsOf(
      tasks: tasks.value!,
      projects: projects.value!,
      events: events.value!,
      reminders: reminders.value!,
      notes: notes.value!,
      habits: habits.value!,
      inboxItems: inbox.value!,
      financeEntries: finance.value!,
      archivedTasks: archived.value!,
      env: env,
    ),
  );
});

/// Refetches every kind (the error state's Try again).
void reloadArchive(WidgetRef ref) {
  ref.invalidate(deletedTasksProvider);
  ref.invalidate(deletedProjectsProvider);
  ref.invalidate(deletedEventsProvider);
  ref.invalidate(deletedRemindersProvider);
  ref.invalidate(deletedNotesProvider);
  ref.invalidate(deletedHabitsProvider);
  ref.invalidate(deletedInboxItemsProvider);
  ref.invalidate(deletedFinanceEntriesProvider);
  ref.invalidate(archivedTasksProvider);
}
