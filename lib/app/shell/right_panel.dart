import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/glass.dart';
import '../../domain/models/enums.dart';
import '../providers.dart';

/// Contextual side panel. Modules contribute cards through
/// [rightPanelCardsProvider]; the mini calendar is always present.
class RightPanel extends ConsumerWidget {
  const RightPanel({super.key, this.floating = false});

  /// True when it overlays the workspace (narrow windows): only then does
  /// the backdrop blur have something to blur.
  final bool floating;

  static const width = 320.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = ref.watch(rightPanelCardsProvider);
    final override = ref.watch(rightPanelOverrideProvider);
    return GlassPanel(
      blur: floating,
      strong: floating,
      child:
          override ??
          ListView(
            padding: const EdgeInsets.all(Insets.lg),
            children: [
              const _TodayHeader(),
              const SizedBox(height: Insets.lg),
              const MiniCalendar(),
              for (final card in cards) ...[
                const SizedBox(height: Insets.lg),
                card(context),
              ],
            ],
          ),
    );
  }
}

class _TodayHeader extends ConsumerWidget {
  const _TodayHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider);
    final formats = ref.watch(dateFormatsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          DateFormat('EEEE').format(now).toUpperCase(),
          style: context.text.labelSmall,
        ),
        const SizedBox(height: 2),
        Text(
          formats.longDate(now).split(', ').last,
          style: context.text.headlineSmall,
        ),
        Text(
          formats.time(now),
          style: context.text.titleMedium?.copyWith(
            color: context.glass.accent,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Compact month calendar. Selecting a day updates [selectedDayProvider],
/// which modules (calendar, agenda) follow.
class MiniCalendar extends ConsumerStatefulWidget {
  const MiniCalendar({super.key});

  @override
  ConsumerState<MiniCalendar> createState() => _MiniCalendarState();
}

class _MiniCalendarState extends ConsumerState<MiniCalendar> {
  late DateTime _month = ref.read(todayProvider).startOfMonth;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final today = ref.watch(todayProvider);
    // Showing this month when the date changes: turn to the new one, unless
    // the user picked another day (it must stay on the grid). Checks both
    // days, so it doesn't matter which listener runs first.
    ref.listen(todayProvider, (was, now) {
      final picked = ref.read(selectedDayProvider);
      if (was != null &&
          _month == was.startOfMonth &&
          (picked.isSameDay(was) || picked.isSameDay(now))) {
        setState(() => _month = now.startOfMonth);
      }
    });
    final selected = ref.watch(selectedDayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final gridStart = _month.startOfWeek(weekStart);
    final markers = ref.watch(dayMarkersProvider(gridStart)).value ?? const {};
    final labels = [
      for (var i = 0; i < 7; i++)
        DateFormat('E').format(gridStart.addDays(i)).substring(0, 2),
    ];

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                DateFormat('MMMM yyyy').format(_month),
                style: context.text.titleSmall,
              ),
            ),
            IconButton(
              tooltip: 'Previous month',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month - 1),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month + 1),
              ),
            ),
          ],
        ),
        const SizedBox(height: Insets.xs),
        Row(
          children: [
            for (final l in labels)
              Expanded(
                child: Center(child: Text(l, style: context.text.labelSmall)),
              ),
          ],
        ),
        const SizedBox(height: Insets.xs),
        for (var week = 0; week < 6; week++)
          Row(
            children: [
              for (var d = 0; d < 7; d++)
                Expanded(
                  child: _DayCell(
                    day: gridStart.addDays(week * 7 + d),
                    inMonth:
                        gridStart.addDays(week * 7 + d).month == _month.month,
                    isToday: gridStart.addDays(week * 7 + d).isSameDay(today),
                    isSelected: gridStart
                        .addDays(week * 7 + d)
                        .isSameDay(selected),
                    onTap: (day) {
                      ref.read(selectedDayProvider.notifier).set(day);
                      if (day.month != _month.month) {
                        setState(() => _month = day.startOfMonth);
                      }
                    },
                    accent: g.accent,
                    load:
                        markers[dayKey(gridStart.addDays(week * 7 + d))] ??
                        const {},
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
    required this.accent,
    this.load = const {},
  });

  /// What's due that day per environment: one dot each, dimmed when it's
  /// all done.
  final Map<LifeEnvironment, DayLoad> load;
  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final ValueChanged<DateTime> onTap;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Semantics(
      button: true,
      selected: isSelected,
      label: [
        DateFormat.yMMMMd().format(day),
        for (final MapEntry(key: env, value: l) in load.entries)
          '${env.label}: ${l.open} open'
              '${l.done > 0 ? ', ${l.done} done' : ''}',
      ].join('; '),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => onTap(day),
        child: AspectRatio(
          aspectRatio: 1,
          child: AnimatedContainer(
            duration: context.motion(Motion.fast),
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              color: isToday
                  ? accent
                  : (isSelected ? accent.withValues(alpha: 0.18) : null),
              border: isSelected && !isToday
                  ? Border.all(color: accent.withValues(alpha: 0.6))
                  : null,
            ),
            alignment: Alignment.center,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  '${day.day}',
                  style: context.text.bodySmall?.copyWith(
                    color: isToday
                        ? Colors.white
                        : (inMonth
                              ? g.textPrimary
                              : g.textSecondary.withValues(alpha: 0.5)),
                    fontWeight: isToday || isSelected
                        ? FontWeight.w800
                        : FontWeight.w500,
                  ),
                ),
                if (load.isNotEmpty)
                  Positioned(
                    bottom: 3,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in LifeEnvironment.values)
                          if (load[e] case final l?)
                            Container(
                              width: 4,
                              height: 4,
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(
                                // White on today's filled square; dimmed
                                // when everything that day is done.
                                color:
                                    (isToday
                                            ? Colors.white
                                            : AppPalette.environment(e))
                                        .withValues(
                                          alpha: l.open > 0 ? 1 : 0.35,
                                        ),
                                shape: BoxShape.circle,
                              ),
                            ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
