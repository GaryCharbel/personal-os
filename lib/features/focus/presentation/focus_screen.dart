import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/repositories/focus_repository.dart';
import '../application/focus.dart';
import '../application/focus_actions.dart';
import 'focus_history_card.dart';
import 'focus_timer_card.dart';

/// Space: pause or resume the running session.
class _PauseIntent extends Intent {
  const _PauseIntent();
}

/// Focus: start a session (Pomodoro, custom or stopwatch, with or without a
/// task), pause, count interruptions and stop it; today's sessions and
/// the history below.
/// Both follow the Work/Personal view; the timer shows whatever runs.
class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key});

  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen> {
  final _pageFocus = FocusNode(skipTraversal: true);
  final _history = GlobalKey();

  @override
  void dispose() {
    _pageFocus.dispose();
    super.dispose();
  }

  /// Back to the page after Start or Stop (the button that had the
  /// keyboard is gone), so Space works straight away.
  void _settle() {
    if (mounted) _pageFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        // A held key mustn't flip it back and forth.
        SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
            _PauseIntent(),
        ...focusHistoryShortcuts,
      },
      child: Actions(
        actions: {
          FocusHistoryIntent: FocusHistoryAction(ref, _history),
          _PauseIntent: _PauseAction(
            // Only when the page itself has the keyboard: a focused button
            // or field keeps Space for itself.
            enabled: () =>
                _pageFocus.hasPrimaryFocus &&
                ref.read(focusRunningProvider).value != null,
            onInvoke: () {
              final e = ref.read(focusRunningProvider).value;
              if (e != null) FocusActions.of(context).togglePause(e);
            },
          ),
        },
        child: Focus(
          focusNode: _pageFocus,
          autofocus: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Focus',
                info:
                    'Focus on one thing at a time. Pick a task (or none), '
                    'choose a ${ref.watch(focusSetupProvider.select((s) => s.pomodoroMinutes))}-minute '
                    'Pomodoro (its length is set in Settings), a custom '
                    'length or a stopwatch, and start. Space pauses and '
                    'resumes; a pause is not an interruption. Ctrl+Shift+F '
                    'starts or stops '
                    'from any page. Sessions under a minute are not saved. '
                    'A session still running when Personal OS closes is '
                    'offered back at the next start. Today’s list and '
                    'the history follow the Work/Personal view. Page Up / '
                    'Page Down move through the history, Home comes back '
                    'to now, D and W show it by day or week.',
              ),
              Expanded(
                child: ListView(
                  key: const Key('focus-page'),
                  // The history card is there however long today's list
                  // is, so its keys can scroll to it.
                  scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
                  // Room at the bottom, so a toast never covers the last
                  // session for good.
                  padding: const EdgeInsets.fromLTRB(
                    Insets.xxl,
                    0,
                    Insets.xxl,
                    Insets.xxl + 72,
                  ),
                  children: [
                    FocusTimerCard(onSettled: _settle),
                    const SizedBox(height: Insets.lg),
                    const _TodayCard(),
                    const SizedBox(height: Insets.lg),
                    FocusHistoryCard(key: _history, onSettled: _settle),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PauseAction extends Action<_PauseIntent> {
  _PauseAction({required this.enabled, required this.onInvoke});
  final bool Function() enabled;
  final VoidCallback onInvoke;

  @override
  bool isEnabled(_PauseIntent intent) => enabled();

  @override
  Object? invoke(_PauseIntent intent) {
    onInvoke();
    return null;
  }
}

/// Today's finished sessions with their task, length and interruptions.
class _TodayCard extends ConsumerWidget {
  const _TodayCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final today = ref.watch(focusTodayProvider);
    final total = today.value?.fold(
      Duration.zero,
      (sum, e) => sum + e.focusedAt(e.session.endedAt!),
    );
    return SectionCard(
      key: const Key('focus-today'),
      title: 'Today',
      info:
          'Sessions started today and finished, latest first, in the '
          'current Work/Personal view. A session crossing midnight counts '
          'for the day it started.',
      trailing: total == null || total == Duration.zero
          ? null
          : Text(
              '${formatMinutes(total.inMinutes)} focused',
              key: const Key('focus-today-total'),
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
              ),
            ),
      child: today.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 96, child: LoadingState()),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load today's sessions.",
          onRetry: () => ref.invalidate(focusTodayProvider),
        ),
        data: (list) => list.isEmpty
            ? const EmptyState(
                key: Key('focus-today-empty'),
                compact: true,
                icon: Icons.center_focus_strong_rounded,
                title: 'No sessions yet today',
                message:
                    'Start one above. Sessions you stop after a minute or '
                    'more are listed here.',
              )
            : Column(children: [for (final e in list) _SessionRow(entry: e)]),
      ),
    );
  }
}

class _SessionRow extends ConsumerWidget {
  const _SessionRow({required this.entry});
  final FocusEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final s = entry.session;
    final formats = ref.watch(dateFormatsProvider);
    final focused = entry.focusedAt(s.endedAt!);
    final noTask = entry.taskTitle == null || entry.taskDeleted;
    final title = entry.taskTitle == null
        ? 'No task'
        : entry.taskDeleted
        ? '(deleted task)'
        : entry.taskTitle!;
    final mode = s.plannedMinutes == null
        ? s.mode.label
        : '${s.mode.label} ${formatMinutes(s.plannedMinutes!)}';
    final details =
        '${formats.time(s.startedAt)} – ${formats.time(s.endedAt!)} · $mode';
    return Padding(
      key: ValueKey('focus-session-${s.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          IconChip(
            icon: focusModeIcon(s.mode),
            color: AppPalette.environment(s.environment),
            size: 34,
          ),
          const SizedBox(width: Insets.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: noTask ? g.textSecondary : g.textPrimary,
                  ),
                ),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (s.interruptions > 0) ...[
            const SizedBox(width: Insets.sm),
            Pill(
              label: s.interruptions == 1
                  ? '1 interruption'
                  : '${s.interruptions} interruptions',
              icon: Icons.notifications_active_rounded,
              color: AppPalette.warning,
              textColor: AppPalette.warningText(isDark: g.isDark),
            ),
          ],
          const SizedBox(width: Insets.md),
          SizedBox(
            width: 72,
            child: Text(
              formatMinutes(focused.inMinutes),
              textAlign: TextAlign.right,
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
