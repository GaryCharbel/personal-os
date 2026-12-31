import 'dart:async';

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
import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';
import '../../tasks/presentation/widgets/task_picker_dialog.dart';
import '../application/focus.dart';
import '../application/focus_actions.dart';

/// The icon for a session's [mode].
IconData focusModeIcon(FocusMode mode) => switch (mode) {
  FocusMode.pomodoro => Icons.timer_rounded,
  FocusMode.custom => Icons.hourglass_top_rounded,
  FocusMode.stopwatch => Icons.av_timer_rounded,
};

/// The big clock's style: bold, in the primary text colour (the caption
/// says paused or idle), with figures of equal width so the digits don't
/// jitter as they tick.
TextStyle? _faceStyle(BuildContext context) =>
    context.text.displayMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -1.5,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: context.glass.textPrimary,
    );

/// The focus timer: the next session's setup while none runs, else the
/// running session with its clock and controls. [onSettled] runs after
/// Start or Stop, so the page can take the keyboard back (the button that
/// had it is gone).
class FocusTimerCard extends ConsumerWidget {
  const FocusTimerCard({super.key, this.onSettled});

  final VoidCallback? onSettled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(focusRunningProvider);
    final entry = running.value;
    return GlassCard(
      key: const Key('focus-timer'),
      accent: entry == null
          ? null
          : AppPalette.environment(entry.session.environment),
      padding: const EdgeInsets.all(Insets.xl),
      child: running.when(
        skipLoadingOnReload: true,
        loading: () => const SizedBox(height: 180, child: LoadingState()),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't read the focus timer.",
          onRetry: () => ref.invalidate(focusRunningProvider),
        ),
        data: (e) => e == null
            ? _Setup(onSettled: onSettled)
            : _Running(entry: e, onSettled: onSettled),
      ),
    );
  }
}

// ------------------------------------------------------------------ setup

class _Setup extends ConsumerStatefulWidget {
  const _Setup({this.onSettled});
  final VoidCallback? onSettled;

  @override
  ConsumerState<_Setup> createState() => _SetupState();
}

