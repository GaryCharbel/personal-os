import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/planner.dart';
import '../application/planner_actions.dart';
import 'plan_day_sheet.dart';
import 'review_day_sheet.dart';

/// My Day's plan row: today's intention in one bold line once planned,
/// then "Plan today" (or "Edit plan") and "Review day" (or "Reviewed" with
/// the rating). Nothing opens by itself: planning is a button away.
class DayPlanBar extends ConsumerWidget {
  const DayPlanBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(dailyReviewProvider);
    final g = context.glass;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.md),
      child: SizedBox(
        height: 44,
        child: day.when(
          skipLoadingOnReload: true,
          loading: () => const Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              key: Key('day-plan-loading'),
              width: 26,
              child: LoadingState(),
            ),
          ),
          error: (e, _) => Row(
            key: const Key('day-plan-error'),
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: AppPalette.danger,
              ),
              const SizedBox(width: Insets.sm),
              Expanded(
                child: Tooltip(
                  message: '$e',
                  child: Text(
                    "Couldn't load today's plan. Your data is safe; try "
                    'again, and if it keeps failing restart Personal OS.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      color: AppPalette.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Insets.sm),
              OutlinedButton.icon(
                key: const Key('day-plan-retry'),
                onPressed: () => ref.invalidate(dailyReviewProvider),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            ],
          ),
          data: (r) {
            final planned = r?.plannedAt != null;
            final reviewed = r?.reviewedAt != null;
            final intention = r?.intention.trim() ?? '';
            final rating = r?.rating;
            return Row(
              children: [
                Expanded(
                  child: intention.isEmpty
                      ? const SizedBox.shrink()
                      : Tooltip(
                          message: 'Today’s intention: $intention',
                          child: Row(
                            key: const Key('day-plan-intention'),
                            children: [
                              Icon(
                                Icons.flag_rounded,
                                size: 20,
                                color: g.accent,
                              ),
                              const SizedBox(width: Insets.sm),
                              Expanded(
                                child: Text(
                                  intention,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
                const SizedBox(width: Insets.md),
                Tooltip(
                  message: planned
                      ? 'Change today’s intention and list'
                      : 'Set an intention for today and pick its tasks',
                  child: planned
                      ? OutlinedButton.icon(
                          key: const Key('day-plan-button'),
                          onPressed: () => showPlanDaySheet(context),
                          icon: const Icon(Icons.edit_rounded, size: 18),
                          label: const Text('Edit plan'),
                        )
                      : FilledButton.icon(
                          key: const Key('day-plan-button'),
                          onPressed: () => showPlanDaySheet(context),
                          icon: const Icon(Icons.flag_rounded, size: 18),
                          label: const Text('Plan today'),
                        ),
                ),
                const SizedBox(width: Insets.sm),
                Tooltip(
                  message: reviewed
                      ? 'Today is reviewed. Open it to change the review.'
                      : 'Look back on today: wins, blockers, a rating, and '
                            'carrying unfinished tasks to tomorrow',
                  child: OutlinedButton.icon(
                    key: const Key('day-review-button'),
                    onPressed: () => showReviewDaySheet(context),
                    icon: Icon(
                      reviewed
                          ? Icons.check_circle_rounded
                          : Icons.nightlight_round,
                      size: 18,
                      color: reviewed ? AppPalette.success : null,
                    ),
                    label: Text(
                      !reviewed
                          ? 'Review day'
                          : rating == null
                          ? 'Reviewed'
                          : 'Reviewed · ${ratingLabel(rating)} $rating/5',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
