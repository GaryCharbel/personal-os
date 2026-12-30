/// Core enumerations shared across the app.
///
/// Enums are stored by their Dart *name* (drift `textEnum`), never by index:
/// reordering values is safe, but renaming one needs a data migration. The
/// `code` fields are not used for storage.
library;

/// Work vs personal separation. [all] is a *view* filter, never stored.
enum LifeEnvironment {
  work('work', 'Work'),
  personal('personal', 'Personal');

  const LifeEnvironment(this.code, this.label);
  final String code;
  final String label;

  static LifeEnvironment fromCode(String? code) =>
      LifeEnvironment.values.firstWhere(
        (e) => e.code == code,
        orElse: () => LifeEnvironment.personal,
      );
}

/// The ALL | WORK | PERSONAL view toggle.
enum EnvironmentFilter {
  all('All'),
  work('Work'),
  personal('Personal');

  const EnvironmentFilter(this.label);
  final String label;

  /// The stored environment this filter restricts to, or null for [all].
  LifeEnvironment? get environment => switch (this) {
    EnvironmentFilter.all => null,
    EnvironmentFilter.work => LifeEnvironment.work,
    EnvironmentFilter.personal => LifeEnvironment.personal,
  };

  bool matches(LifeEnvironment env) =>
      environment == null || environment == env;

  static EnvironmentFilter fromName(String? name) => EnvironmentFilter.values
      .firstWhere((e) => e.name == name, orElse: () => EnvironmentFilter.all);
}

enum Priority {
  critical('critical', 'Critical', 4),
  high('high', 'High', 3),
  medium('medium', 'Medium', 2),
  low('low', 'Low', 1),
  none('none', 'No priority', 0);

  const Priority(this.code, this.label, this.weight);
  final String code;
  final String label;

  /// Higher = more important. Used for sorting.
  final int weight;

  static Priority fromCode(String? code) =>
      Priority.values.firstWhere((e) => e.code == code, orElse: () => none);
}

enum TaskStatus {
  inbox('inbox', 'Inbox'),
  todo('todo', 'To Do'),
  inProgress('in_progress', 'In Progress'),
  waiting('waiting', 'Waiting'),
  completed('completed', 'Completed'),
  archived('archived', 'Archived');

  const TaskStatus(this.code, this.label);
  final String code;
  final String label;

  bool get isOpen =>
      this != TaskStatus.completed && this != TaskStatus.archived;

  /// Statuses shown as Kanban columns.
  static const board = [inbox, todo, inProgress, waiting, completed];

  static TaskStatus fromCode(String? code) =>
      TaskStatus.values.firstWhere((e) => e.code == code, orElse: () => inbox);
}

enum ProjectStatus {
  planning('planning', 'Planning'),
  active('active', 'Active'),
  onHold('on_hold', 'On Hold'),
  completed('completed', 'Completed'),
  archived('archived', 'Archived');

  const ProjectStatus(this.code, this.label);
  final String code;
  final String label;

  static ProjectStatus fromCode(String? code) => ProjectStatus.values
      .firstWhere((e) => e.code == code, orElse: () => planning);
}

enum ReminderType {
  oneTime('one_time', 'One-time'),
  recurring('recurring', 'Recurring'),
  task('task', 'Task'),
  event('event', 'Event'),
  custom('custom', 'Custom');

  const ReminderType(this.code, this.label);
  final String code;
  final String label;

  static ReminderType fromCode(String? code) => ReminderType.values.firstWhere(
    (e) => e.code == code,
    orElse: () => oneTime,
  );
}

enum ReminderStatus {
  active('active'),
  completed('completed'),
  dismissed('dismissed');

  const ReminderStatus(this.code);
  final String code;

  static ReminderStatus fromCode(String? code) => ReminderStatus.values
      .firstWhere((e) => e.code == code, orElse: () => active);
}

enum QueueStatus {
  pending('pending'),
  delivered('delivered'),
  cancelled('cancelled');

  const QueueStatus(this.code);
  final String code;

  static QueueStatus fromCode(String? code) => QueueStatus.values.firstWhere(
    (e) => e.code == code,
    orElse: () => pending,
  );
}

/// Items attached to a task: subtasks are steps of the work, checklist items
/// are lightweight ticks (packing lists, acceptance criteria...).
enum SubtaskKind {
  subtask('subtask'),
  checklist('checklist');

  const SubtaskKind(this.code);
  final String code;

  static SubtaskKind fromCode(String? code) => SubtaskKind.values.firstWhere(
    (e) => e.code == code,
    orElse: () => subtask,
  );
}

enum HabitSchedule {
  daily('daily', 'Every day'),
  weekly('weekly', 'Times per week'),
  custom('custom', 'Specific days');

  const HabitSchedule(this.code, this.label);
  final String code;
  final String label;

  static HabitSchedule fromCode(String? code) => HabitSchedule.values
      .firstWhere((e) => e.code == code, orElse: () => daily);
}

/// What an attachment / activity log / tag link belongs to.
enum EntityType {
  task('task'),
  project('project'),
  event('event'),
  reminder('reminder'),
  note('note'),
  habit('habit'),

  /// An Inbox item (deleted ones are in the Archive).
  inbox('inbox'),

  /// A Finance entry: one income or expense (deleted ones are in the
  /// Archive).
  finance('finance');

  const EntityType(this.code);
  final String code;

  static EntityType fromCode(String? code) =>
      EntityType.values.firstWhere((e) => e.code == code, orElse: () => task);
}

enum FocusMode {
  pomodoro('Pomodoro'),
  custom('Custom'),
  stopwatch('Stopwatch');

  const FocusMode(this.label);
  final String label;
}

/// What a universal-inbox capture is meant to become.
enum InboxKind {
  task('Task'),
  idea('Idea'),
  reminder('Reminder'),
  note('Note'),
  event('Event');

  const InboxKind(this.label);
  final String label;
}

enum MoneyDirection {
  income('Income'),
  expense('Expense');

  const MoneyDirection(this.label);
  final String label;
}
