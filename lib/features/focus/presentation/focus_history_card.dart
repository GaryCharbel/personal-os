import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../domain/models/enums.dart';
import '../../../domain/services/focus_totals.dart';
import '../application/focus_history.dart';

/// What a key does to the history.
enum FocusHistoryMove { previous, next, now, day, week }

/// Moves the history from the keyboard (see [focusHistoryShortcuts]).
class FocusHistoryIntent extends Intent {
  const FocusHistoryIntent(this.move);
  final FocusHistoryMove move;
}

/// The history's keys on the Focus page: as in Calendar, Page Up and Page
/// Down move, Home comes back to now, D and W switch.
const focusHistoryShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.pageUp): FocusHistoryIntent(
    FocusHistoryMove.previous,
  ),
  SingleActivator(LogicalKeyboardKey.pageDown): FocusHistoryIntent(
    FocusHistoryMove.next,
  ),
  SingleActivator(LogicalKeyboardKey.home): FocusHistoryIntent(
    FocusHistoryMove.now,
  ),
  SingleActivator(LogicalKeyboardKey.keyD): FocusHistoryIntent(
    FocusHistoryMove.day,
  ),
  SingleActivator(LogicalKeyboardKey.keyW): FocusHistoryIntent(
    FocusHistoryMove.week,
  ),
};

/// Carries out a [FocusHistoryIntent] and scrolls the history card (the one
/// with [card] as its key) into view, so a key never changes something off
/// screen; a key that changes nothing doesn't scroll. Steps aside while a
/// text field has the keyboard.
class FocusHistoryAction extends Action<FocusHistoryIntent> {
  FocusHistoryAction(this.ref, this.card);

  final WidgetRef ref;
  final GlobalKey card;

  @override
  bool isEnabled(FocusHistoryIntent intent) {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        context.widget is! EditableText &&
        context.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  @override
  Object? invoke(FocusHistoryIntent intent) {
    final anchor = ref.read(focusHistoryAnchorProvider.notifier);
    final span = ref.read(focusHistorySpanProvider.notifier);
    final before = ref.read(focusHistoryRangeProvider);
    switch (intent.move) {
      case FocusHistoryMove.previous:
        anchor.previous();
      case FocusHistoryMove.next:
        anchor.next();
      case FocusHistoryMove.now:
        anchor.now();
      case FocusHistoryMove.day:
        span.set(FocusHistorySpan.day);
      case FocusHistoryMove.week:
        span.set(FocusHistorySpan.week);
    }
    if (ref.read(focusHistoryRangeProvider) == before) return null;
    _reveal();
    // Again once the new figures are on screen: they may be taller.
    unawaited(
      ref
          .read(focusHistoryProvider.future)
          .then<void>((_) {}, onError: (_) {})
          .then(
            (_) =>
                WidgetsBinding.instance.addPostFrameCallback((_) => _reveal()),
          ),
    );
    return null;
  }

  /// Scrolls just enough to show the card: its end first, then its start,
  /// so one taller than the page shows from its top.
  void _reveal() {
    final context = card.currentContext;
    if (context == null) return;
    for (final edge in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(Scrollable.ensureVisible(context, alignmentPolicy: edge));
    }
  }
}

/// Focus time by day or week: the total, how it splits between Work and
/// Personal, and the tasks and projects it went to. [onSettled] runs when
/// the button that had the keyboard is gone or switched off, so the page
/// can take it back.
class FocusHistoryCard extends ConsumerWidget {
  const FocusHistoryCard({super.key, this.onSettled});

  final VoidCallback? onSettled;

