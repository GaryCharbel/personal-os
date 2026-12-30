import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import 'overview.dart';

/// One piece of a briefing sentence: plain words, or a quoted [title]
/// (an event, reminder or task title, quotes included) that the card
/// shows in bold. Carried apart so a title holding quote marks of its own
/// is still bolded whole.
typedef BriefingPart = ({String text, bool title});

/// One sentence of the briefing, in pieces.
typedef BriefingLine = List<BriefingPart>;

/// The local startup briefing: a [greeting] ("Good evening, Alex.") and
/// a few short sentences about today ([parts], read as text through
/// `lines`), built on this computer from today's numbers. Nothing is sent
/// anywhere.
typedef DailyBriefing = ({String greeting, List<BriefingLine> parts});

/// The briefing as text.
extension DailyBriefingText on DailyBriefing {
  /// Each sentence as plain text.
  List<String> get lines => [
    for (final line in parts) line.map((p) => p.text).join(),
  ];

  /// The whole briefing as one passage, as it would be read out.
  String get spoken => [greeting, ...lines].join(' ');
}

/// The greeting with the owner's first name ("Good morning, Alex."), or
/// without a name when it is blank or still the default ("You"). Pure.
String greetingWithName(DateTime now, String userName) {
  final first = userName.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty || first == 'You'
      ? '${greetingFor(now)}.'
      : '${greetingFor(now)}, $first.';
}

