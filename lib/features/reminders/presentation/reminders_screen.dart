import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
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
  }

  @override
  void dispose() {
    disposeTaskDetails();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    final groups = ref.watch(reminderGroupsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader(
          title: 'Reminders',
          info:
              'Every reminder, by what needs doing: ones that went off and '
              'are waiting for you, snoozed ones, what’s coming, and what '
              'you recently finished. Follows the Work/Personal view. Add '
              'one from capture: “Remind me to call Sam tomorrow at 10”.',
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
                        'Capture one with “Remind me to … at …”, or add a '
                        'reminder to a task or an event.',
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
                  color: attention ? AppPalette.warning : g.textPrimary,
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
    final actions = ReminderActions.of(context);
    final done = group == ReminderGroup.done;
    final rule = RecurrenceRule.decode(r.recurrence);
    final next = nextFireOf(r);
    final today = ref.watch(todayProvider);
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
        if (e != null && context.mounted) {
          await showEventEditor(context, event: e);
        }
      }
    }

    final linked = r.taskId != null
        ? 'Open its task'
        : r.eventId != null
        ? 'Open its event'
        : null;

    return Padding(
      key: ValueKey('reminder-${r.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: done ? g.textSecondary : color),
          const SizedBox(width: Insets.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: done ? g.textSecondary : g.textPrimary,
                    decoration: r.status == ReminderStatus.completed
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: group == ReminderGroup.attention
                        ? AppPalette.warning
                        : g.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (linked != null)
            IconButton(
              key: ValueKey('reminder-open-${r.id}'),
              tooltip: linked,
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              onPressed: openLinked,
            ),
          if (!done) ...[
            PopupMenuButton<SnoozeOption>(
              key: ValueKey('reminder-snooze-${r.id}'),
              tooltip: 'Snooze',
              icon: const Icon(Icons.snooze_rounded, size: 20),
              onSelected: (o) => actions.snooze(r, o),
              itemBuilder: (_) => [
                for (final o in SnoozeOption.values)
                  PopupMenuItem(value: o, child: Text(o.label)),
              ],
            ),
            IconButton(
              key: ValueKey('reminder-dismiss-${r.id}'),
              tooltip: rule == null ? 'Dismiss' : 'Dismiss this time',
              icon: const Icon(Icons.notifications_off_outlined, size: 20),
              onPressed: () => actions.dismiss(r),
            ),
            const SizedBox(width: Insets.xs),
            Tooltip(
              message: rule == null
                  ? 'Mark it done'
                  : 'Stop repeating (it won’t go off again)',
              child: FilledButton.tonal(
                key: ValueKey('reminder-done-${r.id}'),
                onPressed: () => actions.complete(r),
                child: Text(rule == null ? 'Done' : 'Stop'),
              ),
            ),
          ],
          IconButton(
            key: ValueKey('reminder-delete-${r.id}'),
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: () => actions.delete(r),
          ),
        ],
      ),
    );
  }
}
