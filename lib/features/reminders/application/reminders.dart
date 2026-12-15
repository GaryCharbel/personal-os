import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// Where a reminder sits on the Reminders page.
enum ReminderGroup {
  /// Went off (or its time passed) and hasn't been dealt with.
  attention('Needs attention'),
  snoozed('Snoozed'),
  today('Later today'),
  upcoming('Upcoming'),

  /// Completed or dismissed recently, or missed.
  done('Done');

  const ReminderGroup(this.label);
  final String label;
}

/// When [r] will next go off (or went off): its snooze, else its time.
DateTime nextFireOf(Reminder r) => (r.snoozedUntil ?? r.remindAt).toLocal();

/// How long a reminder that went off waits under Needs attention before
/// it's listed as missed.
const attentionFor = Duration(days: 7);

/// How long done, dismissed and missed reminders stay listed.
const keepDoneFor = Duration(days: 30);

/// Went off, was never dealt with, and is now too old to need attention:
/// listed with the done ones as "Missed".
bool isMissed(Reminder r, DateTime now) =>
    r.status == ReminderStatus.active && groupOf(r, now) == ReminderGroup.done;

/// When [r] was finished with, for the Done group: when it was completed
/// or dismissed, or (missed) when it went off.
DateTime doneAtOf(Reminder r) =>
    r.status == ReminderStatus.active ? nextFireOf(r) : r.updatedAt.toLocal();

/// Which group [r] belongs in at [now], or null when it's not shown
/// (finished with more than [keepDoneFor] ago). Pure.
ReminderGroup? groupOf(Reminder r, DateTime now) {
  if (r.deletedAt != null) return null;
  if (r.status != ReminderStatus.active) {
    return now.difference(doneAtOf(r)) <= keepDoneFor
        ? ReminderGroup.done
        : null;
  }
  final snooze = r.snoozedUntil?.toLocal();
  if (snooze != null && snooze.isAfter(now)) return ReminderGroup.snoozed;
  final fire = nextFireOf(r);
  if (fire.isAfter(now)) {
    return fire.isSameDay(now) ? ReminderGroup.today : ReminderGroup.upcoming;
  }
  // Its time has come. A repeating one normally moves on by itself; one
  // still here was missed (notifications off) and waits like a one-off.
  if (r.recurrence != null) return ReminderGroup.attention;
  final ago = now.difference(fire);
  if (ago <= attentionFor) return ReminderGroup.attention;
  return ago <= keepDoneFor ? ReminderGroup.done : null;
}

/// The page's groups in order, each sorted (attention and done: most
/// recent first; the rest: soonest first); empty groups left out. Pure.
List<({ReminderGroup group, List<Reminder> reminders})> reminderGroupsOf(
  List<Reminder> all,
  DateTime now,
) {
  final by = <ReminderGroup, List<Reminder>>{};
  for (final r in all) {
    final g = groupOf(r, now);
    if (g != null) by.putIfAbsent(g, () => []).add(r);
  }
  int soonest(Reminder a, Reminder b) {
    final c = nextFireOf(a).compareTo(nextFireOf(b));
    return c != 0 ? c : a.title.compareTo(b.title);
  }

  for (final MapEntry(key: g, value: list) in by.entries) {
    switch (g) {
      case ReminderGroup.attention:
        list.sort((a, b) => soonest(b, a));
      case ReminderGroup.done:
        list.sort((a, b) => doneAtOf(b).compareTo(doneAtOf(a)));
      default:
        list.sort(soonest);
    }
  }
  return [
    for (final g in ReminderGroup.values)
      if (by[g] case final list? when list.isNotEmpty)
        (group: g, reminders: list),
  ];
}

/// Every reminder to manage in the current Work/Personal view (not the
/// ones whose task is finished: those never go off).
final remindersProvider = StreamProvider.autoDispose<List<Reminder>>(
  (ref) => ref
      .watch(reminderRepositoryProvider)
      .watchManageable(
        environment: ref.watch(environmentFilterProvider).environment,
      ),
);

/// The Reminders page's groups, live (minute by minute, so reminders move
/// from Later today to Needs attention as their time comes).
final reminderGroupsProvider =
    Provider.autoDispose<
      AsyncValue<List<({ReminderGroup group, List<Reminder> reminders})>>
    >((ref) {
      final now = ref.watch(nowProvider);
      return ref
          .watch(remindersProvider)
          .whenData((list) => reminderGroupsOf(list, now));
    });
