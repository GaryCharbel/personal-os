// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'parsed_capture.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ParsedCapture {

 String get raw; String get title; CaptureKind get kind;/// Local calendar day, time component zeroed.
 DateTime? get date;/// Minutes after midnight, local time.
 int? get minuteOfDay; LifeEnvironment? get environment; Priority? get priority; RecurrenceRule? get recurrence; int? get durationMinutes; String? get projectId; List<String> get tags;/// Human readable fragments that were recognised ("tomorrow", "3 PM").
 List<String> get recognised;/// True when the text was only details ("tomorrow 3pm #x") and nothing
/// was left for a title; [title] then falls back to the whole text.
 bool get untitled;
/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ParsedCaptureCopyWith<ParsedCapture> get copyWith => _$ParsedCaptureCopyWithImpl<ParsedCapture>(this as ParsedCapture, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ParsedCapture;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ParsedCapture&&(identical(other.raw, _this.raw) || other.raw == _this.raw)&&(identical(other.title, _this.title) || other.title == _this.title)&&(identical(other.kind, _this.kind) || other.kind == _this.kind)&&(identical(other.date, _this.date) || other.date == _this.date)&&(identical(other.minuteOfDay, _this.minuteOfDay) || other.minuteOfDay == _this.minuteOfDay)&&(identical(other.environment, _this.environment) || other.environment == _this.environment)&&(identical(other.priority, _this.priority) || other.priority == _this.priority)&&(identical(other.recurrence, _this.recurrence) || other.recurrence == _this.recurrence)&&(identical(other.durationMinutes, _this.durationMinutes) || other.durationMinutes == _this.durationMinutes)&&(identical(other.projectId, _this.projectId) || other.projectId == _this.projectId)&&const DeepCollectionEquality().equals(other.tags, _this.tags)&&const DeepCollectionEquality().equals(other.recognised, _this.recognised)&&(identical(other.untitled, _this.untitled) || other.untitled == _this.untitled));
}


@override
int get hashCode {
  final _this = this as ParsedCapture;
  return Object.hash(runtimeType,_this.raw,_this.title,_this.kind,_this.date,_this.minuteOfDay,_this.environment,_this.priority,_this.recurrence,_this.durationMinutes,_this.projectId,const DeepCollectionEquality().hash(_this.tags),const DeepCollectionEquality().hash(_this.recognised),_this.untitled);
}

@override
String toString() {
  final _this = this as ParsedCapture;
  return 'ParsedCapture(raw: ${_this.raw}, title: ${_this.title}, kind: ${_this.kind}, date: ${_this.date}, minuteOfDay: ${_this.minuteOfDay}, environment: ${_this.environment}, priority: ${_this.priority}, recurrence: ${_this.recurrence}, durationMinutes: ${_this.durationMinutes}, projectId: ${_this.projectId}, tags: ${_this.tags}, recognised: ${_this.recognised}, untitled: ${_this.untitled})';
}


}

