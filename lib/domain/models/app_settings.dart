import 'package:freezed_annotation/freezed_annotation.dart';

import '../services/working_hours.dart';
import 'ai_limits.dart';
import 'ai_model_defaults.dart';
import 'enums.dart';

part 'app_settings.freezed.dart';
part 'app_settings.g.dart';

enum AppThemeMode { dark, light, system }

/// User preferences, persisted as one JSON document in the settings table.
@freezed
abstract class AppSettings with _$AppSettings {
  const AppSettings._();

  const factory AppSettings({
    // Profile
    @Default('You') String userName,

    // Appearance
    @Default(AppThemeMode.dark) AppThemeMode themeMode,
    @Default(0xFF4D8DFF) int accentColor,

    /// 0 = most transparent, 1 = most opaque glass.
    @Default(0.5) double glassIntensity,

    /// 0 disables backdrop blur (fastest), 1 = full blur.
    @Default(0.8) double blurIntensity,
    @Default(false) bool reduceMotion,

    // Layout
    @Default(false) bool sidebarCollapsed,
    @Default(true) bool rightPanelOpen,

    // Behaviour
    @Default(EnvironmentFilter.all) EnvironmentFilter defaultEnvironment,

    /// Where new items go when nothing else decides.
    @Default(LifeEnvironment.work) LifeEnvironment defaultCaptureEnvironment,

    // Date & time
    @Default(1) int weekStart,
    @Default(false) bool use24h,
    @Default(true) bool dayFirst,

    // Notifications
    @Default(true) bool notificationsEnabled,
    @Default(true) bool notificationSound,

    /// Default minutes-before for new event reminders (null = none).
    @Default(10) int? defaultEventReminder,

    /// Colours of event categories (lower-case name -> ARGB): an event
    /// without its own colour takes its category's.
    @Default(<String, int>{}) Map<String, int> categoryColors,

    // Finance
    /// The currency a new transaction starts in (a three-letter code).
    /// Others can be picked per transaction; totals are never converted.
    @Default('USD') String currency,

    // Focus
    /// The length of a Pomodoro block in whole minutes (5 to 120; see
    /// pomodoroLength for a stored value outside that range).
    @JsonKey(fromJson: pomodoroMinutesFromJson)
    @Default(25)
    int pomodoroMinutes,

    // Planner
    /// When the workday starts, in minutes from midnight (540 is 09:00).
    /// Suggested time blocks are laid between this and
    /// [workdayEndMinutes]; read the pair through workdayHours, which keeps
    /// the end after the start.
    @JsonKey(fromJson: workdayStartFromJson)
    @Default(defaultWorkdayStartMinutes)
    int workdayStartMinutes,

    /// When the workday ends, in minutes from midnight (1080 is 18:00).
    @JsonKey(fromJson: workdayEndFromJson)
    @Default(defaultWorkdayEndMinutes)
    int workdayEndMinutes,

    // AI
    /// Whether the app may send anything to Anthropic. Off until turned on
    /// in Settings › AI; the API key itself is never kept here (it lives in
    /// the system's credential store).
    @Default(false) bool aiEnabled,

    /// The model JARVIS uses, an id from [AiModelDefaults]; null (or an id
    /// the app no longer offers) means the default model.
    @JsonKey(fromJson: aiModelIdFromJson) String? aiModelId,

    /// A warning once this month's AI spend reaches this many cents. Always
    /// below [aiStopAtCents] in use (see [AiLimits.of]).
    @JsonKey(fromJson: aiWarnAtCentsFromJson)
    @Default(defaultAiWarnAtCents)
    int aiWarnAtCents,

    /// No AI request that could take this month's spend past this many
    /// cents is sent. At most [aiStopCapCents] ($50).
    @JsonKey(fromJson: aiStopAtCentsFromJson)
    @Default(defaultAiStopAtCents)
    int aiStopAtCents,

    /// The most tokens one reply may use (see [aiMaxOutputTokensRange]).
    @JsonKey(fromJson: aiMaxOutputTokensFromJson)
    @Default(defaultAiMaxOutputTokens)
    int aiMaxOutputTokens,

    /// How long to wait for Anthropic, in seconds (see
    /// [aiTimeoutSecondsRange]).
    @JsonKey(fromJson: aiTimeoutSecondsFromJson)
    @Default(defaultAiTimeoutSeconds)
    int aiTimeoutSeconds,

    /// The user's corrections to a model's prices, by model id; a model
    /// without one uses [AiModel.prices].
    @JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson)
    @Default(<String, ModelPrices>{})
    Map<String, ModelPrices> aiPriceOverrides,

    // Startup & system
    @Default(false) bool launchAtStartup,
    @Default(false) bool startMinimized,
    @Default(true) bool minimizeToTray,
    @Default(true) bool globalHotkeyEnabled,

    // Backups
    @Default(true) bool autoBackup,
    @Default(1) int backupEveryDays,
    @Default(10) int backupsToKeep,
    DateTime? lastBackupAt,
  }) = _AppSettings;

  factory AppSettings.fromJson(Map<String, dynamic> json) =>
      _$AppSettingsFromJson(json);
}

/// A stored Pomodoro length read tolerantly: a whole number, or digits
/// stored as text ("30"); anything else (missing, fractional, words) is 25,
/// so one odd value never costs the user every other setting.
int pomodoroMinutesFromJson(Object? value) => switch (value) {
  final int n => n,
  final double d when d == d.truncateToDouble() && d.isFinite => d.toInt(),
  final String t when RegExp(r'^[0-9]{1,6}$').hasMatch(t.trim()) => int.parse(
    t.trim(),
  ),
  _ => 25,
};

/// A stored workday start read tolerantly (see [minuteOfDayFromJson]):
/// anything that isn't a time of day is 09:00.
int workdayStartFromJson(Object? value) =>
    minuteOfDayFromJson(value, defaultWorkdayStartMinutes);

/// A stored workday end read tolerantly (see [minuteOfDayFromJson]):
/// anything that isn't a time of day is 18:00.
int workdayEndFromJson(Object? value) =>
    minuteOfDayFromJson(value, defaultWorkdayEndMinutes);

/// A stored time of day in minutes from midnight: a whole number from 0 to
/// 1439, or such digits stored as text ("600"); anything else (missing,
/// fractional, out of the day, words) is [fallback], so one odd value
/// never costs the user every other setting.
int minuteOfDayFromJson(Object? value, int fallback) {
  final minutes = switch (value) {
    final int n => n,
    final double d when d == d.truncateToDouble() && d.isFinite => d.toInt(),
    final String t when RegExp(r'^[0-9]{1,6}$').hasMatch(t.trim()) => int.parse(
      t.trim(),
    ),
    _ => null,
  };
  return minutes != null && isMinuteOfDay(minutes) ? minutes : fallback;
}
