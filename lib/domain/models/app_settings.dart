import 'package:freezed_annotation/freezed_annotation.dart';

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

    // AI
    /// Whether the app may send anything to Anthropic. Off until turned on
    /// in Settings › AI; the API key itself is never kept here (it lives in
    /// the system's credential store).
    @Default(false) bool aiEnabled,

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