  /// After a change on screen: when it took the keyboard's button away,
  /// nothing on the page has the keyboard, and the page takes it.
  void _keepKeyboard(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // (Focus moves in a microtask after the frame; this runs behind it.)
      scheduleMicrotask(() {
        if (!context.mounted) return;
        final now = FocusManager.instance.primaryFocus;
        if (now == null || now == FocusScope.of(context)) onSettled?.call();
      });
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(focusHistoryProvider);
    final span = ref.watch(focusHistorySpanProvider);
    final side = ref.watch(environmentFilterProvider).environment;
    ref.listen(focusHistoryRangeProvider, (_, _) => _keepKeyboard(context));
    ref.listen(focusHistoryProvider, (_, _) => _keepKeyboard(context));
    return SectionCard(
      key: const Key('focus-history'),
      title: 'History',
      info:
          'Finished focus sessions added up by day or week, in the current '
          'Work/Personal view. A session crossing midnight counts for the '
          'day it started. It keeps the side and project it started with, '
          'even if its task has moved since. Once a task or project is '
          'deleted for good, its time shows under “No task” or “No '
          'project”. Every figure is cut to whole minutes, so figures can '
          'add up to a little less than the total. Page Up / Page Down '
          'move, Home comes back to now, D and W switch between day and '
          'week.',
      trailing: SegmentToggle<FocusHistorySpan>(
        key: const Key('focus-history-span'),
        value: span,
        options: [
          for (final s in FocusHistorySpan.values)
            SegmentOption(s, s.label, tooltip: '${s.label} (${s.key})'),
        ],
        onChanged: ref.read(focusHistorySpanProvider.notifier).set,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Period(span: span),
          const SizedBox(height: Insets.md),
          history.when(
            skipLoadingOnReload: true,
            loading: () => const SizedBox(height: 160, child: LoadingState()),
            error: (e, _) => ErrorState(
              error: e,
              what: "Couldn't add up your focus time.",
              onRetry: () => ref.invalidate(focusHistoryProvider),
            ),
            data: (t) => t.isEmpty
                ? EmptyState(
                    key: const Key('focus-history-empty'),
                    compact: true,
                    icon: Icons.history_toggle_off_rounded,
                    title: 'No focus time this ${span.label.toLowerCase()}',
                    message:
                        '${side == null ? 'Sessions' : '${side.label} sessions'} '
                        'you finish are added up here. Page Up looks a '
                        '${span.label.toLowerCase()} further back.',
                  )
                : _Totals(totals: t, side: side),
          ),
        ],
      ),
    );
  }
}

/// Which day or week is shown, with previous, next and back to now.
class _Period extends ConsumerWidget {
  const _Period({required this.span});
  final FocusHistorySpan span;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(focusHistoryRangeProvider);
    final paging = ref.read(focusHistoryAnchorProvider.notifier);
    // The period today is in: nothing to come after it.
    final current = range.to.isAfter(ref.watch(todayProvider));
    final unit = span.label.toLowerCase();
    final now = span == FocusHistorySpan.day ? 'Today' : 'This week';
    return Row(
      children: [
        IconButton(
          key: const Key('focus-history-previous'),
          tooltip: 'Previous $unit (Page Up)',
          icon: const Icon(Icons.chevron_left_rounded),
          onPressed: paging.previous,
        ),
        IconButton(
          key: const Key('focus-history-next'),
          tooltip: 'Next $unit (Page Down)',
          icon: const Icon(Icons.chevron_right_rounded),
          onPressed: current ? null : paging.next,
        ),
        const SizedBox(width: Insets.sm),
        // Always the whole period: short of room it gets a little smaller
        // rather than cut off.
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              historyLabel(
                span,
                range,
                dayFirst: ref.watch(dateFormatsProvider).dayFirst,
              ),
              key: const Key('focus-history-period'),
              maxLines: 1,
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: context.glass.textPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(width: Insets.md),
        Tooltip(
          message: 'Back to ${now.toLowerCase()} (Home)',
          child: OutlinedButton(
            key: const Key('focus-history-now'),
            onPressed: current ? null : paging.now,
            child: Text(now),
          ),
        ),
      ],
    );
  }
}

/// The figures: the total (with its split when both sides are shown), then
/// the tasks and projects, side by side where there's room.
class _Totals extends StatelessWidget {
  const _Totals({required this.totals, required this.side});

  final FocusTotals totals;

  /// The one side shown; null shows both.
  final LifeEnvironment? side;

