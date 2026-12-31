// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_AppSettings _$AppSettingsFromJson(Map<String, dynamic> json) => _AppSettings(
  userName: json['userName'] as String? ?? 'You',
  themeMode:
      $enumDecodeNullable(_$AppThemeModeEnumMap, json['themeMode']) ??
      AppThemeMode.dark,
  accentColor: (json['accentColor'] as num?)?.toInt() ?? 0xFF4D8DFF,
  glassIntensity: (json['glassIntensity'] as num?)?.toDouble() ?? 0.5,
  blurIntensity: (json['blurIntensity'] as num?)?.toDouble() ?? 0.8,
  reduceMotion: json['reduceMotion'] as bool? ?? false,
  sidebarCollapsed: json['sidebarCollapsed'] as bool? ?? false,
  rightPanelOpen: json['rightPanelOpen'] as bool? ?? true,
  defaultEnvironment:
      $enumDecodeNullable(
        _$EnvironmentFilterEnumMap,
        json['defaultEnvironment'],
      ) ??
      EnvironmentFilter.all,
  defaultCaptureEnvironment:
      $enumDecodeNullable(
        _$LifeEnvironmentEnumMap,
        json['defaultCaptureEnvironment'],
      ) ??
      LifeEnvironment.work,
  weekStart: (json['weekStart'] as num?)?.toInt() ?? 1,
  use24h: json['use24h'] as bool? ?? false,
  dayFirst: json['dayFirst'] as bool? ?? true,
  notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
  notificationSound: json['notificationSound'] as bool? ?? true,
  defaultEventReminder: (json['defaultEventReminder'] as num?)?.toInt() ?? 10,
  categoryColors:
      (json['categoryColors'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, (e as num).toInt()),
      ) ??
      const <String, int>{},
  currency: json['currency'] as String? ?? 'USD',
  pomodoroMinutes: json['pomodoroMinutes'] == null
      ? 25
      : pomodoroMinutesFromJson(json['pomodoroMinutes']),
  workdayStartMinutes: json['workdayStartMinutes'] == null
      ? defaultWorkdayStartMinutes
      : workdayMinuteFromJson(json['workdayStartMinutes']),
  workdayEndMinutes: json['workdayEndMinutes'] == null
      ? defaultWorkdayEndMinutes
      : workdayMinuteFromJson(json['workdayEndMinutes']),
  aiEnabled: json['aiEnabled'] as bool? ?? false,
  aiModelId: aiModelIdFromJson(json['aiModelId']),
  aiWarnAtCents: json['aiWarnAtCents'] == null
      ? defaultAiWarnAtCents
      : aiWarnAtCentsFromJson(json['aiWarnAtCents']),
  aiStopAtCents: json['aiStopAtCents'] == null
      ? defaultAiStopAtCents
      : aiStopAtCentsFromJson(json['aiStopAtCents']),
  aiMaxOutputTokens: json['aiMaxOutputTokens'] == null
      ? defaultAiMaxOutputTokens
      : aiMaxOutputTokensFromJson(json['aiMaxOutputTokens']),
  aiTimeoutSeconds: json['aiTimeoutSeconds'] == null
      ? defaultAiTimeoutSeconds
      : aiTimeoutSecondsFromJson(json['aiTimeoutSeconds']),
  aiPriceOverrides: json['aiPriceOverrides'] == null
      ? const <String, ModelPrices>{}
      : aiPriceOverridesFromJson(json['aiPriceOverrides']),
  aiConsentAt: json['aiConsentAt'] == null
      ? null
      : DateTime.parse(json['aiConsentAt'] as String),
  aiBillingStoppedAt: json['aiBillingStoppedAt'] == null
      ? null
      : DateTime.parse(json['aiBillingStoppedAt'] as String),
  launchAtStartup: json['launchAtStartup'] as bool? ?? false,
  startMinimized: json['startMinimized'] as bool? ?? false,
  minimizeToTray: json['minimizeToTray'] as bool? ?? true,
  globalHotkeyEnabled: json['globalHotkeyEnabled'] as bool? ?? true,
  autoBackup: json['autoBackup'] as bool? ?? true,
  backupEveryDays: (json['backupEveryDays'] as num?)?.toInt() ?? 1,
  backupsToKeep: (json['backupsToKeep'] as num?)?.toInt() ?? 10,
  lastBackupAt: json['lastBackupAt'] == null
      ? null
      : DateTime.parse(json['lastBackupAt'] as String),
);

Map<String, dynamic> _$AppSettingsToJson(_AppSettings instance) =>
    <String, dynamic>{
      'userName': instance.userName,
      'themeMode': _$AppThemeModeEnumMap[instance.themeMode]!,
      'accentColor': instance.accentColor,
      'glassIntensity': instance.glassIntensity,
      'blurIntensity': instance.blurIntensity,
      'reduceMotion': instance.reduceMotion,
      'sidebarCollapsed': instance.sidebarCollapsed,
      'rightPanelOpen': instance.rightPanelOpen,
      'defaultEnvironment':
          _$EnvironmentFilterEnumMap[instance.defaultEnvironment]!,
      'defaultCaptureEnvironment':
          _$LifeEnvironmentEnumMap[instance.defaultCaptureEnvironment]!,
      'weekStart': instance.weekStart,
      'use24h': instance.use24h,
      'dayFirst': instance.dayFirst,
      'notificationsEnabled': instance.notificationsEnabled,
      'notificationSound': instance.notificationSound,
      'defaultEventReminder': instance.defaultEventReminder,
      'categoryColors': instance.categoryColors,
      'currency': instance.currency,
      'pomodoroMinutes': instance.pomodoroMinutes,
      'workdayStartMinutes': instance.workdayStartMinutes,
      'workdayEndMinutes': instance.workdayEndMinutes,
      'aiEnabled': instance.aiEnabled,
      'aiModelId': instance.aiModelId,
      'aiWarnAtCents': instance.aiWarnAtCents,
      'aiStopAtCents': instance.aiStopAtCents,
      'aiMaxOutputTokens': instance.aiMaxOutputTokens,
      'aiTimeoutSeconds': instance.aiTimeoutSeconds,
      'aiPriceOverrides': aiPriceOverridesToJson(instance.aiPriceOverrides),
      'aiConsentAt': instance.aiConsentAt?.toIso8601String(),
      'aiBillingStoppedAt': instance.aiBillingStoppedAt?.toIso8601String(),
      'launchAtStartup': instance.launchAtStartup,
      'startMinimized': instance.startMinimized,
      'minimizeToTray': instance.minimizeToTray,
      'globalHotkeyEnabled': instance.globalHotkeyEnabled,
      'autoBackup': instance.autoBackup,
      'backupEveryDays': instance.backupEveryDays,
      'backupsToKeep': instance.backupsToKeep,
      'lastBackupAt': instance.lastBackupAt?.toIso8601String(),
    };

const _$AppThemeModeEnumMap = {
  AppThemeMode.dark: 'dark',
  AppThemeMode.light: 'light',
  AppThemeMode.system: 'system',
};

const _$EnvironmentFilterEnumMap = {
  EnvironmentFilter.all: 'all',
  EnvironmentFilter.work: 'work',
  EnvironmentFilter.personal: 'personal',
};

const _$LifeEnvironmentEnumMap = {
  LifeEnvironment.work: 'work',
  LifeEnvironment.personal: 'personal',
};
