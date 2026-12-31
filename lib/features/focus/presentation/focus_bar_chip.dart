import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/focus_ring.dart';
import '../../../data/repositories/focus_repository.dart';
import '../application/focus.dart';
import '../application/focus_chip.dart';
import 'focus_timer_card.dart' show focusModeIcon;

/// The open focus session in the top bar: its mode, its time (left, past
/// the end, or so far) and, when there is room, its task. Shown only while
/// a session runs or is paused; a click (or Enter or Space) opens Focus.
///
/// It takes whatever width the bar has left and sits at its right end, so
/// nothing else in the bar moves when it comes or goes. With little room
/// (a narrow window, large text) it is just the icon and the time.
class FocusBarChip extends ConsumerWidget {
  const FocusBarChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Loading or failing: nothing here (the Focus page says what's wrong).
    final entry = ref.watch(focusRunningProvider).value;
    if (entry == null) return const SizedBox.shrink();
    return _Chip(entry: entry);
  }
}

class _Chip extends ConsumerStatefulWidget {
  const _Chip({required this.entry});
  final FocusEntry entry;

  @override
  ConsumerState<_Chip> createState() => _ChipState();
}

class _ChipState extends ConsumerState<_Chip> {
  Timer? _ticker;

  /// With at least this much width (at normal text size) the task's title
  /// is shown too.
  static const _withTitleFrom = 260.0;

  /// The widest it grows; a long title ends in an ellipsis.
  static const _maxWidth = 360.0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Chip old) {
    super.didUpdateWidget(old);
    if (old.entry.paused != widget.entry.paused) _sync();
  }

  /// Ticks once a second while the session runs; paused, the time stands
  /// still, so nothing needs to tick.
  void _sync() {
    _ticker?.cancel();
    _ticker = widget.entry.paused
        ? null
        : Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() {});
          });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _open() => context.go('/focus');

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final e = widget.entry;
    final t = focusChipText(e, ref.watch(focusClockProvider)());
    final warn =
        t.phase == FocusChipPhase.paused || t.phase == FocusChipPhase.overtime;
    final tone = warn ? AppPalette.warning : g.accent;
    final ink = warn ? AppPalette.warningText(isDark: g.isDark) : g.accent;
    final figure = warn ? ink : g.textPrimary;
    final paused = t.phase == FocusChipPhase.paused;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.md),
    );

    final about = t.task == null ? '' : ' on ${t.task}';
    final tooltip = switch (t.phase) {
      FocusChipPhase.paused =>
        'Focus session paused$about: open Focus to resume or stop it',
      FocusChipPhase.overtime =>
        'Focus block done$about, still counting: open Focus to stop it',
      _ => 'Focus session$about: open Focus to pause or stop it',
    };

    Widget face(bool withTitle) {
      final timeStyle = context.text.labelLarge?.copyWith(
        fontWeight: FontWeight.w800,
        color: figure,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            paused ? Icons.pause_rounded : focusModeIcon(e.session.mode),
            size: 18,
            color: ink,
          ),
          const SizedBox(width: Insets.xs),
          if (paused && withTitle) ...[
            Text(
              'Paused',
              style: context.text.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            const SizedBox(width: Insets.xs),
          ],
          Text(
            t.time,
            key: const Key('focus-bar-chip-time'),
            maxLines: 1,
            softWrap: false,
            style: timeStyle,
          ),
          if (withTitle && t.task != null) ...[
            const SizedBox(width: Insets.sm),
            Flexible(
              child: Text(
                t.task!,
                key: const Key('focus-bar-chip-task'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: context.text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: g.textSecondary,
                ),
              ),
            ),
          ],
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: Insets.sm, right: Insets.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // (Grows with the text: at large sizes a title cut to a few
          // letters says nothing; the tooltip names the task.)
          final withTitle =
              constraints.maxWidth >=
              MediaQuery.textScalerOf(context).scale(_withTitleFrom);
          // Very little room: the icon and the time scale down rather than
          // overflow the bar.
          final content = withTitle
              ? face(true)
              : FittedBox(fit: BoxFit.scaleDown, child: face(false));
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: constraints.maxWidth.clamp(0, _maxWidth),
            ),
            child: Semantics(
              container: true,
              button: true,
              label: t.spoken,
              onTap: _open,
              // One clear label (in whole minutes), not the digits every
              // second; not a live region, so nothing is announced as it
              // ticks.
              excludeSemantics: true,
              child: Tooltip(
                message: tooltip,
                child: Material(
                  key: const Key('focus-bar-chip'),
                  // The change to the warning colour (paused, past the end)
                  // fades in, unless motion is reduced; nothing pulses.
                  animationDuration: context.motion(Motion.medium),
                  color: Color.alphaBlend(
                    tone.withValues(alpha: g.isDark ? 0.16 : 0.12),
                    g.surface,
                  ),
                  shape: shape.copyWith(
                    side: BorderSide(
                      color: tone.withValues(alpha: g.isDark ? 0.55 : 0.6),
                    ),
                  ),
                  child: InkWell(
                    customBorder: shape,
                    onTap: _open,
                    child: FocusRing(
                      key: const Key('focus-bar-chip-face'),
                      shape: shape,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 36),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Insets.md,
                            vertical: Insets.xs,
                          ),
                          child: Center(widthFactor: 1, child: content),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
