/// The rules of the working hours: the part of the day suggested time
/// blocks are laid into. Pure: no clock, no storage.
///
/// Hours are kept as minutes from midnight (540 is 09:00), wall-clock
/// times of whatever day they're used on.
library;

/// When the workday starts until another time is chosen: 09:00.
const defaultWorkdayStartMinutes = 9 * 60;

/// When the workday ends until another time is chosen: 18:00.
const defaultWorkdayEndMinutes = 18 * 60;

/// The last minute of the day a working-hours edge can be on (23:59).
const lastMinuteOfDay = 24 * 60 - 1;

/// Whether [minutes] is a time of day (00:00 to 23:59).
bool isMinuteOfDay(int minutes) => minutes >= 0 && minutes <= lastMinuteOfDay;

/// The working hours to use for a stored [start] and [end]: the pair as it
/// is only when BOTH are times of day and the end is after the start;
/// otherwise BOTH defaults, 09:00 to 18:00. A settings file edited by hand
/// can hold anything, and half of a pair can't be trusted on its own, so
/// one bad half never pairs with a default. The stored settings keep the
/// values as read (see workdayMinuteFromJson), so every reader of the pair
/// must go through this function.
({int start, int end}) workdayHours(int start, int end) =>
    isMinuteOfDay(start) && isMinuteOfDay(end) && end > start
    ? (start: start, end: end)
    : (start: defaultWorkdayStartMinutes, end: defaultWorkdayEndMinutes);

/// What is wrong with working hours from [start] to [end], said so the
/// user knows that nothing was saved and what to change, or null when they
/// can be saved.
String? workdayError(int start, int end) =>
    end > start ? null : 'Not saved: the workday must end after it starts.';