  @override
  Widget build(BuildContext context) {
    Widget tile(String id, String label, Duration d, IconData icon, Color? c) =>
        StatTile(
          key: Key('focus-history-$id'),
          label: label,
          value: formatMinutes(d.inMinutes),
          icon: icon,
          color: c,
          shrinkFigure: true,
        );
    final side = this.side;
    final tiles = [
      tile(
        'total',
        side == null ? 'Focused' : 'Focused · ${side.label}',
        totals.total,
        Icons.center_focus_strong_rounded,
        side == null ? null : AppPalette.environment(side),
      ),
      // One side's view leaves the other out: its "0m" would be untrue.
      if (side == null) ...[
        tile(
          'work',
          'Work',
          totals.work,
          Icons.work_rounded,
          AppPalette.environment(LifeEnvironment.work),
        ),
        tile(
          'personal',
          'Personal',
          totals.personal,
          Icons.home_rounded,
          AppPalette.environment(LifeEnvironment.personal),
        ),
      ],
    ];
    final tasks = _Shares(
      key: const Key('focus-history-tasks'),
      title: 'By task',
      icon: Icons.task_alt_rounded,
      none: 'No task',
      deleted: '(deleted task)',
      shares: totals.byTask,
    );
    final projects = _Shares(
      key: const Key('focus-history-projects'),
      title: 'By project',
      icon: Icons.folder_rounded,
      none: 'No project',
      deleted: '(deleted project)',
      shares: totals.byProject,
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Larger text needs the room sooner.
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (final (i, t) in tiles.indexed) ...[
                  if (i > 0) const SizedBox(width: Insets.md),
                  Expanded(child: t),
                ],
              ],
            ),
            const SizedBox(height: Insets.lg),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: tasks),
                  const SizedBox(width: Insets.xl),
                  Expanded(child: projects),
                ],
              )
            else ...[
              tasks,
              const SizedBox(height: Insets.lg),
              projects,
            ],
          ],
        );
      },
    );
  }
}

/// How many tasks or projects show before "N more".
const focusHistoryTop = 6;

/// The tasks or projects the time went to, most first: the top
/// [focusHistoryTop], and the others behind "N more".
class _Shares extends StatefulWidget {
  const _Shares({
    super.key,
    required this.title,
    required this.icon,
    required this.none,
    required this.deleted,
    required this.shares,
  });

  final String title;
  final IconData icon;

  /// What time without one is listed as, and time with a deleted one that
  /// has no name.
  final String none;
  final String deleted;
  final List<FocusShare> shares;

  @override
  State<_Shares> createState() => _SharesState();
}

class _SharesState extends State<_Shares> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final shares = widget.shares;
    final more = shares.length - focusHistoryTop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title,
          style: context.text.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: g.textPrimary,
          ),
        ),
        const SizedBox(height: Insets.xs),
        for (final s in _all ? shares : shares.take(focusHistoryTop))
          _row(context, s),
        if (more > 0)
          TextButton(
            onPressed: () => setState(() => _all = !_all),
            child: Text(_all ? 'Show less' : '$more more'),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, FocusShare s) {
    final g = context.glass;
    final named = s.kind == FocusShareKind.named;
    final stored = s.name?.trim() ?? '';
    final name = switch (s.kind) {
      FocusShareKind.named => stored,
      FocusShareKind.deleted => stored.isEmpty ? widget.deleted : stored,
      FocusShareKind.none => widget.none,
    };
    final style = context.text.bodyLarge!.copyWith(
      fontWeight: FontWeight.w700,
      color: named ? g.textPrimary : g.textSecondary,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            IconChip(
              icon: widget.icon,
              color: named ? g.accent : g.textSecondary,
              size: 28,
            ),
            const SizedBox(width: Insets.md),
            Expanded(
              child: Row(
                children: [
                  Flexible(child: _Name(name, style: style)),
                  // On its own, so a long name never cuts the mark off.
                  if (s.kind == FocusShareKind.deleted && stored.isNotEmpty)
                    Text(' (deleted)', maxLines: 1, style: style),
                ],
              ),
            ),
            const SizedBox(width: Insets.md),
            Text(
              formatMinutes(s.focused.inMinutes),
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A name on one line; where it's cut off, the whole of it in a tooltip.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.style});

  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(
          text: name,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      // Too wide, or with a line break in it.
      final cut = painter.width > box.maxWidth || painter.didExceedMaxLines;
      painter.dispose();
      final text = Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      if (!cut) return text;
      // Screen readers read the whole name from the text itself.
      return Tooltip(message: name, excludeFromSemantics: true, child: text);
    },
  );
}