/// @nodoc
abstract mixin class $ParsedCaptureCopyWith<$Res>  {
  factory $ParsedCaptureCopyWith(ParsedCapture value, $Res Function(ParsedCapture) _then) = _$ParsedCaptureCopyWithImpl;
@useResult
$Res call({
 String raw, String title, CaptureKind kind, DateTime? date, int? minuteOfDay, LifeEnvironment? environment, Priority? priority, RecurrenceRule? recurrence, int? durationMinutes, String? projectId, List<String> tags, List<String> recognised, bool untitled
});


$RecurrenceRuleCopyWith<$Res>? get recurrence;

}
/// @nodoc
class _$ParsedCaptureCopyWithImpl<$Res>
    implements $ParsedCaptureCopyWith<$Res> {
  _$ParsedCaptureCopyWithImpl(this._self, this._then);

  final ParsedCapture _self;
  final $Res Function(ParsedCapture) _then;

/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? raw = null,Object? title = null,Object? kind = null,Object? date = freezed,Object? minuteOfDay = freezed,Object? environment = freezed,Object? priority = freezed,Object? recurrence = freezed,Object? durationMinutes = freezed,Object? projectId = freezed,Object? tags = null,Object? recognised = null,Object? untitled = null,}) {
  return _then(ParsedCapture(
raw: null == raw ? _self.raw : raw // ignore: cast_nullable_to_non_nullable
as String,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as CaptureKind,date: freezed == date ? _self.date : date // ignore: cast_nullable_to_non_nullable
as DateTime?,minuteOfDay: freezed == minuteOfDay ? _self.minuteOfDay : minuteOfDay // ignore: cast_nullable_to_non_nullable
as int?,environment: freezed == environment ? _self.environment : environment // ignore: cast_nullable_to_non_nullable
as LifeEnvironment?,priority: freezed == priority ? _self.priority : priority // ignore: cast_nullable_to_non_nullable
as Priority?,recurrence: freezed == recurrence ? _self.recurrence : recurrence // ignore: cast_nullable_to_non_nullable
as RecurrenceRule?,durationMinutes: freezed == durationMinutes ? _self.durationMinutes : durationMinutes // ignore: cast_nullable_to_non_nullable
as int?,projectId: freezed == projectId ? _self.projectId : projectId // ignore: cast_nullable_to_non_nullable
as String?,tags: null == tags ? _self.tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,recognised: null == recognised ? _self.recognised : recognised // ignore: cast_nullable_to_non_nullable
as List<String>,untitled: null == untitled ? _self.untitled : untitled // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}
/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$RecurrenceRuleCopyWith<$Res>? get recurrence {
    if (_self.recurrence == null) {
    return null;
  }

  return $RecurrenceRuleCopyWith<$Res>(_self.recurrence!, (value) {
    return _then(_self.copyWith(recurrence: value));
  });
}
}


/// Adds pattern-matching-related methods to [ParsedCapture].
extension ParsedCapturePatterns on ParsedCapture {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ParsedCapture value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ParsedCapture() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ParsedCapture value)  $default,){
final _that = this;
switch (_that) {
case _ParsedCapture():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ParsedCapture value)?  $default,){
final _that = this;
switch (_that) {
case _ParsedCapture() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String raw,  String title,  CaptureKind kind,  DateTime? date,  int? minuteOfDay,  LifeEnvironment? environment,  Priority? priority,  RecurrenceRule? recurrence,  int? durationMinutes,  String? projectId,  List<String> tags,  List<String> recognised,  bool untitled)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ParsedCapture() when $default != null:
return $default(_that.raw,_that.title,_that.kind,_that.date,_that.minuteOfDay,_that.environment,_that.priority,_that.recurrence,_that.durationMinutes,_that.projectId,_that.tags,_that.recognised,_that.untitled);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String raw,  String title,  CaptureKind kind,  DateTime? date,  int? minuteOfDay,  LifeEnvironment? environment,  Priority? priority,  RecurrenceRule? recurrence,  int? durationMinutes,  String? projectId,  List<String> tags,  List<String> recognised,  bool untitled)  $default,) {final _that = this;
switch (_that) {
case _ParsedCapture():
return $default(_that.raw,_that.title,_that.kind,_that.date,_that.minuteOfDay,_that.environment,_that.priority,_that.recurrence,_that.durationMinutes,_that.projectId,_that.tags,_that.recognised,_that.untitled);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String raw,  String title,  CaptureKind kind,  DateTime? date,  int? minuteOfDay,  LifeEnvironment? environment,  Priority? priority,  RecurrenceRule? recurrence,  int? durationMinutes,  String? projectId,  List<String> tags,  List<String> recognised,  bool untitled)?  $default,) {final _that = this;
switch (_that) {
case _ParsedCapture() when $default != null:
return $default(_that.raw,_that.title,_that.kind,_that.date,_that.minuteOfDay,_that.environment,_that.priority,_that.recurrence,_that.durationMinutes,_that.projectId,_that.tags,_that.recognised,_that.untitled);case _:
  return null;

}
}

}

/// @nodoc


class _ParsedCapture extends ParsedCapture {
  const _ParsedCapture({required this.raw, required this.title, required this.kind, this.date, this.minuteOfDay, this.environment, this.priority, this.recurrence, this.durationMinutes, this.projectId,  List<String> tags = const <String>[],  List<String> recognised = const <String>[], this.untitled = false}): _tags = tags,_recognised = recognised,super._();
  

@override final  String raw;
@override final  String title;
@override final  CaptureKind kind;
/// Local calendar day, time component zeroed.
@override final  DateTime? date;
/// Minutes after midnight, local time.
@override final  int? minuteOfDay;
@override final  LifeEnvironment? environment;
@override final  Priority? priority;
@override final  RecurrenceRule? recurrence;
@override final  int? durationMinutes;
@override final  String? projectId;
 final  List<String> _tags;
@override@JsonKey() List<String> get tags {
  if (_tags is EqualUnmodifiableListView) return _tags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_tags);
}

/// Human readable fragments that were recognised ("tomorrow", "3 PM").
 final  List<String> _recognised;
/// Human readable fragments that were recognised ("tomorrow", "3 PM").
@override@JsonKey() List<String> get recognised {
  if (_recognised is EqualUnmodifiableListView) return _recognised;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_recognised);
}

/// True when the text was only details ("tomorrow 3pm #x") and nothing
/// was left for a title; [title] then falls back to the whole text.
@override@JsonKey() final  bool untitled;

