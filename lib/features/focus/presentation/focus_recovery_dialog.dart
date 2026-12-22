import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';
import '../application/focus.dart';
import '../application/focus_actions.dart';

/// Asks what to do with [entry], a session found open at launch, and does
/// it. Never stops it on its own: the dialog can't be dismissed by a click
/// outside or Escape, only by one of its three choices.
Future<void> showFocusRecovery(BuildContext context, FocusEntry entry) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final actions = FocusActions.of(context);
  final choice = await showDialog<FocusRecoveryChoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => FocusRecoveryDialog(entry: entry),
  );
  container.read(focusRecoveryProvider.notifier).resolved();
  if (choice != null) await actions.recover(entry, choice);
}

class FocusRecoveryDialog extends ConsumerWidget {
  const FocusRecoveryDialog({super.key, required this.entry});

  final FocusEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(focusClockProvider)();
    final s = entry.session;
    final last = entry.lastActive;
    // "21:41", or "Yesterday 21:41" when it isn't today.
    String at(DateTime d) => d.toLocal().isSameDay(now.toLocal())
        ? formats.time(d)
        : '${formats.relativeDay(d, now: now)} ${formats.time(d)}';
    final task = entry.taskTitle == null
        ? 'No task'
        : entry.taskDeleted
        ? '(deleted task)'
        : entry.taskTitle!;
    final upToLast = focusedTime(
      startedAt: s.startedAt,
      endedAt: last,
      pausedSeconds: s.pausedSeconds,
      now: last,
    );

    Widget fact(IconData icon, String label, String value, {Key? key}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 18, color: g.textSecondary),
              const SizedBox(width: Insets.sm),
              SizedBox(
                width: 112,
                child: Text(
                  label,
                  style: context.text.labelLarge?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  key: key,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );

    return PopScope(
      canPop: false,
      child: AlertDialog(
        key: const Key('focus-recovery'),
        title: Row(
          children: [
            const Flexible(child: Text('A focus session was left open')),
            const SizedBox(width: Insets.sm),
            Tooltip(
              message:
                  'Personal OS was closed (or stopped) while this session '
                  'ran. End it when it was last active, keep it running '
                  '(the time closed counts), or discard it.',
              child: Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: g.textSecondary,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              fact(Icons.task_alt_rounded, 'Task', task),
              fact(
                Icons.schedule_rounded,
                'Started',
                '${at(s.startedAt)} · ${s.mode.label}',
              ),
              fact(
                entry.paused ? Icons.pause_rounded : Icons.bolt_rounded,
                entry.paused ? 'Paused at' : 'Last active',
                '${at(last)} · ${formatMinutes(upToLast.inMinutes)} focused',
                key: const Key('focus-recovery-last'),
              ),
            ],
          ),
        ),
        actions: [
          Tooltip(
            message: 'Throw this session away (you can undo it)',
            child: TextButton(
              key: const Key('focus-recovery-discard'),
              style: TextButton.styleFrom(foregroundColor: AppPalette.danger),
              onPressed: () =>
                  Navigator.of(context).pop(FocusRecoveryChoice.discard),
              child: const Text('Discard'),
            ),
          ),
          Tooltip(
            message: 'Carry on: the time Personal OS was closed counts',
            child: OutlinedButton(
              key: const Key('focus-recovery-keep'),
              onPressed: () =>
                  Navigator.of(context).pop(FocusRecoveryChoice.keepRunning),
              child: const Text('Keep running'),
            ),
          ),
          Tooltip(
            message: 'Save it, ending when it was last active',
            child: FilledButton(
              key: const Key('focus-recovery-end'),
              autofocus: true,
              onPressed: () => Navigator.of(
                context,
              ).pop(FocusRecoveryChoice.endAtLastActivity),
              child: Text('End at last activity (${formats.time(last)})'),
            ),
          ),
        ],
      ),
    );
  }
}
