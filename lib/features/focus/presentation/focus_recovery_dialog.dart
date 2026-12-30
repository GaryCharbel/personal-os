import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../domain/services/focus_clock.dart';
import '../application/focus.dart';
import '../application/focus_actions.dart';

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
  final choice = await showDialog<FocusRecoveryChoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => FocusRecoveryDialog(prompt: prompt),
  );
  if (choice != null) await actions.recover(prompt, choice);
  // Only now: the heartbeat waits until the question is answered.
  container.read(focusRecoveryProvider.notifier).resolved();
}

class FocusRecoveryDialog extends ConsumerWidget {
  const FocusRecoveryDialog({super.key, required this.prompt});

  final FocusRecoveryPrompt prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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

    return _KeepsKeyboard(
      child: PopScope(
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
                  style: TextButton.styleFrom(
                    foregroundColor: AppPalette.danger,
                  ),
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
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(FocusRecoveryChoice.keepRunning),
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
      ),
    );
  }
}

/// Keeps the keyboard in the dialog while it is the top route. The page
/// behind is in another navigator (the shell's), so a page the app goes to
/// underneath (a notification's Open, a shortcut) could take the keyboard
/// with its autofocus, and then Tab and the page's keys would act behind
/// the dialog. Whatever takes it is left as the page's last focus, so it
/// gets the keyboard back when the dialog closes.
class _KeepsKeyboard extends StatefulWidget {
  const _KeepsKeyboard({required this.child});

  final Widget child;

  @override
  State<_KeepsKeyboard> createState() => _KeepsKeyboardState();
}

class _KeepsKeyboardState extends State<_KeepsKeyboard> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_reclaim);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaim);
    super.dispose();
  }

  void _reclaim() {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? false)) return;
    final dialog = FocusScope.of(context);
    final now = FocusManager.instance.primaryFocus;
    if (now == null || now == dialog || now.ancestors.contains(dialog)) {
      return;
    }
    dialog.requestFocus();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