/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ParsedCaptureCopyWith<_ParsedCapture> get copyWith => __$ParsedCaptureCopyWithImpl<_ParsedCapture>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ParsedCapture&&(identical(other.raw, raw) || other.raw == raw)&&(identical(other.title, title) || other.title == title)&&(identical(other.kind, kind) || other.kind == kind)&&(identical(other.date, date) || other.date == date)&&(identical(other.minuteOfDay, minuteOfDay) || other.minuteOfDay == minuteOfDay)&&(identical(other.environment, environment) || other.environment == environment)&&(identical(other.priority, priority) || other.priority == priority)&&(identical(other.recurrence, recurrence) || other.recurrence == recurrence)&&(identical(other.durationMinutes, durationMinutes) || other.durationMinutes == durationMinutes)&&(identical(other.projectId, projectId) || other.projectId == projectId)&&const DeepCollectionEquality().equals(other.tags, _tags)&&const DeepCollectionEquality().equals(other.recognised, _recognised)&&(identical(other.untitled, untitled) || other.untitled == untitled));
}


@override
int get hashCode {
    return Object.hash(runtimeType,raw,title,kind,date,minuteOfDay,environment,priority,recurrence,durationMinutes,projectId,const DeepCollectionEquality().hash(_tags),const DeepCollectionEquality().hash(_recognised),untitled);
}

@override
String toString() {
    return 'ParsedCapture(raw: $raw, title: $title, kind: $kind, date: $date, minuteOfDay: $minuteOfDay, environment: $environment, priority: $priority, recurrence: $recurrence, durationMinutes: $durationMinutes, projectId: $projectId, tags: $tags, recognised: $recognised, untitled: $untitled)';
}


}

/// @nodoc
abstract mixin class _$ParsedCaptureCopyWith<$Res> implements $ParsedCaptureCopyWith<$Res> {
  factory _$ParsedCaptureCopyWith(_ParsedCapture value, $Res Function(_ParsedCapture) _then) = __$ParsedCaptureCopyWithImpl;
@override @useResult
$Res call({
 String raw, String title, CaptureKind kind, DateTime? date, int? minuteOfDay, LifeEnvironment? environment, Priority? priority, RecurrenceRule? recurrence, int? durationMinutes, String? projectId, List<String> tags, List<String> recognised, bool untitled
});


@override $RecurrenceRuleCopyWith<$Res>? get recurrence;

}
/// @nodoc
class __$ParsedCaptureCopyWithImpl<$Res>
    implements _$ParsedCaptureCopyWith<$Res> {
  __$ParsedCaptureCopyWithImpl(this._self, this._then);

  final _ParsedCapture _self;
  final $Res Function(_ParsedCapture) _then;

/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? raw = null,Object? title = null,Object? kind = null,Object? date = freezed,Object? minuteOfDay = freezed,Object? environment = freezed,Object? priority = freezed,Object? recurrence = freezed,Object? durationMinutes = freezed,Object? projectId = freezed,Object? tags = null,Object? recognised = null,Object? untitled = null,}) {
  return _then(_ParsedCapture(
raw: null == raw ? _self.raw : raw // ignore: cast_nullable_to_non_nullable
as String,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as CaptureKind,date: freezed == date ? _self.date : date // ignore: cast_nullable_to_non_nullable
as DateTime?,minuteOfDay: freezed == minuteOfDay ? _self.minuteOfDay : minuteOfDay // ignore: cast_nullable_to_non_nullable
as int?,environment: freezed == environment ? _self.environment : environment // ignore: cast_nullable_to_non_nullable
as LifeEnvironment?,priority: freezed == priority ? _self.priority : priority // ignore: cast_nullable_to_non_nullable
as Priority?,recurrence: freezed == recurrence ? _self.recurrence : recurrence // ignore: cast_nullable_to_non_nullable
as RecurrenceRule?,durationMinutes: freezed == durationMinutes ? _self.durationMinutes : durationMinutes // ignore: cast_nullable_to_non_nullable
as int?,projectId: freezed == projectId ? _self.projectId : projectId // ignore: cast_nullable_to_non_nullable
as String?,tags: null == tags ? _self._tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,recognised: null == recognised ? _self._recognised : recognised // ignore: cast_nullable_to_non_nullable
as List<String>,untitled: null == untitled ? _self.untitled : untitled // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

/// Create a copy of ParsedCapture
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$RecurrenceRuleCopyWith<$Res>? get recurrence {
    if (_self.recurrence == null) {
    return null;
  }

  return $RecurrenceRuleCopyWith<$Res>(_self.recurrence!, (value) {
    return _then(_self.copyWith(recurrence: value));
  });
}
}

// dart format on
