import '../../../data/db/app_database.dart';
import 'habits.dart';

/// What the habit editor is editing: a habit being written or changed.
/// Pure, so its rules are tested without a screen.
class HabitDraft {
  const HabitDraft({
    required this.name,
    required this.environment,
    this.color = defaultColor,
    this.schedule = HabitSchedule.daily,
    this.timesPerWeek = 3,
    this.weekdays = const {1, 2, 3, 4, 5},
  });

  /// A new habit on [environment]'s side.
  const HabitDraft.fresh(LifeEnvironment environment)
    : this(name: '', environment: environment);

  /// [h] as it is now.
  factory HabitDraft.of(Habit h) => HabitDraft(
    name: h.name,
    environment: h.environment,
    color: h.color,
    schedule: h.schedule,
    timesPerWeek: h.timesPerWeek.clamp(1, 7),
    weekdays: {...weekdaysOf(h.weekdayMask)},
  );

  /// The colour a habit has until one is picked (the table's default).
  static const defaultColor = 0xFF4D8DFF;

  /// The longest name the database takes.
  static const maxName = 120;

  final String name;
  final LifeEnvironment environment;

  /// ARGB.
  final int color;
  final HabitSchedule schedule;

  /// For "a number of times a week".
  final int timesPerWeek;

  /// For "specific days": 1 = Monday … 7 = Sunday.
  final Set<int> weekdays;

  HabitDraft copyWith({
    String? name,
    LifeEnvironment? environment,
    int? color,
    HabitSchedule? schedule,
    int? timesPerWeek,
    Set<int>? weekdays,
  }) => HabitDraft(
    name: name ?? this.name,
    environment: environment ?? this.environment,
    color: color ?? this.color,
    schedule: schedule ?? this.schedule,
    timesPerWeek: timesPerWeek ?? this.timesPerWeek,
    weekdays: weekdays ?? this.weekdays,
  );

  /// This with [weekday] added to its days, or taken off them.
  HabitDraft toggleWeekday(int weekday) => copyWith(
    weekdays: weekdays.contains(weekday)
        ? ({...weekdays}..remove(weekday))
        : {...weekdays, weekday},
  );

  /// Why this can't be saved (said to the user as is), or null when it can.
  String? get problem {
    final n = name.trim();
    if (n.isEmpty) return 'Give the habit a name.';
    if (n.length > maxName) {
      return 'That name is too long (${n.length} characters). Keep it to '
          'at most $maxName.';
    }
    if (schedule == HabitSchedule.custom && weekdays.isEmpty) {
      return 'Pick at least one day for it.';
    }
    return null;
  }
}
