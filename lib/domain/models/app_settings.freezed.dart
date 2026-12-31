// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'app_settings.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$AppSettings {

 String get userName; AppThemeMode get themeMode; int get accentColor;/// 0 = most transparent, 1 = most opaque glass.
 double get glassIntensity;/// 0 disables backdrop blur (fastest), 1 = full blur.
 double get blurIntensity; bool get reduceMotion; bool get sidebarCollapsed; bool get rightPanelOpen; EnvironmentFilter get defaultEnvironment;/// Where new items go when nothing else decides.
 LifeEnvironment get defaultCaptureEnvironment; int get weekStart; bool get use24h; bool get dayFirst; bool get notificationsEnabled; bool get notificationSound;/// Default minutes-before for new event reminders (null = none).
 int? get defaultEventReminder;/// Colours of event categories (lower-case name -> ARGB): an event
/// without its own colour takes its category's.
 Map<String, int> get categoryColors;/// The currency a new transaction starts in (a three-letter code).
/// Others can be picked per transaction; totals are never converted.
 String get currency;/// The length of a Pomodoro block in whole minutes (5 to 120; see
/// pomodoroLength for a stored value outside that range).
@JsonKey(fromJson: pomodoroMinutesFromJson) int get pomodoroMinutes;/// When the workday starts, in minutes from midnight (540 is 09:00).
/// Suggested time blocks are laid between this and
/// [workdayEndMinutes]. Stored as read, so it may be anything a hand
/// edit left; always read the pair through workdayHours, which uses
/// both only when both are valid and the end is after the start.
@JsonKey(fromJson: workdayMinuteFromJson) int get workdayStartMinutes;/// When the workday ends, in minutes from midnight (1080 is 18:00).
/// Read it with the start through workdayHours.
@JsonKey(fromJson: workdayMinuteFromJson) int get workdayEndMinutes;/// Whether the app may send anything to Anthropic. Off until turned on
/// in Settings › AI; the API key itself is never kept here (it lives in
/// the system's credential store).
 bool get aiEnabled;/// The model JARVIS uses, an id from [AiModelDefaults]; null (or an id
/// the app no longer offers) means the default model.
@JsonKey(fromJson: aiModelIdFromJson) String? get aiModelId;/// A warning once this month's AI spend reaches this many cents. Always
/// below [aiStopAtCents] in use (see [AiLimits.of]).
@JsonKey(fromJson: aiWarnAtCentsFromJson) int get aiWarnAtCents;/// No AI request that could take this month's spend past this many
/// cents is sent. At most [aiStopCapCents] ($50).
@JsonKey(fromJson: aiStopAtCentsFromJson) int get aiStopAtCents;/// The most tokens one reply may use (see [aiMaxOutputTokensRange]).
@JsonKey(fromJson: aiMaxOutputTokensFromJson) int get aiMaxOutputTokens;/// How long to wait for Anthropic, in seconds (see
/// [aiTimeoutSecondsRange]).
@JsonKey(fromJson: aiTimeoutSecondsFromJson) int get aiTimeoutSeconds;/// The user's corrections to a model's prices, by model id; a model
/// without one uses [AiModel.prices].
@JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson) Map<String, ModelPrices> get aiPriceOverrides;/// When the person accepted, on the JARVIS page, that messages they
/// send go to Anthropic with their own key; null until then, and
/// nothing is sent from that page before it's set.
 DateTime? get aiConsentAt;/// When Anthropic refused a request over billing (402, or its spend
/// cap): AI was turned off then, and stays locked until it's turned
/// back on in Settings › AI, which clears this. Null otherwise.
 DateTime? get aiBillingStoppedAt; bool get launchAtStartup; bool get startMinimized; bool get minimizeToTray; bool get globalHotkeyEnabled; bool get autoBackup; int get backupEveryDays; int get backupsToKeep; DateTime? get lastBackupAt;