/// Builds the briefing at [now] from today's [stats], today's [events]
/// (occurrences overlapping today), the [nextReminder] that will notify
/// and today's [topTask] (the first priority task), all already in the
/// current Work/Personal view. Times are written by [timeOf]. In order:
/// tasks, events, the next reminder today, the top priority; a day with
/// nothing in it gets one line. Pure.
DailyBriefing briefingFor({
  required DateTime now,
  required String userName,
  required TodayStats stats,
  List<EventOccurrence> events = const [],
  ({String title, DateTime at})? nextReminder,
  Task? topTask,
  required String Function(DateTime) timeOf,
}) {
  final lines = <BriefingLine>[];

  // Events still to come today or on now, soonest first; all-day ones
  // apart. Tomorrow is the next calendar day, not 24 hours on.
  final tomorrow = now.startOfDay.addDays(1);
  final timed = [
    for (final o in events)
      if (!o.event.allDay && o.end.isAfter(now) && o.start.isBefore(tomorrow))
        o,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final allDay = [
    for (final o in events)
      if (o.event.allDay) o,
  ];
  final reminder =
      nextReminder != null &&
          nextReminder.at.isSameDay(now) &&
          !nextReminder.at.isBefore(now)
      ? nextReminder
      : null;

  final nothingToDo = stats.remaining == 0 && stats.overdue == 0;
  if (nothingToDo &&
      stats.completed == 0 &&
      timed.isEmpty &&
      allDay.isEmpty &&
      reminder == null) {
    return (
      greeting: greetingWithName(now, userName),
      parts: [
        [_plain('Nothing is due today and your calendar is clear.')],
      ],
    );
  }

  lines.add([
    _plain(switch ((stats.remaining, stats.overdue)) {
      (0, 0) when stats.completed > 0 => 'Everything due today is done.',
      (0, 0) => 'Nothing is due today.',
      (final r, 0) => 'You have ${_count(r, 'task')} left today.',
      (0, final o) => 'You have ${_count(o, 'overdue task')}.',
      (final r, final o) =>
        'You have ${_count(r, 'task')} left today and $o '
            'overdue.',
    }),
  ]);

  if (timed.isNotEmpty) {
    final next = timed.first;
    final title = _title(next.event.title);
    final onNow = !next.start.isAfter(now);
    // The end only when it is today ("until 2:00 PM", not tomorrow's).
    final until = next.end.isSameDay(now) ? timeOf(next.end) : null;
    if (timed.length == 1) {
      lines.add(
        onNow
            ? [
                _plain('On now: '),
                title,
                _plain('${until == null ? '' : ', until $until'}.'),
              ]
            : [
                _plain('1 event left today: '),
                title,
                _plain(' at ${timeOf(next.start)}.'),
              ],
      );
    } else {
      final when = onNow
          ? ', on now${until == null ? '' : ' until $until'}'
          : ' at ${timeOf(next.start)}';
      lines.add([
        _plain('${_count(timed.length, 'event')} left today, starting with '),
        title,
        _plain('$when.'),
      ]);
    }
  }

  if (allDay.length == 1) {
    lines.add([
      _plain('All day: '),
      _title(allDay.single.event.title),
      _plain('.'),
    ]);
  } else if (allDay.length > 1) {
    lines.add([_plain('${_count(allDay.length, 'all-day event')} today.')]);
  }

  if (reminder != null) {
    lines.add([
      _plain('Next reminder: '),
      _title(reminder.title),
      _plain(' at ${timeOf(reminder.at)}.'),
    ]);
  }

  if (topTask != null && topTask.priority != Priority.none) {
    lines.add([
      _plain('Your top priority is '),
      _title(topTask.title),
      _plain('.'),
    ]);
  }

  return (greeting: greetingWithName(now, userName), parts: lines);
}

/// Today's event occurrences (overlapping today) in the current
/// Work/Personal view.
final todayEventsProvider = StreamProvider<List<EventOccurrence>>((ref) {
  final today = ref.watch(todayProvider);
  return ref
      .watch(eventRepositoryProvider)
      .watchRange(
        today,
        today.addDays(1),
        environment: ref.watch(environmentFilterProvider).environment,
      );
});

/// The briefing for now, from local data only: today's numbers, events,
/// next reminder and top priority task in the current Work/Personal view,
/// the owner's name from Settings › General and the app clock.
final todayBriefingProvider =
    NotifierProvider<_TodayBriefing, AsyncValue<DailyBriefing>>(
      _TodayBriefing.new,
    );

/// Builds the briefing only once every source has settled for the current
/// view: a source that is reloading still holds its previous value, which
/// just after switching All to Work would be the other view's events or
/// reminder. Meanwhile the last briefing stays up if it was built for this
/// same view and day (a minute tick), and a spinner shows otherwise.
class _TodayBriefing extends Notifier<AsyncValue<DailyBriefing>> {
  /// The last briefing built, with the view and day it was built for.
  ({EnvironmentFilter view, DateTime day, DailyBriefing briefing})? _last;

  @override
  AsyncValue<DailyBriefing> build() {
    final view = ref.watch(environmentFilterProvider);
    final day = ref.watch(todayProvider);
    final stats = ref.watch(todayStatsProvider);
    final events = ref.watch(todayEventsProvider);
    final reminder = ref.watch(nextReminderProvider);
    final priority = ref.watch(priorityTasksProvider);
    final sources = <AsyncValue<Object?>>[stats, events, reminder, priority];
    for (final a in sources) {
      if (a.hasError) return AsyncError(a.error!, a.stackTrace!);
    }
    if (sources.any((a) => a.isLoading || !a.hasValue)) {
      final last = _last;
      return last != null && last.view == view && last.day == day
          ? AsyncData(last.briefing)
          : const AsyncLoading();
    }
    final formats = ref.watch(dateFormatsProvider);
    final briefing = briefingFor(
      now: ref.watch(nowProvider),
      userName: ref.watch(settingsProvider.select((s) => s.userName)),
      stats: stats.requireValue,
      events: events.requireValue,
      nextReminder: reminder.value,
      topTask: priority.requireValue.firstOrNull,
      timeOf: formats.time,
    );
    _last = (view: view, day: day, briefing: briefing);
    return AsyncData(briefing);
  }
}

/// Retries every source of the briefing (after an error): today's numbers
/// with their finished-today count, events, the next reminder and today's
/// tasks.
void retryTodayBriefing(WidgetRef ref) {
  retryTodayStats(ref);
  ref.invalidate(todayEventsProvider);
  ref.invalidate(nextReminderProvider);
  retryTodaySchedule(ref);
}

/// "1 task", "3 tasks".
String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// The longest title the briefing quotes whole; a longer one is cut at a
/// word with "…" (a title can be 300 characters).
const briefingTitleLimit = 60;

BriefingPart _plain(String text) => (text: text, title: false);

/// [title] in typographic quotes, shortened past [briefingTitleLimit].
BriefingPart _title(String title) {
  var t = title.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.length > briefingTitleLimit) {
    final cut = t.substring(0, briefingTitleLimit);
    final space = cut.lastIndexOf(' ');
    t = '${(space > briefingTitleLimit ~/ 2 ? cut.substring(0, space) : cut).trimRight()}…';
  }
  return (text: '“$t”', title: true);
}