class _SetupState extends ConsumerState<_Setup> {
  late final TextEditingController _minutes;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _minutes = TextEditingController(
      text: '${ref.read(focusSetupProvider).customMinutes}',
    );
  }

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  void _set(FocusSetup Function(FocusSetup s) change) =>
      ref.read(focusSetupProvider.notifier).set(change);

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    final started = await FocusActions.of(context).start();
    if (mounted) setState(() => _starting = false);
    if (started) widget.onSettled?.call();
  }

  Future<void> _pickTask(LifeEnvironment env) async {
    final setup = ref.read(focusSetupProvider);
    final picked = await showAppDialog<Task>(
      context: context,
      builder: (_) => TaskPickerDialog(
        environment: env,
        exclude: {?setup.task?.id},
        title: 'Focus on which task?',
      ),
    );
    if (picked != null) _set((s) => s.copyWith(task: () => picked));
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final setup = ref.watch(focusSetupProvider);
    final env = ref.watch(focusEnvironmentProvider);
    final planned = setup.plannedMinutes;
    final badLength =
        setup.mode == FocusMode.custom &&
        (planned! < customMinutesRange.min || planned > customMinutesRange.max);
    final task = setup.task;
    if (task != null) {
      // Moved, renamed or deleted since it was picked: follow it.
      ref.listen(focusSetupTaskProvider(task.id), (_, next) {
        if (!next.hasValue) return;
        final live = next.value;
        if (live == null || live.deletedAt != null) {
          _set((s) => s.copyWith(task: () => null));
          Toast.error(
            context,
            'That task was deleted, so it was taken off the focus set-up. '
            'Pick another or focus without a task.',
          );
        } else if (live.title != task.title ||
            live.environment != task.environment ||
            live.projectId != task.projectId) {
          _set((s) => s.copyWith(task: () => live));
        }
      });
    }

    final face = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          planned == null || badLength
              ? clockFace(Duration.zero)
              : clockFace(Duration(minutes: planned)),
          key: const Key('focus-clock'),
          style: _faceStyle(context),
        ),
        Text(
          switch (setup.mode) {
            FocusMode.stopwatch => 'Counts up until you stop',
            _ => 'Counts down',
          },
          style: context.text.labelLarge?.copyWith(
            color: g.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Insets.md,
          runSpacing: Insets.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentToggle<FocusMode>(
              key: const Key('focus-mode'),
              value: setup.mode,
              options: [
                SegmentOption(
                  FocusMode.pomodoro,
                  'Pomodoro ${setup.pomodoroMinutes}',
                  icon: Icons.timer_rounded,
                  tooltip:
                      'A ${setup.pomodoroMinutes}-minute block (change the '
                      'length in Settings)',
                ),
                const SegmentOption(
                  FocusMode.custom,
                  'Custom',
                  icon: Icons.hourglass_top_rounded,
                  tooltip: 'A block of the length you choose',
                ),
                const SegmentOption(
                  FocusMode.stopwatch,
                  'Stopwatch',
                  icon: Icons.av_timer_rounded,
                  tooltip: 'No set length: counts up until you stop',
                ),
              ],
              onChanged: (m) => _set((s) => s.copyWith(mode: m)),
            ),
            if (setup.mode == FocusMode.custom)
              SizedBox(
                width: 132,
                child: TextField(
                  key: const Key('focus-custom-minutes'),
                  controller: _minutes,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(3),
                  ],
                  onChanged: (v) => _set(
                    (s) => s.copyWith(customMinutes: int.tryParse(v) ?? 0),
                  ),
                  onSubmitted: (_) => badLength ? null : _start(),
                  decoration: InputDecoration(
                    isDense: true,
                    suffixText: 'min',
                    errorText: badLength
                        ? '${customMinutesRange.min} to '
                              '${customMinutesRange.max}'
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: Insets.md),
        Row(
          children: [
            Flexible(
              child: Tooltip(
                message: 'Pick the task this session is for (optional)',
                // Reads as a picker: what's chosen (or the hint), then a
                // chevron.
                child: OutlinedButton(
                  key: const Key('focus-task'),
                  onPressed: () => _pickTask(env),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.task_alt_rounded, size: 18),
                      const SizedBox(width: Insets.sm),
                      Flexible(
                        child: Text(
                          task?.title ?? 'Choose a task',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: task == null
                              ? TextStyle(color: g.textSecondary)
                              : null,
                        ),
                      ),
                      const SizedBox(width: Insets.xs),
                      const Icon(Icons.expand_more_rounded, size: 18),
                    ],
                  ),
                ),
              ),
            ),
            if (task != null)
              IconButton(
                key: const Key('focus-task-clear'),
                tooltip: 'Focus without a task',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => _set((s) => s.copyWith(task: () => null)),
              ),
            const SizedBox(width: Insets.md),
            if (task == null)
              Tooltip(
                message: 'The side this session counts for',
                child: EnvironmentToggle(
                  key: const Key('focus-side'),
                  includeAll: false,
                  value: env == LifeEnvironment.work
                      ? EnvironmentFilter.work
                      : EnvironmentFilter.personal,
                  onChanged: (f) =>
                      _set((s) => s.copyWith(environment: () => f.environment)),
                ),
              )
            else
              Pill(
                label: task.environment.label,
                color: AppPalette.environment(task.environment),
              ),
          ],
        ),
        const SizedBox(height: Insets.lg),
        Tooltip(
          message: 'Start (Ctrl+Shift+F)',
          child: FilledButton.icon(
            key: const Key('focus-start'),
            onPressed: badLength || _starting ? null : _start,
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
            label: const Text('Start'),
          ),
        ),
      ],
    );

    return _TwoColumns(left: face, right: controls);
  }
}

/// The clock on the left, everything else on the right; the clock above
/// the rest when the card is too narrow for both side by side (the side
/// panel docked).
class _TwoColumns extends StatelessWidget {
  const _TwoColumns({required this.left, required this.right});
  final Widget left;
  final Widget right;

  static const _clockWidth = 260.0;

  /// Below this the controls would be squeezed: stack instead.
  static const _sideBySideFrom = 780.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final clock = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: left,
      );
      if (constraints.maxWidth < _sideBySideFrom) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(alignment: Alignment.centerLeft, child: clock),
            const SizedBox(height: Insets.lg),
            right,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: _clockWidth, child: clock),
          const SizedBox(width: Insets.xl),
          Expanded(child: right),
        ],
      );
    },
  );
}

// ---------------------------------------------------------------- running