/// Create a copy of AppSettings
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppSettingsCopyWith<AppSettings> get copyWith => _$AppSettingsCopyWithImpl<AppSettings>(this as AppSettings, _$identity);

  /// Serializes this AppSettings to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as AppSettings;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppSettings&&(identical(other.userName, _this.userName) || other.userName == _this.userName)&&(identical(other.themeMode, _this.themeMode) || other.themeMode == _this.themeMode)&&(identical(other.accentColor, _this.accentColor) || other.accentColor == _this.accentColor)&&(identical(other.glassIntensity, _this.glassIntensity) || other.glassIntensity == _this.glassIntensity)&&(identical(other.blurIntensity, _this.blurIntensity) || other.blurIntensity == _this.blurIntensity)&&(identical(other.reduceMotion, _this.reduceMotion) || other.reduceMotion == _this.reduceMotion)&&(identical(other.sidebarCollapsed, _this.sidebarCollapsed) || other.sidebarCollapsed == _this.sidebarCollapsed)&&(identical(other.rightPanelOpen, _this.rightPanelOpen) || other.rightPanelOpen == _this.rightPanelOpen)&&(identical(other.defaultEnvironment, _this.defaultEnvironment) || other.defaultEnvironment == _this.defaultEnvironment)&&(identical(other.defaultCaptureEnvironment, _this.defaultCaptureEnvironment) || other.defaultCaptureEnvironment == _this.defaultCaptureEnvironment)&&(identical(other.weekStart, _this.weekStart) || other.weekStart == _this.weekStart)&&(identical(other.use24h, _this.use24h) || other.use24h == _this.use24h)&&(identical(other.dayFirst, _this.dayFirst) || other.dayFirst == _this.dayFirst)&&(identical(other.notificationsEnabled, _this.notificationsEnabled) || other.notificationsEnabled == _this.notificationsEnabled)&&(identical(other.notificationSound, _this.notificationSound) || other.notificationSound == _this.notificationSound)&&(identical(other.defaultEventReminder, _this.defaultEventReminder) || other.defaultEventReminder == _this.defaultEventReminder)&&const DeepCollectionEquality().equals(other.categoryColors, _this.categoryColors)&&(identical(other.currency, _this.currency) || other.currency == _this.currency)&&(identical(other.pomodoroMinutes, _this.pomodoroMinutes) || other.pomodoroMinutes == _this.pomodoroMinutes)&&(identical(other.workdayStartMinutes, _this.workdayStartMinutes) || other.workdayStartMinutes == _this.workdayStartMinutes)&&(identical(other.workdayEndMinutes, _this.workdayEndMinutes) || other.workdayEndMinutes == _this.workdayEndMinutes)&&(identical(other.aiEnabled, _this.aiEnabled) || other.aiEnabled == _this.aiEnabled)&&(identical(other.aiModelId, _this.aiModelId) || other.aiModelId == _this.aiModelId)&&(identical(other.aiWarnAtCents, _this.aiWarnAtCents) || other.aiWarnAtCents == _this.aiWarnAtCents)&&(identical(other.aiStopAtCents, _this.aiStopAtCents) || other.aiStopAtCents == _this.aiStopAtCents)&&(identical(other.aiMaxOutputTokens, _this.aiMaxOutputTokens) || other.aiMaxOutputTokens == _this.aiMaxOutputTokens)&&(identical(other.aiTimeoutSeconds, _this.aiTimeoutSeconds) || other.aiTimeoutSeconds == _this.aiTimeoutSeconds)&&const DeepCollectionEquality().equals(other.aiPriceOverrides, _this.aiPriceOverrides)&&(identical(other.aiConsentAt, _this.aiConsentAt) || other.aiConsentAt == _this.aiConsentAt)&&(identical(other.aiBillingStoppedAt, _this.aiBillingStoppedAt) || other.aiBillingStoppedAt == _this.aiBillingStoppedAt)&&(identical(other.launchAtStartup, _this.launchAtStartup) || other.launchAtStartup == _this.launchAtStartup)&&(identical(other.startMinimized, _this.startMinimized) || other.startMinimized == _this.startMinimized)&&(identical(other.minimizeToTray, _this.minimizeToTray) || other.minimizeToTray == _this.minimizeToTray)&&(identical(other.globalHotkeyEnabled, _this.globalHotkeyEnabled) || other.globalHotkeyEnabled == _this.globalHotkeyEnabled)&&(identical(other.autoBackup, _this.autoBackup) || other.autoBackup == _this.autoBackup)&&(identical(other.backupEveryDays, _this.backupEveryDays) || other.backupEveryDays == _this.backupEveryDays)&&(identical(other.backupsToKeep, _this.backupsToKeep) || other.backupsToKeep == _this.backupsToKeep)&&(identical(other.lastBackupAt, _this.lastBackupAt) || other.lastBackupAt == _this.lastBackupAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as AppSettings;
  return Object.hashAll([runtimeType,_this.userName,_this.themeMode,_this.accentColor,_this.glassIntensity,_this.blurIntensity,_this.reduceMotion,_this.sidebarCollapsed,_this.rightPanelOpen,_this.defaultEnvironment,_this.defaultCaptureEnvironment,_this.weekStart,_this.use24h,_this.dayFirst,_this.notificationsEnabled,_this.notificationSound,_this.defaultEventReminder,const DeepCollectionEquality().hash(_this.categoryColors),_this.currency,_this.pomodoroMinutes,_this.workdayStartMinutes,_this.workdayEndMinutes,_this.aiEnabled,_this.aiModelId,_this.aiWarnAtCents,_this.aiStopAtCents,_this.aiMaxOutputTokens,_this.aiTimeoutSeconds,const DeepCollectionEquality().hash(_this.aiPriceOverrides),_this.aiConsentAt,_this.aiBillingStoppedAt,_this.launchAtStartup,_this.startMinimized,_this.minimizeToTray,_this.globalHotkeyEnabled,_this.autoBackup,_this.backupEveryDays,_this.backupsToKeep,_this.lastBackupAt]);
}

@override
String toString() {
  final _this = this as AppSettings;
  return 'AppSettings(userName: ${_this.userName}, themeMode: ${_this.themeMode}, accentColor: ${_this.accentColor}, glassIntensity: ${_this.glassIntensity}, blurIntensity: ${_this.blurIntensity}, reduceMotion: ${_this.reduceMotion}, sidebarCollapsed: ${_this.sidebarCollapsed}, rightPanelOpen: ${_this.rightPanelOpen}, defaultEnvironment: ${_this.defaultEnvironment}, defaultCaptureEnvironment: ${_this.defaultCaptureEnvironment}, weekStart: ${_this.weekStart}, use24h: ${_this.use24h}, dayFirst: ${_this.dayFirst}, notificationsEnabled: ${_this.notificationsEnabled}, notificationSound: ${_this.notificationSound}, defaultEventReminder: ${_this.defaultEventReminder}, categoryColors: ${_this.categoryColors}, currency: ${_this.currency}, pomodoroMinutes: ${_this.pomodoroMinutes}, workdayStartMinutes: ${_this.workdayStartMinutes}, workdayEndMinutes: ${_this.workdayEndMinutes}, aiEnabled: ${_this.aiEnabled}, aiModelId: ${_this.aiModelId}, aiWarnAtCents: ${_this.aiWarnAtCents}, aiStopAtCents: ${_this.aiStopAtCents}, aiMaxOutputTokens: ${_this.aiMaxOutputTokens}, aiTimeoutSeconds: ${_this.aiTimeoutSeconds}, aiPriceOverrides: ${_this.aiPriceOverrides}, aiConsentAt: ${_this.aiConsentAt}, aiBillingStoppedAt: ${_this.aiBillingStoppedAt}, launchAtStartup: ${_this.launchAtStartup}, startMinimized: ${_this.startMinimized}, minimizeToTray: ${_this.minimizeToTray}, globalHotkeyEnabled: ${_this.globalHotkeyEnabled}, autoBackup: ${_this.autoBackup}, backupEveryDays: ${_this.backupEveryDays}, backupsToKeep: ${_this.backupsToKeep}, lastBackupAt: ${_this.lastBackupAt})';
}


}

