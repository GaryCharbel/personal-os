import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../domain/services/focus_clock.dart';
import '../application/focus.dart';
import '../application/focus_actions.dart';
import '../application/focus_chip.dart';

/// Asks what to do with [prompt]'s session (found open at launch, or gone
/// quiet while the PC slept), and does it. Never stops it on its own: the
/// dialog can't be dismissed by a click outside or Escape, only by one of
/// its three choices. Meanwhile the session is held at its last activity,
/// so nothing more counts.
Future<void> showFocusRecovery(
  BuildContext context,
  FocusRecoveryPrompt prompt,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final actions = FocusActions.of(context);
  final choice = await showAppDialog<FocusRecoveryChoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => FocusRecoveryDialog(prompt: prompt),
  );
  if (choice != null) await actions.recover(prompt, choice);
  // Only now: the heartbeat waits until the question is answered.
  container.read(focusRecoveryProvider.notifier).resolved();
}

class FocusRecoveryDialog extends ConsumerStatefulWidget {
  const FocusRecoveryDialog({super.key, required this.prompt});

  final FocusRecoveryPrompt prompt;

  @override
  ConsumerState<FocusRecoveryDialog> createState() =>
      _FocusRecoveryDialogState();
}

class _FocusRecoveryDialogState extends ConsumerState<FocusRecoveryDialog> {
  /// Set for the block's end while the question is open, so the sentence
  /// saying it ended appears at that moment.
  Timer? _blockEnd;

  FocusRecoveryPrompt get prompt => widget.prompt;

  @override
  void initState() {
    super.initState();
    _armBlockEnd();
  }

  /// One timer for the block's end, from the app clock; set again when it
  /// fires early (the clock was set back).
  void _armBlockEnd() {
    final end = prompt.blockEndInGap;
    if (end == null) return;
    final now = ref.read(focusClockProvider)();
    if (!end.isAfter(now)) return;
    _blockEnd = Timer(end.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _armBlockEnd();
    });
  }

  @override
  void dispose() {
    _blockEnd?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(focusClockProvider)();
    final entry = prompt.entry;
    final s = entry.session;
    final last = entry.lastActive;
    // "2:09 PM", or "Yesterday 2:09 PM" when it isn't today.
    String at(DateTime d) => d.toLocal().isSameDay(now.toLocal())
        ? formats.time(d)
        : '${formats.relativeDay(d, now: now)} ${formats.time(d)}';
    final task = entry.taskTitle == null
        ? 'No task'
        : entry.taskDeleted
        ? '(deleted task)'
        : entry.taskTitle!;
    final saves = formatMinutes(entry.focusedAt(last).inMinutes);
    final gap = formatMinutes(prompt.gapAt(now).inMinutes);
    final keepLabel = prompt.held ? 'Keep running (+$gap)' : 'Keep it paused';
    final consequence = prompt.held
        ? 'Ending at ${formats.time(last)} saves $saves. Keeping it running '
              'counts the $gap since.'
        : 'Ending at ${formats.time(last)} saves $saves. Keeping it leaves '
              'it paused.';
    // The question is the block's announcement: no notification follows.
    final blockEnded = prompt.blockEndedBy(now)
        ? 'The ${blockLengthWords(s.plannedMinutes!)} block ended during '
              'this time.'
        : null;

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
      // The page keys scroll it while a button has the keyboard. (On a
      // desktop a scroll view only takes them when told to.)
      child: PrimaryScrollController(
        controller: PrimaryScrollController.of(context),
        automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
        child: AlertDialog(
          key: const Key('focus-recovery'),
          // With very large text it is taller than a small window.
          scrollable: true,
          title: Row(
            children: [
              Flexible(
                child: Text(
                  prompt.afterGap
                      ? 'Focus went quiet for $gap'
                      : 'A focus session was left open',
                ),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message: prompt.afterGap
                    ? 'Nothing happened in Personal OS for a while (the PC '
                          'probably slept), so the session is held at its last '
                          'activity until you choose.'
                    : 'Personal OS was closed (or stopped) while this session '
                          'ran. It is held at its last activity until you '
                          'choose.',
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: g.textSecondary,
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  consequence,
                  key: const Key('focus-recovery-consequence'),
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: g.textPrimary,
                  ),
                ),
                if (blockEnded != null) ...[
                  const SizedBox(height: Insets.sm),
                  Text(
                    blockEnded,
                    key: const Key('focus-recovery-block-ended'),
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: g.textPrimary,
                    ),
                  ),
                ],
                const SizedBox(height: Insets.md),
                fact(Icons.task_alt_rounded, 'Task', task),
                fact(
                  Icons.schedule_rounded,
                  'Started',
                  '${at(s.startedAt)} · ${s.mode.label}',
                ),
                fact(
                  entry.paused && !prompt.held
                      ? Icons.pause_rounded
                      : Icons.bolt_rounded,
                  entry.paused && !prompt.held ? 'Paused at' : 'Last active',
                  '${at(last)} · $saves focused',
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
              message: prompt.held
                  ? 'Carry on: the $gap since count as focused'
                  : 'Leave it paused, as it was',
              child: OutlinedButton(
                key: const Key('focus-recovery-keep'),
                onPressed: () =>
                    Navigator.of(context).pop(FocusRecoveryChoice.keepRunning),
                child: Text(keepLabel),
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
      ),
    );
  }
}
