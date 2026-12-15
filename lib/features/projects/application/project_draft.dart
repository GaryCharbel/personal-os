import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// What the project editor is editing: a project being written or changed.
/// Pure, so its rules are tested without a screen.
class ProjectDraft {
  const ProjectDraft({
    required this.name,
    required this.environment,
    this.description = '',
    this.status = ProjectStatus.active,
    this.priority = Priority.none,
    this.color = defaultColor,
    this.startDate,
    this.deadline,
  });

  /// A new project on [environment]'s side.
  const ProjectDraft.fresh(LifeEnvironment environment)
    : this(name: '', environment: environment);

  /// [p] as it is now.
  factory ProjectDraft.of(Project p) => ProjectDraft(
    name: p.name,
    environment: p.environment,
    description: p.description,
    status: p.status,
    priority: p.priority,
    color: p.color,
    startDate: p.startDate?.toLocal().startOfDay,
    deadline: p.deadline?.toLocal().startOfDay,
  );

  /// The colour a project has until one is picked (the table's default).
  static const defaultColor = 0xFF4D8DFF;

  /// The longest name the database takes.
  static const maxName = 200;

  final String name;
  final LifeEnvironment environment;
  final String description;
  final ProjectStatus status;
  final Priority priority;

  /// ARGB.
  final int color;

  /// Days (midnight, local).
  final DateTime? startDate;
  final DateTime? deadline;

  ProjectDraft copyWith({
    String? name,
    LifeEnvironment? environment,
    String? description,
    ProjectStatus? status,
    Priority? priority,
    int? color,
    DateTime? Function()? startDate,
    DateTime? Function()? deadline,
  }) => ProjectDraft(
    name: name ?? this.name,
    environment: environment ?? this.environment,
    description: description ?? this.description,
    status: status ?? this.status,
    priority: priority ?? this.priority,
    color: color ?? this.color,
    startDate: startDate != null ? startDate()?.startOfDay : this.startDate,
    deadline: deadline != null ? deadline()?.startOfDay : this.deadline,
  );

  /// Why this can't be saved (said to the user as is), or null when it can.
  String? get problem {
    final n = name.trim();
    if (n.isEmpty) return 'Give the project a name.';
    if (n.length > maxName) {
      return 'That name is too long (${n.length} characters). Keep it '
          'under $maxName.';
    }
    final start = startDate, end = deadline;
    if (start != null && end != null && end.isBefore(start)) {
      return 'The deadline is before the start date. Move one of them.';
    }
    return null;
  }
}