/// @nodoc
abstract mixin class $AppSettingsCopyWith<$Res>  {
  factory $AppSettingsCopyWith(AppSettings value, $Res Function(AppSettings) _then) = _$AppSettingsCopyWithImpl;
@useResult
$Res call({
 String userName, AppThemeMode themeMode, int accentColor, double glassIntensity, double blurIntensity, bool reduceMotion, bool sidebarCollapsed, bool rightPanelOpen, EnvironmentFilter defaultEnvironment, LifeEnvironment defaultCaptureEnvironment, int weekStart, bool use24h, bool dayFirst, bool notificationsEnabled, bool notificationSound, int? defaultEventReminder, Map<String, int> categoryColors, String currency,@JsonKey(fromJson: pomodoroMinutesFromJson) int pomodoroMinutes,@JsonKey(fromJson: workdayMinuteFromJson) int workdayStartMinutes,@JsonKey(fromJson: workdayMinuteFromJson) int workdayEndMinutes, bool aiEnabled,@JsonKey(fromJson: aiModelIdFromJson) String? aiModelId,@JsonKey(fromJson: aiWarnAtCentsFromJson) int aiWarnAtCents,@JsonKey(fromJson: aiStopAtCentsFromJson) int aiStopAtCents,@JsonKey(fromJson: aiMaxOutputTokensFromJson) int aiMaxOutputTokens,@JsonKey(fromJson: aiTimeoutSecondsFromJson) int aiTimeoutSeconds,@JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson) Map<String, ModelPrices> aiPriceOverrides, DateTime? aiConsentAt, DateTime? aiBillingStoppedAt, bool launchAtStartup, bool startMinimized, bool minimizeToTray, bool globalHotkeyEnabled, bool autoBackup, int backupEveryDays, int backupsToKeep, DateTime? lastBackupAt
});




}
/// @nodoc
class _$AppSettingsCopyWithImpl<$Res>
    implements $AppSettingsCopyWith<$Res> {
  _$AppSettingsCopyWithImpl(this._self, this._then);

  final AppSettings _self;
  final $Res Function(AppSettings) _then;

/// Create a copy of AppSettings
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? userName = null,Object? themeMode = null,Object? accentColor = null,Object? glassIntensity = null,Object? blurIntensity = null,Object? reduceMotion = null,Object? sidebarCollapsed = null,Object? rightPanelOpen = null,Object? defaultEnvironment = null,Object? defaultCaptureEnvironment = null,Object? weekStart = null,Object? use24h = null,Object? dayFirst = null,Object? notificationsEnabled = null,Object? notificationSound = null,Object? defaultEventReminder = freezed,Object? categoryColors = null,Object? currency = null,Object? pomodoroMinutes = null,Object? workdayStartMinutes = null,Object? workdayEndMinutes = null,Object? aiEnabled = null,Object? aiModelId = freezed,Object? aiWarnAtCents = null,Object? aiStopAtCents = null,Object? aiMaxOutputTokens = null,Object? aiTimeoutSeconds = null,Object? aiPriceOverrides = null,Object? aiConsentAt = freezed,Object? aiBillingStoppedAt = freezed,Object? launchAtStartup = null,Object? startMinimized = null,Object? minimizeToTray = null,Object? globalHotkeyEnabled = null,Object? autoBackup = null,Object? backupEveryDays = null,Object? backupsToKeep = null,Object? lastBackupAt = freezed,}) {
  return _then(AppSettings(
userName: null == userName ? _self.userName : userName // ignore: cast_nullable_to_non_nullable
as String,themeMode: null == themeMode ? _self.themeMode : themeMode // ignore: cast_nullable_to_non_nullable
as AppThemeMode,accentColor: null == accentColor ? _self.accentColor : accentColor // ignore: cast_nullable_to_non_nullable
as int,glassIntensity: null == glassIntensity ? _self.glassIntensity : glassIntensity // ignore: cast_nullable_to_non_nullable
as double,blurIntensity: null == blurIntensity ? _self.blurIntensity : blurIntensity // ignore: cast_nullable_to_non_nullable
as double,reduceMotion: null == reduceMotion ? _self.reduceMotion : reduceMotion // ignore: cast_nullable_to_non_nullable
as bool,sidebarCollapsed: null == sidebarCollapsed ? _self.sidebarCollapsed : sidebarCollapsed // ignore: cast_nullable_to_non_nullable
as bool,rightPanelOpen: null == rightPanelOpen ? _self.rightPanelOpen : rightPanelOpen // ignore: cast_nullable_to_non_nullable
as bool,defaultEnvironment: null == defaultEnvironment ? _self.defaultEnvironment : defaultEnvironment // ignore: cast_nullable_to_non_nullable
as EnvironmentFilter,defaultCaptureEnvironment: null == defaultCaptureEnvironment ? _self.defaultCaptureEnvironment : defaultCaptureEnvironment // ignore: cast_nullable_to_non_nullable
as LifeEnvironment,weekStart: null == weekStart ? _self.weekStart : weekStart // ignore: cast_nullable_to_non_nullable
as int,use24h: null == use24h ? _self.use24h : use24h // ignore: cast_nullable_to_non_nullable
as bool,dayFirst: null == dayFirst ? _self.dayFirst : dayFirst // ignore: cast_nullable_to_non_nullable
as bool,notificationsEnabled: null == notificationsEnabled ? _self.notificationsEnabled : notificationsEnabled // ignore: cast_nullable_to_non_nullable
as bool,notificationSound: null == notificationSound ? _self.notificationSound : notificationSound // ignore: cast_nullable_to_non_nullable
as bool,defaultEventReminder: freezed == defaultEventReminder ? _self.defaultEventReminder : defaultEventReminder // ignore: cast_nullable_to_non_nullable
as int?,categoryColors: null == categoryColors ? _self.categoryColors : categoryColors // ignore: cast_nullable_to_non_nullable
as Map<String, int>,currency: null == currency ? _self.currency : currency // ignore: cast_nullable_to_non_nullable
as String,pomodoroMinutes: null == pomodoroMinutes ? _self.pomodoroMinutes : pomodoroMinutes // ignore: cast_nullable_to_non_nullable
as int,workdayStartMinutes: null == workdayStartMinutes ? _self.workdayStartMinutes : workdayStartMinutes // ignore: cast_nullable_to_non_nullable
as int,workdayEndMinutes: null == workdayEndMinutes ? _self.workdayEndMinutes : workdayEndMinutes // ignore: cast_nullable_to_non_nullable
as int,aiEnabled: null == aiEnabled ? _self.aiEnabled : aiEnabled // ignore: cast_nullable_to_non_nullable
as bool,aiModelId: freezed == aiModelId ? _self.aiModelId : aiModelId // ignore: cast_nullable_to_non_nullable
as String?,aiWarnAtCents: null == aiWarnAtCents ? _self.aiWarnAtCents : aiWarnAtCents // ignore: cast_nullable_to_non_nullable
as int,aiStopAtCents: null == aiStopAtCents ? _self.aiStopAtCents : aiStopAtCents // ignore: cast_nullable_to_non_nullable
as int,aiMaxOutputTokens: null == aiMaxOutputTokens ? _self.aiMaxOutputTokens : aiMaxOutputTokens // ignore: cast_nullable_to_non_nullable
as int,aiTimeoutSeconds: null == aiTimeoutSeconds ? _self.aiTimeoutSeconds : aiTimeoutSeconds // ignore: cast_nullable_to_non_nullable
as int,aiPriceOverrides: null == aiPriceOverrides ? _self.aiPriceOverrides : aiPriceOverrides // ignore: cast_nullable_to_non_nullable
as Map<String, ModelPrices>,aiConsentAt: freezed == aiConsentAt ? _self.aiConsentAt : aiConsentAt // ignore: cast_nullable_to_non_nullable
as DateTime?,aiBillingStoppedAt: freezed == aiBillingStoppedAt ? _self.aiBillingStoppedAt : aiBillingStoppedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,launchAtStartup: null == launchAtStartup ? _self.launchAtStartup : launchAtStartup // ignore: cast_nullable_to_non_nullable
as bool,startMinimized: null == startMinimized ? _self.startMinimized : startMinimized // ignore: cast_nullable_to_non_nullable
as bool,minimizeToTray: null == minimizeToTray ? _self.minimizeToTray : minimizeToTray // ignore: cast_nullable_to_non_nullable
as bool,globalHotkeyEnabled: null == globalHotkeyEnabled ? _self.globalHotkeyEnabled : globalHotkeyEnabled // ignore: cast_nullable_to_non_nullable
as bool,autoBackup: null == autoBackup ? _self.autoBackup : autoBackup // ignore: cast_nullable_to_non_nullable
as bool,backupEveryDays: null == backupEveryDays ? _self.backupEveryDays : backupEveryDays // ignore: cast_nullable_to_non_nullable
as int,backupsToKeep: null == backupsToKeep ? _self.backupsToKeep : backupsToKeep // ignore: cast_nullable_to_non_nullable
as int,lastBackupAt: freezed == lastBackupAt ? _self.lastBackupAt : lastBackupAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}

}


/// Adds pattern-matching-related methods to [AppSettings].
extension AppSettingsPatterns on AppSettings {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _AppSettings value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _AppSettings() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _AppSettings value)  $default,){
final _that = this;
switch (_that) {
case _AppSettings():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _AppSettings value)?  $default,){
final _that = this;
switch (_that) {
case _AppSettings() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String userName,  AppThemeMode themeMode,  int accentColor,  double glassIntensity,  double blurIntensity,  bool reduceMotion,  bool sidebarCollapsed,  bool rightPanelOpen,  EnvironmentFilter defaultEnvironment,  LifeEnvironment defaultCaptureEnvironment,  int weekStart,  bool use24h,  bool dayFirst,  bool notificationsEnabled,  bool notificationSound,  int? defaultEventReminder,  Map<String, int> categoryColors,  String currency, @JsonKey(fromJson: pomodoroMinutesFromJson)  int pomodoroMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayStartMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayEndMinutes,  bool aiEnabled, @JsonKey(fromJson: aiModelIdFromJson)  String? aiModelId, @JsonKey(fromJson: aiWarnAtCentsFromJson)  int aiWarnAtCents, @JsonKey(fromJson: aiStopAtCentsFromJson)  int aiStopAtCents, @JsonKey(fromJson: aiMaxOutputTokensFromJson)  int aiMaxOutputTokens, @JsonKey(fromJson: aiTimeoutSecondsFromJson)  int aiTimeoutSeconds, @JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson)  Map<String, ModelPrices> aiPriceOverrides,  DateTime? aiConsentAt,  DateTime? aiBillingStoppedAt,  bool launchAtStartup,  bool startMinimized,  bool minimizeToTray,  bool globalHotkeyEnabled,  bool autoBackup,  int backupEveryDays,  int backupsToKeep,  DateTime? lastBackupAt)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _AppSettings() when $default != null:
return $default(_that.userName,_that.themeMode,_that.accentColor,_that.glassIntensity,_that.blurIntensity,_that.reduceMotion,_that.sidebarCollapsed,_that.rightPanelOpen,_that.defaultEnvironment,_that.defaultCaptureEnvironment,_that.weekStart,_that.use24h,_that.dayFirst,_that.notificationsEnabled,_that.notificationSound,_that.defaultEventReminder,_that.categoryColors,_that.currency,_that.pomodoroMinutes,_that.workdayStartMinutes,_that.workdayEndMinutes,_that.aiEnabled,_that.aiModelId,_that.aiWarnAtCents,_that.aiStopAtCents,_that.aiMaxOutputTokens,_that.aiTimeoutSeconds,_that.aiPriceOverrides,_that.aiConsentAt,_that.aiBillingStoppedAt,_that.launchAtStartup,_that.startMinimized,_that.minimizeToTray,_that.globalHotkeyEnabled,_that.autoBackup,_that.backupEveryDays,_that.backupsToKeep,_that.lastBackupAt);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String userName,  AppThemeMode themeMode,  int accentColor,  double glassIntensity,  double blurIntensity,  bool reduceMotion,  bool sidebarCollapsed,  bool rightPanelOpen,  EnvironmentFilter defaultEnvironment,  LifeEnvironment defaultCaptureEnvironment,  int weekStart,  bool use24h,  bool dayFirst,  bool notificationsEnabled,  bool notificationSound,  int? defaultEventReminder,  Map<String, int> categoryColors,  String currency, @JsonKey(fromJson: pomodoroMinutesFromJson)  int pomodoroMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayStartMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayEndMinutes,  bool aiEnabled, @JsonKey(fromJson: aiModelIdFromJson)  String? aiModelId, @JsonKey(fromJson: aiWarnAtCentsFromJson)  int aiWarnAtCents, @JsonKey(fromJson: aiStopAtCentsFromJson)  int aiStopAtCents, @JsonKey(fromJson: aiMaxOutputTokensFromJson)  int aiMaxOutputTokens, @JsonKey(fromJson: aiTimeoutSecondsFromJson)  int aiTimeoutSeconds, @JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson)  Map<String, ModelPrices> aiPriceOverrides,  DateTime? aiConsentAt,  DateTime? aiBillingStoppedAt,  bool launchAtStartup,  bool startMinimized,  bool minimizeToTray,  bool globalHotkeyEnabled,  bool autoBackup,  int backupEveryDays,  int backupsToKeep,  DateTime? lastBackupAt)  $default,) {final _that = this;
switch (_that) {
case _AppSettings():
return $default(_that.userName,_that.themeMode,_that.accentColor,_that.glassIntensity,_that.blurIntensity,_that.reduceMotion,_that.sidebarCollapsed,_that.rightPanelOpen,_that.defaultEnvironment,_that.defaultCaptureEnvironment,_that.weekStart,_that.use24h,_that.dayFirst,_that.notificationsEnabled,_that.notificationSound,_that.defaultEventReminder,_that.categoryColors,_that.currency,_that.pomodoroMinutes,_that.workdayStartMinutes,_that.workdayEndMinutes,_that.aiEnabled,_that.aiModelId,_that.aiWarnAtCents,_that.aiStopAtCents,_that.aiMaxOutputTokens,_that.aiTimeoutSeconds,_that.aiPriceOverrides,_that.aiConsentAt,_that.aiBillingStoppedAt,_that.launchAtStartup,_that.startMinimized,_that.minimizeToTray,_that.globalHotkeyEnabled,_that.autoBackup,_that.backupEveryDays,_that.backupsToKeep,_that.lastBackupAt);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String userName,  AppThemeMode themeMode,  int accentColor,  double glassIntensity,  double blurIntensity,  bool reduceMotion,  bool sidebarCollapsed,  bool rightPanelOpen,  EnvironmentFilter defaultEnvironment,  LifeEnvironment defaultCaptureEnvironment,  int weekStart,  bool use24h,  bool dayFirst,  bool notificationsEnabled,  bool notificationSound,  int? defaultEventReminder,  Map<String, int> categoryColors,  String currency, @JsonKey(fromJson: pomodoroMinutesFromJson)  int pomodoroMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayStartMinutes, @JsonKey(fromJson: workdayMinuteFromJson)  int workdayEndMinutes,  bool aiEnabled, @JsonKey(fromJson: aiModelIdFromJson)  String? aiModelId, @JsonKey(fromJson: aiWarnAtCentsFromJson)  int aiWarnAtCents, @JsonKey(fromJson: aiStopAtCentsFromJson)  int aiStopAtCents, @JsonKey(fromJson: aiMaxOutputTokensFromJson)  int aiMaxOutputTokens, @JsonKey(fromJson: aiTimeoutSecondsFromJson)  int aiTimeoutSeconds, @JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson)  Map<String, ModelPrices> aiPriceOverrides,  DateTime? aiConsentAt,  DateTime? aiBillingStoppedAt,  bool launchAtStartup,  bool startMinimized,  bool minimizeToTray,  bool globalHotkeyEnabled,  bool autoBackup,  int backupEveryDays,  int backupsToKeep,  DateTime? lastBackupAt)?  $default,) {final _that = this;
switch (_that) {
case _AppSettings() when $default != null:
return $default(_that.userName,_that.themeMode,_that.accentColor,_that.glassIntensity,_that.blurIntensity,_that.reduceMotion,_that.sidebarCollapsed,_that.rightPanelOpen,_that.defaultEnvironment,_that.defaultCaptureEnvironment,_that.weekStart,_that.use24h,_that.dayFirst,_that.notificationsEnabled,_that.notificationSound,_that.defaultEventReminder,_that.categoryColors,_that.currency,_that.pomodoroMinutes,_that.workdayStartMinutes,_that.workdayEndMinutes,_that.aiEnabled,_that.aiModelId,_that.aiWarnAtCents,_that.aiStopAtCents,_that.aiMaxOutputTokens,_that.aiTimeoutSeconds,_that.aiPriceOverrides,_that.aiConsentAt,_that.aiBillingStoppedAt,_that.launchAtStartup,_that.startMinimized,_that.minimizeToTray,_that.globalHotkeyEnabled,_that.autoBackup,_that.backupEveryDays,_that.backupsToKeep,_that.lastBackupAt);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _AppSettings extends AppSettings {
  const _AppSettings({this.userName = 'You', this.themeMode = AppThemeMode.dark, this.accentColor = 0xFF4D8DFF, this.glassIntensity = 0.5, this.blurIntensity = 0.8, this.reduceMotion = false, this.sidebarCollapsed = false, this.rightPanelOpen = true, this.defaultEnvironment = EnvironmentFilter.all, this.defaultCaptureEnvironment = LifeEnvironment.work, this.weekStart = 1, this.use24h = false, this.dayFirst = true, this.notificationsEnabled = true, this.notificationSound = true, this.defaultEventReminder = 10,  Map<String, int> categoryColors = const <String, int>{}, this.currency = 'USD', @JsonKey(fromJson: pomodoroMinutesFromJson) this.pomodoroMinutes = 25, @JsonKey(fromJson: workdayMinuteFromJson) this.workdayStartMinutes = defaultWorkdayStartMinutes, @JsonKey(fromJson: workdayMinuteFromJson) this.workdayEndMinutes = defaultWorkdayEndMinutes, this.aiEnabled = false, @JsonKey(fromJson: aiModelIdFromJson) this.aiModelId, @JsonKey(fromJson: aiWarnAtCentsFromJson) this.aiWarnAtCents = defaultAiWarnAtCents, @JsonKey(fromJson: aiStopAtCentsFromJson) this.aiStopAtCents = defaultAiStopAtCents, @JsonKey(fromJson: aiMaxOutputTokensFromJson) this.aiMaxOutputTokens = defaultAiMaxOutputTokens, @JsonKey(fromJson: aiTimeoutSecondsFromJson) this.aiTimeoutSeconds = defaultAiTimeoutSeconds, @JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson)  Map<String, ModelPrices> aiPriceOverrides = const <String, ModelPrices>{}, this.aiConsentAt, this.aiBillingStoppedAt, this.launchAtStartup = false, this.startMinimized = false, this.minimizeToTray = true, this.globalHotkeyEnabled = true, this.autoBackup = true, this.backupEveryDays = 1, this.backupsToKeep = 10, this.lastBackupAt}): _categoryColors = categoryColors,_aiPriceOverrides = aiPriceOverrides,super._();
  factory _AppSettings.fromJson(Map<String, dynamic> json) => _$AppSettingsFromJson(json);

@override@JsonKey() final  String userName;
@override@JsonKey() final  AppThemeMode themeMode;
@override@JsonKey() final  int accentColor;
/// 0 = most transparent, 1 = most opaque glass.
@override@JsonKey() final  double glassIntensity;
/// 0 disables backdrop blur (fastest), 1 = full blur.
@override@JsonKey() final  double blurIntensity;
@override@JsonKey() final  bool reduceMotion;
@override@JsonKey() final  bool sidebarCollapsed;
@override@JsonKey() final  bool rightPanelOpen;
@override@JsonKey() final  EnvironmentFilter defaultEnvironment;
/// Where new items go when nothing else decides.
@override@JsonKey() final  LifeEnvironment defaultCaptureEnvironment;
@override@JsonKey() final  int weekStart;
@override@JsonKey() final  bool use24h;
@override@JsonKey() final  bool dayFirst;
@override@JsonKey() final  bool notificationsEnabled;
@override@JsonKey() final  bool notificationSound;
/// Default minutes-before for new event reminders (null = none).
@override@JsonKey() final  int? defaultEventReminder;
/// Colours of event categories (lower-case name -> ARGB): an event
/// without its own colour takes its category's.
 final  Map<String, int> _categoryColors;
/// Colours of event categories (lower-case name -> ARGB): an event
/// without its own colour takes its category's.
@override@JsonKey() Map<String, int> get categoryColors {
  if (_categoryColors is EqualUnmodifiableMapView) return _categoryColors;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_categoryColors);
}

/// The currency a new transaction starts in (a three-letter code).
/// Others can be picked per transaction; totals are never converted.
@override@JsonKey() final  String currency;
/// The length of a Pomodoro block in whole minutes (5 to 120; see
/// pomodoroLength for a stored value outside that range).
@override@JsonKey(fromJson: pomodoroMinutesFromJson) final  int pomodoroMinutes;
/// When the workday starts, in minutes from midnight (540 is 09:00).
/// Suggested time blocks are laid between this and
/// [workdayEndMinutes]. Stored as read, so it may be anything a hand
/// edit left; always read the pair through workdayHours, which uses
/// both only when both are valid and the end is after the start.
@override@JsonKey(fromJson: workdayMinuteFromJson) final  int workdayStartMinutes;
/// When the workday ends, in minutes from midnight (1080 is 18:00).
/// Read it with the start through workdayHours.
@override@JsonKey(fromJson: workdayMinuteFromJson) final  int workdayEndMinutes;
/// Whether the app may send anything to Anthropic. Off until turned on
/// in Settings › AI; the API key itself is never kept here (it lives in
/// the system's credential store).
@override@JsonKey() final  bool aiEnabled;
/// The model JARVIS uses, an id from [AiModelDefaults]; null (or an id
/// the app no longer offers) means the default model.
@override@JsonKey(fromJson: aiModelIdFromJson) final  String? aiModelId;
/// A warning once this month's AI spend reaches this many cents. Always
/// below [aiStopAtCents] in use (see [AiLimits.of]).
@override@JsonKey(fromJson: aiWarnAtCentsFromJson) final  int aiWarnAtCents;
/// No AI request that could take this month's spend past this many
/// cents is sent. At most [aiStopCapCents] ($50).
@override@JsonKey(fromJson: aiStopAtCentsFromJson) final  int aiStopAtCents;
/// The most tokens one reply may use (see [aiMaxOutputTokensRange]).
@override@JsonKey(fromJson: aiMaxOutputTokensFromJson) final  int aiMaxOutputTokens;
/// How long to wait for Anthropic, in seconds (see
/// [aiTimeoutSecondsRange]).
@override@JsonKey(fromJson: aiTimeoutSecondsFromJson) final  int aiTimeoutSeconds;
/// The user's corrections to a model's prices, by model id; a model
/// without one uses [AiModel.prices].
 final  Map<String, ModelPrices> _aiPriceOverrides;
/// The user's corrections to a model's prices, by model id; a model
/// without one uses [AiModel.prices].
@override@JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson) Map<String, ModelPrices> get aiPriceOverrides {
  if (_aiPriceOverrides is EqualUnmodifiableMapView) return _aiPriceOverrides;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_aiPriceOverrides);
}

