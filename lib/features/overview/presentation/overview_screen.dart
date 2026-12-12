import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../capture/presentation/quick_capture_dialog.dart';
import '../application/overview.dart';

/// The home screen: what's happening today at a glance.
class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider);
    final formats = ref.watch(dateFormatsProvider);
    final name = ref.watch(settingsProvider.select((s) => s.userName)).trim();
    // The default name ("You") would read oddly in a greeting.
    final greeting = name.isEmpty || name == 'You'
        ? '${greetingFor(now)}.'
        : '${greetingFor(now)}, $name.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: greeting,
          info:
              'Today at a glance. Numbers follow the Work/Personal view. '
              'Type in the capture field and press Enter to add anything.',
          actions: [
            Pill(
              key: const Key('overview-date'),
              icon: Icons.calendar_today_rounded,
              label: formats.longDate(now),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.xxl,
            ),
            children: const [
              _CaptureField(),
              SizedBox(height: Insets.lg),
              _TodayTiles(),
            ],
          ),
        ),
      ],
    );
  }
}

/// The prominent quick capture input: type, Enter, confirm in the box.
class _CaptureField extends StatefulWidget {
  const _CaptureField();

  @override
  State<_CaptureField> createState() => _CaptureFieldState();
}

class _CaptureFieldState extends State<_CaptureField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final added = await showQuickCapture(
      context,
      initialText: _controller.text,
    );
    // Cancelled (or a box was already open): keep what was typed.
    if (added && mounted) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return GlassSurface(
      padding: const EdgeInsets.symmetric(
        horizontal: Insets.lg,
        vertical: Insets.sm,
      ),
      radius: Radii.lg,
      child: Row(
        children: [
          Icon(Icons.bolt_rounded, color: g.accent, size: 26),
          const SizedBox(width: Insets.md),
          Expanded(
            child: TextField(
              key: const Key('overview-capture'),
              controller: _controller,
              style: context.text.titleMedium,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _open(),
              decoration: const InputDecoration(
                hintText:
                    'Capture anything: “Finish the landing page tomorrow at '
                    '3 PM”',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
            ),
          ),
          Tooltip(
            message:
                'Opens the capture box to check and confirm '
                '(Ctrl+Space anywhere)',
            child: TextButton(onPressed: _open, child: const Text('Capture')),
          ),
        ],
      ),
    );
  }
}

/// Completed, remaining, overdue, next reminder, today's completion.
class _TodayTiles extends ConsumerWidget {
  const _TodayTiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(todayStatsProvider);
    final next = ref.watch(nextReminderProvider).value;
    final formats = ref.watch(dateFormatsProvider);
    return stats.when(
      skipLoadingOnReload: true,
      loading: () => const SizedBox(height: 120, child: LoadingState()),
      error: (e, _) => ErrorState(
        error: e,
        what: "Couldn't work out today's numbers.",
        onRetry: () => ref.invalidate(todayStatsProvider),
      ),
      data: (s) {
        final tiles = [
          StatTile(
            key: const Key('tile-completed'),
            label: 'Completed today',
            value: '${s.completed}',
            icon: Icons.check_circle_rounded,
            color: AppPalette.success,
          ),
          StatTile(
            key: const Key('tile-remaining'),
            label: 'Remaining today',
            value: '${s.remaining}',
            icon: Icons.radio_button_unchecked_rounded,
          ),
          StatTile(
            key: const Key('tile-overdue'),
            label: 'Overdue',
            value: '${s.overdue}',
            icon: Icons.error_outline_rounded,
            color: s.overdue > 0 ? AppPalette.danger : null,
          ),
          StatTile(
            key: const Key('tile-next-reminder'),
            label: 'Next reminder',
            value: next == null ? 'None' : formats.due(next.at, hasTime: true),
            footnote: next?.title,
            icon: Icons.notifications_active_rounded,
          ),
          Tooltip(
            message:
                'Completed today, out of everything due today, overdue or '
                'on My Day (My Day’s own progress counts only its list)',
            child: StatTile(
              key: const Key('tile-percent'),
              label: 'Today’s work',
              value: '${s.percent}%',
              footnote: s.completed + s.remaining + s.overdue == 0
                  ? 'Nothing due today'
                  : '${s.completed} of ${s.completed + s.remaining + s.overdue}',
              icon: Icons.donut_large_rounded,
            ),
          ),
        ];
        // As many per row as fit (no horizontal scroll at 1100x700); each
        // row fills the width (a shorter last row stretches) and its tiles
        // share one height.
        return LayoutBuilder(
          builder: (context, c) {
            const gap = Insets.md;
            // As many as fit, then balanced (5 tiles: 3+2, never 4+1).
            final fit = (c.maxWidth / 220).floor().clamp(1, tiles.length);
            final rows = (tiles.length / fit).ceil();
            final perRow = (tiles.length / rows).ceil();
            return Column(
              key: const Key('today-tiles'),
              children: [
                for (var i = 0; i < tiles.length; i += perRow) ...[
                  if (i > 0) const SizedBox(height: gap),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (j, t)
                            in tiles.skip(i).take(perRow).indexed) ...[
                          if (j > 0) const SizedBox(width: gap),
                          Expanded(child: t),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}
