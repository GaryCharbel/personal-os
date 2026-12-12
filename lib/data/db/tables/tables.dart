import 'package:drift/drift.dart';

import '../../../domain/models/enums.dart';
import 'common.dart';

export 'common.dart';

// ============================================================== projects

@TableIndex(name: 'idx_projects_env_status', columns: {#environment, #status})
class Projects extends Table with EntityColumns, SoftDelete {
  TextColumn get name => text().withLength(min: 1, max: 200)();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get status =>
      textEnum<ProjectStatus>().withDefault(const Constant('active'))();
  TextColumn get priority =>
      textEnum<Priority>().withDefault(const Constant('none'))();

  /// ARGB colour used for chips and calendar entries.
  IntColumn get color => integer().withDefault(const Constant(0xFF4D8DFF))();
  DateTimeColumn get startDate => dateTime().nullable()();
  DateTimeColumn get deadline => dateTime().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

@TableIndex(name: 'idx_milestones_project', columns: {#projectId})
class Milestones extends Table with EntityColumns {
  TextColumn get projectId =>
      text().references(Projects, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  DateTimeColumn get dueDate => dateTime().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

// ================================================================= tasks

@TableIndex(name: 'idx_tasks_env_status', columns: {#environment, #status})
@TableIndex(name: 'idx_tasks_due', columns: {#dueAt})
@TableIndex(name: 'idx_tasks_project', columns: {#projectId})
@TableIndex(name: 'idx_tasks_completed', columns: {#completedAt})
class Tasks extends Table with EntityColumns, SoftDelete {
  TextColumn get title => text().withLength(min: 1, max: 500)();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get environment => textEnum<LifeEnvironment>()();

  /// Free-form category within an environment ("Sales", "Errands"...).
  TextColumn get category => text().nullable()();
  TextColumn get projectId => text().nullable().references(
    Projects,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get priority =>
      textEnum<Priority>().withDefault(const Constant('none'))();
  TextColumn get status =>
      textEnum<TaskStatus>().withDefault(const Constant('inbox'))();
  DateTimeColumn get startDate => dateTime().nullable()();

  /// Due instant. When [hasDueTime] is false only the local date matters.
  DateTimeColumn get dueAt => dateTime().nullable()();
  BoolColumn get hasDueTime => boolean().withDefault(const Constant(false))();
  IntColumn get estimatedMinutes => integer().nullable()();
  IntColumn get actualMinutes => integer().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();

  /// JSON-encoded RecurrenceRule; completing spawns the next instance.
  TextColumn get recurrence => text().nullable()();

  /// First occurrence of the recurring series. Every spawned copy computes
  /// its next date from here, so `count` limits hold across copies and
  /// month-end dates (the 31st) don't drift after short months.
  DateTimeColumn get seriesStart => dateTime().nullable()();

  /// Set on the follow-up instance spawned from a recurring task.
  TextColumn get recurrenceParentId => text().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  DateTimeColumn get archivedAt => dateTime().nullable()();

  /// The status a task had when it was archived; unarchiving restores it
  /// (a finished task comes back finished). Null when not archived.
  TextColumn get archivedFrom => textEnum<TaskStatus>().nullable()();

  /// Manual ordering within a status column / list.
  RealColumn get sortOrder => real().withDefault(const Constant(0))();

  /// Pinned to "My Day" for a specific local date (yyyy-MM-dd).
  TextColumn get myDayDate => text().nullable()();
}

@TableIndex(name: 'idx_subtasks_task', columns: {#taskId})
class Subtasks extends Table with EntityColumns {
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withLength(min: 1, max: 500)();
  TextColumn get kind =>
      textEnum<SubtaskKind>().withDefault(const Constant('subtask'))();
  BoolColumn get isDone => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

@DataClassName('TaskDependency')
class TaskDependencies extends Table {
  @ReferenceName('dependencyLinks')
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  @ReferenceName('dependentLinks')
  TextColumn get dependsOnId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();

  @override
  Set<Column<Object>> get primaryKey => {taskId, dependsOnId};
}

// ================================================================== tags

@TableIndex(
  name: 'idx_tags_env_name',
  columns: {#environment, #name},
  unique: true,
)
class Tags extends Table with EntityColumns {
  TextColumn get name => text().withLength(min: 1, max: 60)();
  TextColumn get environment => textEnum<LifeEnvironment>()();
  IntColumn get color => integer().withDefault(const Constant(0xFF8B5CF6))();
}

class TaskTags extends Table {
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column<Object>> get primaryKey => {taskId, tagId};
}

class ProjectTags extends Table {
  TextColumn get projectId =>
      text().references(Projects, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column<Object>> get primaryKey => {projectId, tagId};
}

class NoteTags extends Table {
  TextColumn get noteId =>
      text().references(Notes, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column<Object>> get primaryKey => {noteId, tagId};
}

// =========================================================== attachments

@TableIndex(name: 'idx_attachments_owner', columns: {#ownerType, #ownerId})
class Attachments extends Table with EntityColumns {
  TextColumn get ownerType => textEnum<EntityType>()();
  TextColumn get ownerId => text()();
  TextColumn get fileName => text()();

  /// Where the copy is: `<id>/<file name>` relative to the app's attachments
  /// folder (rows from before that change hold an absolute path; see
  /// AttachmentRepository.fileOf).
  TextColumn get path => text()();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();
}

// ================================================================ events

@TableIndex(name: 'idx_events_start', columns: {#startAt})
@TableIndex(name: 'idx_events_env', columns: {#environment})
class Events extends Table with EntityColumns, SoftDelete {
  TextColumn get title => text().withLength(min: 1, max: 300)();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get category => text().nullable()();
  IntColumn get color => integer().nullable()();
  TextColumn get location => text().withDefault(const Constant(''))();
  DateTimeColumn get startAt => dateTime()();
  DateTimeColumn get endAt => dateTime()();

  /// All-day events span whole local days: startAt is local midnight and
  /// endAt is the local midnight *after* the last day (exclusive).
  BoolColumn get allDay => boolean().withDefault(const Constant(false))();
  TextColumn get recurrence => text().nullable()();
  TextColumn get projectId => text().nullable().references(
    Projects,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get taskId =>
      text().nullable().references(Tasks, #id, onDelete: KeyAction.setNull)();

  /// Minutes before start to remind; null = no reminder.
  IntColumn get reminderMinutesBefore => integer().nullable()();

  /// Occurrences left out of a repeating series ("only this one" deleted,
  /// moved or changed): a JSON list of their local starts,
  /// "yyyy-MM-ddTHH:mm". Null when none.
  TextColumn get skipped => text().nullable()();
}

// ============================================================= reminders

@TableIndex(name: 'idx_reminders_status_at', columns: {#status, #remindAt})
class Reminders extends Table with EntityColumns, SoftDelete {
  TextColumn get title => text().withLength(min: 1, max: 300)();
  TextColumn get notes => text().withDefault(const Constant(''))();
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get type =>
      textEnum<ReminderType>().withDefault(const Constant('oneTime'))();
  TextColumn get status =>
      textEnum<ReminderStatus>().withDefault(const Constant('active'))();

  /// Next time this reminder should fire.
  DateTimeColumn get remindAt => dateTime()();
  TextColumn get recurrence => text().nullable()();

  /// First occurrence of a recurring series. Occurrences are computed from
  /// here (not from [remindAt]) so month-end clamping never drifts.
  DateTimeColumn get seriesStart => dateTime().nullable()();
  DateTimeColumn get snoozedUntil => dateTime().nullable()();
  DateTimeColumn get lastFiredAt => dateTime().nullable()();
  TextColumn get taskId =>
      text().nullable().references(Tasks, #id, onDelete: KeyAction.cascade)();
  TextColumn get eventId =>
      text().nullable().references(Events, #id, onDelete: KeyAction.cascade)();
}

/// Concrete notifications to deliver. The scheduler keeps exactly one pending
/// row per active reminder; rows survive restarts so nothing is lost.
@DataClassName('QueuedNotification')
@TableIndex(name: 'idx_queue_status_fire', columns: {#status, #fireAt})
class NotificationQueue extends Table with EntityColumns {
  TextColumn get reminderId =>
      text().references(Reminders, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get fireAt => dateTime()();
  TextColumn get status =>
      textEnum<QueueStatus>().withDefault(const Constant('pending'))();
  DateTimeColumn get deliveredAt => dateTime().nullable()();

  /// Small integer id handed to the OS notification API.
  IntColumn get osId => integer()();
}

// ================================================================= notes

@TableIndex(name: 'idx_notes_updated', columns: {#updatedAt})
class Notes extends Table with EntityColumns, SoftDelete {
  TextColumn get title => text().withDefault(const Constant(''))();

  /// Markdown body.
  TextColumn get body => text().withDefault(const Constant(''))();
  TextColumn get environment => textEnum<LifeEnvironment>()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get taskId =>
      text().nullable().references(Tasks, #id, onDelete: KeyAction.setNull)();
  TextColumn get projectId => text().nullable().references(
    Projects,
    #id,
    onDelete: KeyAction.setNull,
  )();
}

// ================================================================ habits

class Habits extends Table with EntityColumns, SoftDelete {
  TextColumn get name => text().withLength(min: 1, max: 120)();
  TextColumn get environment => textEnum<LifeEnvironment>()();

  /// Material icon code point.
  IntColumn get icon => integer().withDefault(const Constant(0xe5ca))();
  IntColumn get color => integer().withDefault(const Constant(0xFF4D8DFF))();
  TextColumn get schedule =>
      textEnum<HabitSchedule>().withDefault(const Constant('daily'))();

  /// For [HabitSchedule.weekly]: completions targeted per week.
  IntColumn get timesPerWeek => integer().withDefault(const Constant(3))();

  /// For [HabitSchedule.custom]: bitmask, bit (weekday-1) set = scheduled.
  IntColumn get weekdayMask => integer().withDefault(const Constant(127))();
  DateTimeColumn get archivedAt => dateTime().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

@TableIndex(
  name: 'idx_habit_logs_habit_day',
  columns: {#habitId, #day},
  unique: true,
)
class HabitLogs extends Table with EntityColumns {
  TextColumn get habitId =>
      text().references(Habits, #id, onDelete: KeyAction.cascade)();

  /// Local calendar day, yyyy-MM-dd. Days are not instants.
  TextColumn get day => text().withLength(min: 10, max: 10)();
  IntColumn get count => integer().withDefault(const Constant(1))();
}

// ============================================================== activity

@TableIndex(name: 'idx_activity_entity', columns: {#entityType, #entityId})
@TableIndex(name: 'idx_activity_created', columns: {#createdAt})
class ActivityLogs extends Table with EntityColumns {
  TextColumn get entityType => textEnum<EntityType>()();
  TextColumn get entityId => text()();

  /// Short verb: created, updated, completed, reopened, archived, deleted…
  TextColumn get action => text()();
  TextColumn get details => text().withDefault(const Constant(''))();

  /// Owning project, so project dashboards can show history cheaply.
  TextColumn get projectId => text().nullable()();
}

// ================================================================= focus

@TableIndex(name: 'idx_focus_started', columns: {#startedAt})
@TableIndex(name: 'idx_focus_task', columns: {#taskId})
class FocusSessions extends Table with EntityColumns {
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get taskId =>
      text().nullable().references(Tasks, #id, onDelete: KeyAction.setNull)();
  TextColumn get projectId => text().nullable().references(
    Projects,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get mode =>
      textEnum<FocusMode>().withDefault(const Constant('pomodoro'))();

  /// Planned length; null for stopwatch sessions.
  IntColumn get plannedMinutes => integer().nullable()();
  DateTimeColumn get startedAt => dateTime()();

  /// Null while the session is running (survives crashes: an open session
  /// found at startup is offered for recovery).
  DateTimeColumn get endedAt => dateTime().nullable()();

  /// Seconds spent paused, excluded from focused time.
  IntColumn get pausedSeconds => integer().withDefault(const Constant(0))();
  IntColumn get interruptions => integer().withDefault(const Constant(0))();
  TextColumn get notes => text().withDefault(const Constant(''))();
}

// ================================================================= inbox

/// Raw captures waiting to be organised. Nothing is lost: an item stays here
/// until it is converted (processedAt + result link) or deleted.
@TableIndex(name: 'idx_inbox_processed', columns: {#processedAt})
class InboxItems extends Table with EntityColumns, SoftDelete {
  TextColumn get content => text().withLength(min: 1, max: 4000)();
  TextColumn get kind =>
      textEnum<InboxKind>().withDefault(const Constant('task'))();
  TextColumn get environment => textEnum<LifeEnvironment>().nullable()();
  DateTimeColumn get processedAt => dateTime().nullable()();
  TextColumn get resultType => textEnum<EntityType>().nullable()();
  TextColumn get resultId => text().nullable()();
}

// ============================================================== planning

/// One row per local day: morning plan + end-of-day review.
class DailyReviews extends Table with EntityColumns {
  /// yyyy-MM-dd, unique.
  TextColumn get day => text().withLength(min: 10, max: 10).unique()();
  DateTimeColumn get plannedAt => dateTime().nullable()();
  DateTimeColumn get reviewedAt => dateTime().nullable()();
  TextColumn get intention => text().withDefault(const Constant(''))();
  TextColumn get wins => text().withDefault(const Constant(''))();
  TextColumn get blockers => text().withDefault(const Constant(''))();

  /// 1-5 self rating, optional.
  IntColumn get rating => integer().nullable()();
}

class WeeklyReviews extends Table with EntityColumns {
  /// yyyy-MM-dd of the week's first day, unique.
  TextColumn get weekStart => text().withLength(min: 10, max: 10).unique()();

  /// JSON snapshot of the generated numbers at review time.
  TextColumn get snapshot => text().withDefault(const Constant('{}'))();
  TextColumn get notes => text().withDefault(const Constant(''))();
  TextColumn get nextWeekPriorities => text().withDefault(const Constant(''))();
  DateTimeColumn get completedAt => dateTime().nullable()();
}

// =============================================================== finance
// Amounts are integer minor units (cents) to avoid float rounding.

@TableIndex(name: 'idx_transactions_env_day', columns: {#environment, #day})
class MoneyTransactions extends Table with EntityColumns, SoftDelete {
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get direction => textEnum<MoneyDirection>()();
  IntColumn get amountMinor => integer()();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('USD'))();
  TextColumn get category => text().withDefault(const Constant('General'))();
  TextColumn get description => text().withDefault(const Constant(''))();

  /// Local day, yyyy-MM-dd.
  TextColumn get day => text().withLength(min: 10, max: 10)();
  TextColumn get recurringId => text().nullable().references(
    RecurringItems,
    #id,
    onDelete: KeyAction.setNull,
  )();
}

/// Recurring bills, income and subscriptions.
class RecurringItems extends Table with EntityColumns, SoftDelete {
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get direction =>
      textEnum<MoneyDirection>().withDefault(const Constant('expense'))();
  TextColumn get name => text().withLength(min: 1, max: 120)();
  IntColumn get amountMinor => integer()();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('USD'))();
  TextColumn get category => text().withDefault(const Constant('Bills'))();

  /// JSON RecurrenceRule.
  TextColumn get recurrence => text()();
  DateTimeColumn get seriesStart => dateTime()();

  /// Next due date (local midnight).
  DateTimeColumn get nextDue => dateTime()();
  BoolColumn get isSubscription =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

@TableIndex(
  name: 'idx_budgets_env_cat',
  columns: {#environment, #category, #currency},
  unique: true,
)
class Budgets extends Table with EntityColumns {
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get category => text()();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('USD'))();

  /// Monthly limit in minor units.
  IntColumn get monthlyLimitMinor => integer()();
}

class SavingsGoals extends Table with EntityColumns, SoftDelete {
  TextColumn get environment => textEnum<LifeEnvironment>()();
  TextColumn get name => text().withLength(min: 1, max: 120)();
  IntColumn get targetMinor => integer()();
  IntColumn get savedMinor => integer().withDefault(const Constant(0))();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('USD'))();
  DateTimeColumn get deadline => dateTime().nullable()();
  IntColumn get color => integer().withDefault(const Constant(0xFF10B981))();
}

// ============================================================= assistant
// API keys are NEVER stored here: they live in the OS credential store.

class AiConversations extends Table with EntityColumns, SoftDelete {
  TextColumn get title =>
      text().withDefault(const Constant('New conversation'))();

  /// Rolling summary of older turns, sent instead of the full history.
  TextColumn get summary => text().withDefault(const Constant(''))();

  /// Number of messages already folded into [summary].
  IntColumn get summarizedCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastMessageAt => dateTime().nullable()();
}

@TableIndex(
  name: 'idx_ai_messages_conv',
  columns: {#conversationId, #createdAt},
)
class AiMessages extends Table with EntityColumns {
  TextColumn get conversationId =>
      text().references(AiConversations, #id, onDelete: KeyAction.cascade)();

  /// user | assistant | tool | system_note
  TextColumn get role => text()();

  /// Plain text shown in the UI.
  TextColumn get content => text().withDefault(const Constant(''))();

  /// Raw API content blocks (JSON) when they must be replayed verbatim
  /// (tool_use / tool_result / thinking).
  TextColumn get blocksJson => text().nullable()();

  /// pending | sent | failed — failed user messages are kept for retry.
  TextColumn get status => text().withDefault(const Constant('sent'))();

  /// "local" when answered without Claude, else the model id.
  TextColumn get source => text().withDefault(const Constant('local'))();
}

/// One row per Claude API request, for the usage dashboard and the budget.
@TableIndex(name: 'idx_ai_usage_created', columns: {#createdAt})
class AiUsage extends Table with EntityColumns {
  TextColumn get model => text()();

  /// Which feature asked (chat, briefing, planner, breakdown, weekly…).
  TextColumn get feature => text()();
  IntColumn get inputTokens => integer().withDefault(const Constant(0))();
  IntColumn get outputTokens => integer().withDefault(const Constant(0))();
  IntColumn get cacheReadTokens => integer().withDefault(const Constant(0))();
  IntColumn get cacheWriteTokens => integer().withDefault(const Constant(0))();

  /// Estimated cost in micro-dollars (1e-6 USD) at the prices configured
  /// when the request ran.
  IntColumn get costMicros => integer().withDefault(const Constant(0))();

  /// ok | error
  TextColumn get status => text().withDefault(const Constant('ok'))();
  TextColumn get errorType => text().nullable()();
  IntColumn get latencyMs => integer().withDefault(const Constant(0))();
}

/// Cache for repeatable questions (same normalized prompt + data version).
class AiResponseCache extends Table with EntityColumns {
  TextColumn get key => text().unique()();
  TextColumn get response => text()();
  DateTimeColumn get expiresAt => dateTime()();
}

/// Facts the user allowed JARVIS to remember ("I go to the gym at 7").
class AiMemories extends Table with EntityColumns {
  TextColumn get fact => text().withLength(min: 1, max: 500)();
  TextColumn get category => text().withDefault(const Constant('preference'))();
}

// ============================================================== settings

@DataClassName('SettingEntry')
class Settings extends Table {
  TextColumn get key => text()();

  /// JSON-encoded value.
  TextColumn get value => text()();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
  DateTimeColumn get updatedAt => dateTime().clientDefault(DateTime.now)();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