/// When the person accepted, on the JARVIS page, that messages they
/// send go to Anthropic with their own key; null until then, and
/// nothing is sent from that page before it's set.
@override final  DateTime? aiConsentAt;
/// When Anthropic refused a request over billing (402, or its spend
/// cap): AI was turned off then, and stays locked until it's turned
/// back on in Settings › AI, which clears this. Null otherwise.
@override final  DateTime? aiBillingStoppedAt;
@override@JsonKey() final  bool launchAtStartup;
@override@JsonKey() final  bool startMinimized;
@override@JsonKey() final  bool minimizeToTray;
@override@JsonKey() final  bool globalHotkeyEnabled;
@override@JsonKey() final  bool autoBackup;
@override@JsonKey() final  int backupEveryDays;
@override@JsonKey() final  int backupsToKeep;
@override final  DateTime? lastBackupAt;

/// Create a copy of AppSettings
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$AppSettingsCopyWith<_AppSettings> get copyWith => __$AppSettingsCopyWithImpl<_AppSettings>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$AppSettingsToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _AppSettings&&(identical(other.userName, userName) || other.userName == userName)&&(identical(other.themeMode, themeMode) || other.themeMode == themeMode)&&(identical(other.accentColor, accentColor) || other.accentColor == accentColor)&&(identical(other.glassIntensity, glassIntensity) || other.glassIntensity == glassIntensity)&&(identical(other.blurIntensity, blurIntensity) || other.blurIntensity == blurIntensity)&&(identical(other.reduceMotion, reduceMotion) || other.reduceMotion == reduceMotion)&&(identical(other.sidebarCollapsed, sidebarCollapsed) || other.sidebarCollapsed == sidebarCollapsed)&&(identical(other.rightPanelOpen, rightPanelOpen) || other.rightPanelOpen == rightPanelOpen)&&(identical(other.defaultEnvironment, defaultEnvironment) || other.defaultEnvironment == defaultEnvironment)&&(identical(other.defaultCaptureEnvironment, defaultCaptureEnvironment) || other.defaultCaptureEnvironment == defaultCaptureEnvironment)&&(identical(other.weekStart, weekStart) || other.weekStart == weekStart)&&(identical(other.use24h, use24h) || other.use24h == use24h)&&(identical(other.dayFirst, dayFirst) || other.dayFirst == dayFirst)&&(identical(other.notificationsEnabled, notificationsEnabled) || other.notificationsEnabled == notificationsEnabled)&&(identical(other.notificationSound, notificationSound) || other.notificationSound == notificationSound)&&(identical(other.defaultEventReminder, defaultEventReminder) || other.defaultEventReminder == defaultEventReminder)&&const DeepCollectionEquality().equals(other.categoryColors, _categoryColors)&&(identical(other.currency, currency) || other.currency == currency)&&(identical(other.pomodoroMinutes, pomodoroMinutes) || other.pomodoroMinutes == pomodoroMinutes)&&(identical(other.workdayStartMinutes, workdayStartMinutes) || other.workdayStartMinutes == workdayStartMinutes)&&(identical(other.workdayEndMinutes, workdayEndMinutes) || other.workdayEndMinutes == workdayEndMinutes)&&(identical(other.aiEnabled, aiEnabled) || other.aiEnabled == aiEnabled)&&(identical(other.aiModelId, aiModelId) || other.aiModelId == aiModelId)&&(identical(other.aiWarnAtCents, aiWarnAtCents) || other.aiWarnAtCents == aiWarnAtCents)&&(identical(other.aiStopAtCents, aiStopAtCents) || other.aiStopAtCents == aiStopAtCents)&&(identical(other.aiMaxOutputTokens, aiMaxOutputTokens) || other.aiMaxOutputTokens == aiMaxOutputTokens)&&(identical(other.aiTimeoutSeconds, aiTimeoutSeconds) || other.aiTimeoutSeconds == aiTimeoutSeconds)&&const DeepCollectionEquality().equals(other.aiPriceOverrides, _aiPriceOverrides)&&(identical(other.aiConsentAt, aiConsentAt) || other.aiConsentAt == aiConsentAt)&&(identical(other.aiBillingStoppedAt, aiBillingStoppedAt) || other.aiBillingStoppedAt == aiBillingStoppedAt)&&(identical(other.launchAtStartup, launchAtStartup) || other.launchAtStartup == launchAtStartup)&&(identical(other.startMinimized, startMinimized) || other.startMinimized == startMinimized)&&(identical(other.minimizeToTray, minimizeToTray) || other.minimizeToTray == minimizeToTray)&&(identical(other.globalHotkeyEnabled, globalHotkeyEnabled) || other.globalHotkeyEnabled == globalHotkeyEnabled)&&(identical(other.autoBackup, autoBackup) || other.autoBackup == autoBackup)&&(identical(other.backupEveryDays, backupEveryDays) || other.backupEveryDays == backupEveryDays)&&(identical(other.backupsToKeep, backupsToKeep) || other.backupsToKeep == backupsToKeep)&&(identical(other.lastBackupAt, lastBackupAt) || other.lastBackupAt == lastBackupAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hashAll([runtimeType,userName,themeMode,accentColor,glassIntensity,blurIntensity,reduceMotion,sidebarCollapsed,rightPanelOpen,defaultEnvironment,defaultCaptureEnvironment,weekStart,use24h,dayFirst,notificationsEnabled,notificationSound,defaultEventReminder,const DeepCollectionEquality().hash(_categoryColors),currency,pomodoroMinutes,workdayStartMinutes,workdayEndMinutes,aiEnabled,aiModelId,aiWarnAtCents,aiStopAtCents,aiMaxOutputTokens,aiTimeoutSeconds,const DeepCollectionEquality().hash(_aiPriceOverrides),aiConsentAt,aiBillingStoppedAt,launchAtStartup,startMinimized,minimizeToTray,globalHotkeyEnabled,autoBackup,backupEveryDays,backupsToKeep,lastBackupAt]);
}

