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

  /// Completed or dismissed recently.
  done('Done');

  const ReminderGroup(this.label);
  final String label;
}

/// When [r] will next go off: its snooze, else its time.
DateTime nextFireOf(Reminder r) => (r.snoozedUntil ?? r.remindAt).toLocal();

/// Which group [r] belongs in at [now], or null when it's not shown (done
/// more than [keepDone] ago). Pure.
ReminderGroup? groupOf(
  Reminder r,
  DateTime now, {
  Duration keepDone = const Duration(days: 30),
}) {
  if (r.deletedAt != null) return null;
  if (r.status != ReminderStatus.active) {
    return now.difference(r.updatedAt.toLocal()) <= keepDone
        ? ReminderGroup.done
        : null;
  }
  final snooze = r.snoozedUntil?.toLocal();
  if (snooze != null && snooze.isAfter(now)) return ReminderGroup.snoozed;
  final at = r.remindAt.toLocal();
  // A one-off that went off (or whose time passed) and is still active is
  // waiting to be dealt with. A repeating one moves on by itself.
  if (r.recurrence == null && !at.isAfter(now)) return ReminderGroup.attention;
  if (snooze != null && !snooze.isAfter(now)) return ReminderGroup.attention;
  return at.isSameDay(now) ? ReminderGroup.today : ReminderGroup.upcoming;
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
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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

/// Every reminder (not deleted) in the current Work/Personal view.
final remindersProvider = StreamProvider.autoDispose<List<Reminder>>(
  (ref) => ref
      .watch(reminderRepositoryProvider)
      .watchAll(environment: ref.watch(environmentFilterProvider).environment),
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
