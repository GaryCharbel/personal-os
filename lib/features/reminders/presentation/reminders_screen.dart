import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/reminder_repository.dart';
import '../../../domain/models/recurrence_rule.dart';
import '../../calendar/presentation/event_editor.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../application/reminder_actions.dart';
import '../application/reminders.dart';
import 'reminder_editor.dart';

/// Every reminder in one place: what needs attention, what's snoozed, what's
/// coming, and what was recently done. Follows the Work/Personal view.
class RemindersScreen extends ConsumerStatefulWidget {
  const RemindersScreen({super.key});

  @override
  ConsumerState<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends ConsumerState<RemindersScreen>
    with TaskDetailsHost {
  @override
  void initState() {
    super.initState();
    initTaskDetails();
    // Opened by a notification while on another page: its reminder is
    // waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) => _openRequested());
  }

  /// The latest notification request being handled: an earlier one still
  /// reading the database gives way to it.
  int _openToken = 0;

  /// Opens what the reminder a notification asked for is about: its task,
  /// or its event. A plain one is simply here on the page. (Opening it
  /// doesn't deal with it: it stays under Needs attention until it's done,
  /// snoozed or dismissed.)
  Future<void> _openRequested() async {
    if (!mounted) return;
    final id = ref.read(reminderOpenRequestsProvider.notifier).take();
    if (id == null || id.startsWith('info:')) return;
    final token = ++_openToken;
    final actions = ReminderActions.of(context);
    final r = await ref.read(reminderRepositoryProvider).getReminder(id);
    if (!mounted || token != _openToken) return;
    if (r == null || r.deletedAt != null) {
      actions.linkGone('reminder');
      return;
    }
    // Hidden by the Work/Personal view: show everything, so it's there.
    final shown = ref.read(environmentFilterProvider).environment;
    if (shown != null && shown != r.environment) {
      ref.read(environmentFilterProvider.notifier).set(EnvironmentFilter.all);
    }
    if (r.taskId != null) {
      ref.read(selectedTaskProvider.notifier).select(r.taskId);
    } else if (r.eventId != null) {
      final e = await ref.read(eventRepositoryProvider).getEvent(r.eventId!);
      if (!mounted || token != _openToken) return;
      if (e == null || e.deletedAt != null) {
        actions.linkGone('event');
        return;
      }
      // Something else is open on top (an editor being filled in, a dialog
      // included): don't put another dialog over it. The reminder is on
      // the page behind.
      if (!isTopRoute(context)) return;
      await showEventEditor(context, event: e);
    }
  }

  @override
  void dispose() {
    disposeTaskDetails();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    // (already on this page when the notification is opened)
    ref.listen(reminderOpenRequestsProvider, (_, _) => _openRequested());
    final groups = ref.watch(reminderGroupsProvider);
    void add() => showReminderEditor(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): add,
      },
      child: Focus(autofocus: true, child: _page(groups, add)),
    );
  }

  Widget _page(
    AsyncValue<List<({ReminderGroup group, List<Reminder> reminders})>> groups,
    VoidCallback add,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Reminders',
          info:
              'Every reminder, by what needs doing: ones that went off and '
              'are waiting for you, snoozed ones, what’s coming, and what '
              'you finished or missed in the last 30 days. Follows the '
              'Work/Personal view. An event’s reminder is removed in the '
              'event. Click one to change it. Add one with N, or from '
              'capture: “Remind me to call Sam tomorrow at 10”.',
          actions: [
            Tooltip(
              message: 'New reminder (N)',
              child: FilledButton.icon(
                key: const Key('reminders-new'),
                onPressed: add,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New reminder'),
              ),
            ),
          ],
        ),
        Expanded(
          child: groups.when(
            skipLoadingOnReload: true,
            loading: () => const LoadingState(),
            error: (e, _) => ErrorState(
              error: e,
              what: "Couldn't load your reminders.",
              onRetry: () => ref.invalidate(remindersProvider),
            ),
            data: (groups) => groups.isEmpty
                ? const EmptyState(
                    key: Key('reminders-empty'),
                    icon: Icons.notifications_none_rounded,
                    title: 'No reminders',
                    message:
                        'Add one with N, capture “Remind me to … at …”, or '
                        'add a reminder to a task or an event.',
                  )
                : ListView(
                    key: const Key('reminders-list'),
                    padding: const EdgeInsets.fromLTRB(
                      Insets.xxl,
                      0,
                      Insets.xxl,
                      Insets.xxl,
                    ),
                    children: [
                      for (final g in groups) ...[
                        _GroupCard(group: g.group, reminders: g.reminders),
                        const SizedBox(height: Insets.lg),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.reminders});

  final ReminderGroup group;
  final List<Reminder> reminders;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final attention = group == ReminderGroup.attention;
    return GlassCard(
      key: ValueKey('reminders-group-${group.name}'),
      accent: attention ? AppPalette.warning : null,
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.md,
        Insets.md,
        Insets.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                group.label,
                style: context.text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: attention
                      ? AppPalette.warningText(isDark: g.isDark)
                      : g.textPrimary,
                ),
              ),
              const SizedBox(width: Insets.sm),
              Pill(label: '${reminders.length}'),
            ],
          ),
          const SizedBox(height: Insets.xs),
          for (final r in reminders) _ReminderRow(reminder: r, group: group),
        ],
      ),
    );
  }
}

class _ReminderRow extends ConsumerWidget {
  const _ReminderRow({required this.reminder, required this.group});