@override
String toString() {
    return 'AppSettings(userName: $userName, themeMode: $themeMode, accentColor: $accentColor, glassIntensity: $glassIntensity, blurIntensity: $blurIntensity, reduceMotion: $reduceMotion, sidebarCollapsed: $sidebarCollapsed, rightPanelOpen: $rightPanelOpen, defaultEnvironment: $defaultEnvironment, defaultCaptureEnvironment: $defaultCaptureEnvironment, weekStart: $weekStart, use24h: $use24h, dayFirst: $dayFirst, notificationsEnabled: $notificationsEnabled, notificationSound: $notificationSound, defaultEventReminder: $defaultEventReminder, categoryColors: $categoryColors, currency: $currency, pomodoroMinutes: $pomodoroMinutes, workdayStartMinutes: $workdayStartMinutes, workdayEndMinutes: $workdayEndMinutes, aiEnabled: $aiEnabled, aiModelId: $aiModelId, aiWarnAtCents: $aiWarnAtCents, aiStopAtCents: $aiStopAtCents, aiMaxOutputTokens: $aiMaxOutputTokens, aiTimeoutSeconds: $aiTimeoutSeconds, aiPriceOverrides: $aiPriceOverrides, aiConsentAt: $aiConsentAt, aiBillingStoppedAt: $aiBillingStoppedAt, launchAtStartup: $launchAtStartup, startMinimized: $startMinimized, minimizeToTray: $minimizeToTray, globalHotkeyEnabled: $globalHotkeyEnabled, autoBackup: $autoBackup, backupEveryDays: $backupEveryDays, backupsToKeep: $backupsToKeep, lastBackupAt: $lastBackupAt)';
}


}