class _Running extends ConsumerWidget {
  const _Running({required this.entry, this.onSettled});
  final FocusEntry entry;
  final VoidCallback? onSettled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final s = entry.session;
    final formats = ref.watch(dateFormatsProvider);
    FocusActions actions() => FocusActions.of(context);
    final title = entry.taskTitle == null
        ? 'No task'
        : entry.taskDeleted
        ? '(deleted task)'
        : entry.taskTitle!;
    final mode = s.plannedMinutes == null
        ? s.mode.label
        : '${s.mode.label} ${formatMinutes(s.plannedMinutes!)}';

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          key: const Key('focus-running-task'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.text.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: g.textPrimary,
          ),
        ),
        const SizedBox(height: Insets.sm),
        Wrap(
          spacing: Insets.sm,
          runSpacing: Insets.xs,
          children: [
            Pill(label: mode, icon: focusModeIcon(s.mode), color: g.accent),
            Pill(
              label: s.environment.label,
              color: AppPalette.environment(s.environment),
            ),
            Pill(
              label: 'Started ${formats.time(s.startedAt)}',
              icon: Icons.schedule_rounded,
            ),
            if (s.interruptions > 0)
              Pill(
                key: const Key('focus-interruptions'),
                label: s.interruptions == 1
                    ? '1 interruption'
                    : '${s.interruptions} interruptions',
                icon: Icons.notifications_active_rounded,
                color: AppPalette.warning,
                textColor: AppPalette.warningText(isDark: g.isDark),
              ),
          ],
        ),
        const SizedBox(height: Insets.lg),
        Wrap(
          spacing: Insets.sm,
          runSpacing: Insets.sm,
          children: [
            Tooltip(
              message: entry.paused ? 'Resume (Space)' : 'Pause (Space)',
              child: FilledButton.tonalIcon(
                key: const Key('focus-pause'),
                onPressed: () => actions().togglePause(entry),
                icon: Icon(
                  entry.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  size: 20,
                ),
                label: Text(entry.paused ? 'Resume' : 'Pause'),
              ),
            ),
            Tooltip(
              message: 'Count an interruption (a pause is not one)',
              child: OutlinedButton.icon(
                key: const Key('focus-interruption'),
                onPressed: () => actions().interruption(entry),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Interruption'),
              ),
            ),
            Tooltip(
              message:
                  'Stop and save (Ctrl+Shift+F). Under a minute is not '
                  'saved.',
              child: FilledButton.icon(
                key: const Key('focus-stop'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppPalette.danger,
                ),
                onPressed: () async {
                  await actions().stop(entry);
                  onSettled?.call();
                },
                icon: const Icon(Icons.stop_rounded, size: 20),
                label: const Text('Stop'),
              ),
            ),
          ],
        ),
      ],
    );

    return _TwoColumns(
      left: _LiveClock(entry: entry),
      right: details,
    );
  }
}

/// The running session's clock, ticking once a second from a local timer
/// (only while it runs) and always recomputed from the stored instants.
class _LiveClock extends ConsumerStatefulWidget {
  const _LiveClock({required this.entry});
  final FocusEntry entry;

  @override
  ConsumerState<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends ConsumerState<_LiveClock> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_LiveClock old) {
    super.didUpdateWidget(old);
    if (old.entry.paused != widget.entry.paused) _sync();
  }

  /// Ticks on each whole second of the app clock, so it turns over with the
  /// top bar's chip rather than up to a second apart.
  void _sync() {
    _ticker?.cancel();
    _ticker = widget.entry.paused ? null : _nextTick();
  }

  Timer _nextTick() =>
      Timer(untilNextSecond(ref.read(focusClockProvider)()), () {
        if (!mounted) return;
        _noticeGap();
        setState(() {});
        _ticker = _nextTick();
      });

  /// A tick long after the last sign of life (the PC slept, the clock
  /// jumped): ask, rather than count the gap. The check holds the session
  /// and raises the same question as at launch.
  void _noticeGap() {
    final now = ref.read(focusClockProvider)();
    if (sleepGap(lastAlive: widget.entry.session.updatedAt, now: now) == null) {
      return;
    }
    ref.read(focusRecoveryProvider.notifier).checkGap();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final e = widget.entry;
    final now = ref.watch(focusClockProvider)();
    final focused = e.focusedAt(now);
    final left = remaining(
      mode: e.session.mode,
      plannedMinutes: e.session.plannedMinutes,
      focused: focused,
    );
    final done = left == Duration.zero;
    // Past the planned length it keeps counting (nothing stops on its
    // own): the overrun is shown.
    final over = done
        ? focused - Duration(minutes: e.session.plannedMinutes!)
        : Duration.zero;
    final caption = e.paused
        ? 'Paused · ${clockFace(focused)} focused'
        : done
        ? 'Block done · +${clockFace(over)} over'
        : left != null
        ? '${clockFace(focused)} focused'
        : 'Focused';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          clockFace(left ?? focused),
          key: const Key('focus-clock'),
          style: _faceStyle(context),
        ),
        Text(
          caption,
          key: const Key('focus-clock-caption'),
          style: context.text.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: e.paused
                ? AppPalette.warningText(isDark: g.isDark)
                : done
                ? AppPalette.success
                : g.textSecondary,
          ),
        ),
      ],
    );
  }
}