  final Reminder reminder;
  final ReminderGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final r = reminder;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    ReminderActions actions() => ReminderActions.of(context);
    final active = r.status == ReminderStatus.active;
    // Went off long ago and was never dealt with: listed with the done ones.
    final missed = active && group == ReminderGroup.done;
    final faded = group == ReminderGroup.done;
    final rule = RecurrenceRule.decode(r.recurrence);
    final ofEvent = r.eventId != null;
    final next = nextFireOf(r);
    // "7:37 PM" today; "tomorrow 8:00 AM", "Friday 9:00 AM" otherwise.
    String at(DateTime d) {
      if (d.isSameDay(today)) return formats.time(d);
      final day = formats.relativeDay(d, now: today);
      final word = const {'Tomorrow', 'Yesterday'}.contains(day)
          ? day.toLowerCase()
          : day;
      return '$word ${formats.time(d)}';
    }

    final when = switch (group) {
      ReminderGroup.done when missed => 'Missed · went off ${at(next)}',
      ReminderGroup.done =>
        r.status == ReminderStatus.completed ? 'Done' : 'Dismissed',
      ReminderGroup.snoozed => 'Snoozed until ${at(next)}',
      ReminderGroup.attention =>
        next.isSameDay(today)
            ? 'Went off at ${at(next)}'
            : 'Went off ${at(next)}',
      ReminderGroup.today => formats.time(next),
      ReminderGroup.upcoming =>
        '${formats.relativeDay(next, now: today)} ${formats.time(next)}',
    };
    final icon = switch (r.type) {
      ReminderType.task => Icons.task_alt_rounded,
      ReminderType.event => Icons.event_rounded,
      _ when rule != null => Icons.repeat_rounded,
      _ => Icons.notifications_rounded,
    };
    final color = AppPalette.environment(r.environment);
    final details = [
      when,
      if (rule != null) rule.describe(),
      if (r.notes.isNotEmpty) r.notes,
    ].join(' · ');

    Future<void> openLinked() async {
      if (r.taskId != null) {
        ref.read(selectedTaskProvider.notifier).select(r.taskId);
      } else if (r.eventId != null) {
        final e = await ref.read(eventRepositoryProvider).getEvent(r.eventId!);
        if (!context.mounted) return;
        if (e == null || e.deletedAt != null) {
          actions().linkGone('event');
        } else {
          await showEventEditor(context, event: e);
        }
      }
    }

    final linked = r.taskId != null
        ? 'Open its task'
        : ofEvent
        ? 'Open its event'
        : null;
    // What "done" means here, said plainly.
    final doneTip = rule != null
        ? 'Stop repeating (it won’t go off again)'
        : ofEvent
        ? 'Stop this reminder (the event stays)'
        : r.taskId != null
        ? 'Mark this reminder done (its task stays open)'
        : 'Mark it done';
    // Snoozing only makes sense once it has gone off (or is snoozed
    // already): snoozing one that's still coming would make it go off
    // twice.
    final canSnooze =
        group == ReminderGroup.attention || group == ReminderGroup.snoozed;

    return Padding(
      key: ValueKey('reminder-${r.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(icon, size: 20, color: faded ? g.textSecondary : color),
          ),
          const SizedBox(width: Insets.md),
          Expanded(
            // Clicking it changes it (an event's reminder: in its event).
            child: Semantics(
              button: true,
              child: InkWell(
                key: ValueKey('reminder-edit-${r.id}'),
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: ofEvent
                    ? openLinked
                    : () => showReminderEditor(context, reminder: r),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: faded ? g.textSecondary : g.textPrimary,
                        decoration: r.status == ReminderStatus.completed
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    Tooltip(
                      message: details,
                      waitDuration: const Duration(milliseconds: 500),
                      child: Text(
                        details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium?.copyWith(
                          color: group == ReminderGroup.attention
                              ? AppPalette.warningText(isDark: g.isDark)
                              : g.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (linked != null)
            IconButton(
              key: ValueKey('reminder-open-${r.id}'),
              tooltip: linked,
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              onPressed: openLinked,
            ),
          if (canSnooze)
            PopupMenuButton<SnoozeOption>(
              key: ValueKey('reminder-snooze-${r.id}'),
              tooltip: 'Snooze',
              icon: const Icon(Icons.snooze_rounded, size: 20),
              onSelected: (o) => actions().snooze(r, o),
              itemBuilder: (_) => [
                for (final o in SnoozeOption.values)
                  PopupMenuItem(value: o, child: Text(o.label)),
              ],
            ),
          if (active && !missed && rule != null)
            IconButton(
              key: ValueKey('reminder-skip-${r.id}'),
              tooltip: 'Skip this time',
              icon: const Icon(Icons.skip_next_rounded, size: 20),
              onPressed: () => actions().skip(r),
            ),
          if (active && !missed && rule == null)
            IconButton(
              key: ValueKey('reminder-dismiss-${r.id}'),
              tooltip: 'Dismiss',
              icon: const Icon(Icons.notifications_off_outlined, size: 20),
              onPressed: () => actions().dismiss(r),
            ),
          if (active) ...[
            const SizedBox(width: Insets.xs),
            Tooltip(
              message: doneTip,
              child: FilledButton.tonal(
                key: ValueKey('reminder-done-${r.id}'),
                onPressed: () => actions().complete(r),
                child: Text(rule == null ? 'Done' : 'Stop'),
              ),
            ),
          ] else
            IconButton(
              key: ValueKey('reminder-restore-${r.id}'),
              tooltip: 'Bring it back',
              icon: const Icon(Icons.restore_rounded, size: 20),
              onPressed: () => actions().restore(r),
            ),
          // An event's reminder is removed in the event (deleting it here
          // would only last until the event puts it back). The slot stays,
          // so the buttons line up down the list.
          Visibility(
            visible: !ofEvent,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: IconButton(
              key: ValueKey('reminder-delete-${r.id}'),
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              onPressed: () => actions().delete(r),
            ),
          ),
        ],
      ),
    );
  }
}