/// @nodoc
abstract mixin class _$AppSettingsCopyWith<$Res> implements $AppSettingsCopyWith<$Res> {
  factory _$AppSettingsCopyWith(_AppSettings value, $Res Function(_AppSettings) _then) = __$AppSettingsCopyWithImpl;
@override @useResult
$Res call({
 String userName, AppThemeMode themeMode, int accentColor, double glassIntensity, double blurIntensity, bool reduceMotion, bool sidebarCollapsed, bool rightPanelOpen, EnvironmentFilter defaultEnvironment, LifeEnvironment defaultCaptureEnvironment, int weekStart, bool use24h, bool dayFirst, bool notificationsEnabled, bool notificationSound, int? defaultEventReminder, Map<String, int> categoryColors, String currency,@JsonKey(fromJson: pomodoroMinutesFromJson) int pomodoroMinutes,@JsonKey(fromJson: workdayMinuteFromJson) int workdayStartMinutes,@JsonKey(fromJson: workdayMinuteFromJson) int workdayEndMinutes, bool aiEnabled,@JsonKey(fromJson: aiModelIdFromJson) String? aiModelId,@JsonKey(fromJson: aiWarnAtCentsFromJson) int aiWarnAtCents,@JsonKey(fromJson: aiStopAtCentsFromJson) int aiStopAtCents,@JsonKey(fromJson: aiMaxOutputTokensFromJson) int aiMaxOutputTokens,@JsonKey(fromJson: aiTimeoutSecondsFromJson) int aiTimeoutSeconds,@JsonKey(fromJson: aiPriceOverridesFromJson, toJson: aiPriceOverridesToJson) Map<String, ModelPrices> aiPriceOverrides, DateTime? aiConsentAt, DateTime? aiBillingStoppedAt, bool launchAtStartup, bool startMinimized, bool minimizeToTray, bool globalHotkeyEnabled, bool autoBackup, int backupEveryDays, int backupsToKeep, DateTime? lastBackupAt
});




}
/// @nodoc
class __$AppSettingsCopyWithImpl<$Res>
    implements _$AppSettingsCopyWith<$Res> {
  __$AppSettingsCopyWithImpl(this._self, this._then);

  final _AppSettings _self;
  final $Res Function(_AppSettings) _then;

/// Create a copy of AppSettings
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? userName = null,Object? themeMode = null,Object? accentColor = null,Object? glassIntensity = null,Object? blurIntensity = null,Object? reduceMotion = null,Object? sidebarCollapsed = null,Object? rightPanelOpen = null,Object? defaultEnvironment = null,Object? defaultCaptureEnvironment = null,Object? weekStart = null,Object? use24h = null,Object? dayFirst = null,Object? notificationsEnabled = null,Object? notificationSound = null,Object? defaultEventReminder = freezed,Object? categoryColors = null,Object? currency = null,Object? pomodoroMinutes = null,Object? workdayStartMinutes = null,Object? workdayEndMinutes = null,Object? aiEnabled = null,Object? aiModelId = freezed,Object? aiWarnAtCents = null,Object? aiStopAtCents = null,Object? aiMaxOutputTokens = null,Object? aiTimeoutSeconds = null,Object? aiPriceOverrides = null,Object? aiConsentAt = freezed,Object? aiBillingStoppedAt = freezed,Object? launchAtStartup = null,Object? startMinimized = null,Object? minimizeToTray = null,Object? globalHotkeyEnabled = null,Object? autoBackup = null,Object? backupEveryDays = null,Object? backupsToKeep = null,Object? lastBackupAt = freezed,}) {
  return _then(_AppSettings(
userName: null == userName ? _self.userName : userName // ignore: cast_nullable_to_non_nullable
as String,themeMode: null == themeMode ? _self.themeMode : themeMode // ignore: cast_nullable_to_non_nullable
as AppThemeMode,accentColor: null == accentColor ? _self.accentColor : accentColor // ignore: cast_nullable_to_non_nullable
as int,glassIntensity: null == glassIntensity ? _self.glassIntensity : glassIntensity // ignore: cast_nullable_to_non_nullable
as double,blurIntensity: null == blurIntensity ? _self.blurIntensity : blurIntensity // ignore: cast_nullable_to_non_nullable
as double,reduceMotion: null == reduceMotion ? _self.reduceMotion : reduceMotion // ignore: cast_nullable_to_non_nullable
as bool,sidebarCollapsed: null == sidebarCollapsed ? _self.sidebarCollapsed : sidebarCollapsed // ignore: cast_nullable_to_non_nullable
as bool,rightPanelOpen: null == rightPanelOpen ? _self.rightPanelOpen : rightPanelOpen // ignore: cast_nullable_to_non_nullable
as bool,defaultEnvironment: null == defaultEnvironment ? _self.defaultEnvironment : defaultEnvironment // ignore: cast_nullable_to_non_nullable
as EnvironmentFilter,defaultCaptureEnvironment: null == defaultCaptureEnvironment ? _self.defaultCaptureEnvironment : defaultCaptureEnvironment // ignore: cast_nullable_to_non_nullable
as LifeEnvironment,weekStart: null == weekStart ? _self.weekStart : weekStart // ignore: cast_nullable_to_non_nullable
as int,use24h: null == use24h ? _self.use24h : use24h // ignore: cast_nullable_to_non_nullable
as bool,dayFirst: null == dayFirst ? _self.dayFirst : dayFirst // ignore: cast_nullable_to_non_nullable
as bool,notificationsEnabled: null == notificationsEnabled ? _self.notificationsEnabled : notificationsEnabled // ignore: cast_nullable_to_non_nullable
as bool,notificationSound: null == notificationSound ? _self.notificationSound : notificationSound // ignore: cast_nullable_to_non_nullable
as bool,defaultEventReminder: freezed == defaultEventReminder ? _self.defaultEventReminder : defaultEventReminder // ignore: cast_nullable_to_non_nullable
as int?,categoryColors: null == categoryColors ? _self._categoryColors : categoryColors // ignore: cast_nullable_to_non_nullable
as Map<String, int>,currency: null == currency ? _self.currency : currency // ignore: cast_nullable_to_non_nullable
as String,pomodoroMinutes: null == pomodoroMinutes ? _self.pomodoroMinutes : pomodoroMinutes // ignore: cast_nullable_to_non_nullable
as int,workdayStartMinutes: null == workdayStartMinutes ? _self.workdayStartMinutes : workdayStartMinutes // ignore: cast_nullable_to_non_nullable
as int,workdayEndMinutes: null == workdayEndMinutes ? _self.workdayEndMinutes : workdayEndMinutes // ignore: cast_nullable_to_non_nullable
as int,aiEnabled: null == aiEnabled ? _self.aiEnabled : aiEnabled // ignore: cast_nullable_to_non_nullable
as bool,aiModelId: freezed == aiModelId ? _self.aiModelId : aiModelId // ignore: cast_nullable_to_non_nullable
as String?,aiWarnAtCents: null == aiWarnAtCents ? _self.aiWarnAtCents : aiWarnAtCents // ignore: cast_nullable_to_non_nullable
as int,aiStopAtCents: null == aiStopAtCents ? _self.aiStopAtCents : aiStopAtCents // ignore: cast_nullable_to_non_nullable
as int,aiMaxOutputTokens: null == aiMaxOutputTokens ? _self.aiMaxOutputTokens : aiMaxOutputTokens // ignore: cast_nullable_to_non_nullable
as int,aiTimeoutSeconds: null == aiTimeoutSeconds ? _self.aiTimeoutSeconds : aiTimeoutSeconds // ignore: cast_nullable_to_non_nullable
as int,aiPriceOverrides: null == aiPriceOverrides ? _self._aiPriceOverrides : aiPriceOverrides // ignore: cast_nullable_to_non_nullable
as Map<String, ModelPrices>,aiConsentAt: freezed == aiConsentAt ? _self.aiConsentAt : aiConsentAt // ignore: cast_nullable_to_non_nullable
as DateTime?,aiBillingStoppedAt: freezed == aiBillingStoppedAt ? _self.aiBillingStoppedAt : aiBillingStoppedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,launchAtStartup: null == launchAtStartup ? _self.launchAtStartup : launchAtStartup // ignore: cast_nullable_to_non_nullable
as bool,startMinimized: null == startMinimized ? _self.startMinimized : startMinimized // ignore: cast_nullable_to_non_nullable
as bool,minimizeToTray: null == minimizeToTray ? _self.minimizeToTray : minimizeToTray // ignore: cast_nullable_to_non_nullable
as bool,globalHotkeyEnabled: null == globalHotkeyEnabled ? _self.globalHotkeyEnabled : globalHotkeyEnabled // ignore: cast_nullable_to_non_nullable
as bool,autoBackup: null == autoBackup ? _self.autoBackup : autoBackup // ignore: cast_nullable_to_non_nullable
as bool,backupEveryDays: null == backupEveryDays ? _self.backupEveryDays : backupEveryDays // ignore: cast_nullable_to_non_nullable
as int,backupsToKeep: null == backupsToKeep ? _self.backupsToKeep : backupsToKeep // ignore: cast_nullable_to_non_nullable
as int,lastBackupAt: freezed == lastBackupAt ? _self.lastBackupAt : lastBackupAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}


}

// dart format on
