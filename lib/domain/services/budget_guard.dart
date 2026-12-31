/// The spend guard every request to Claude passes before it's sent: from
/// this month's spend, what's reserved for requests still running and the
/// worst case of the next one, it allows the request, allows it with a
/// warning, or refuses it with a reason the user can act on.
library;

import '../models/ai_limits.dart';
import 'ai_cost.dart';
import 'day_arithmetic.dart';

/// The calendar month [now] falls in, as local instants: from midnight on
/// the 1st (inclusive) to midnight on the next month's 1st (exclusive).
/// Built from wall-clock fields, never by adding hours, so a month that
/// starts on a daylight-saving change still starts at that day's first
/// instant.
(DateTime from, DateTime to) spendMonth(
  DateTime now, {
  WallClock local = DateTime.new,
}) => (local(now.year, now.month, 1), local(now.year, now.month + 1, 1));

enum BudgetVerdict { allowed, warn, refused }

enum BudgetRefusal {
  /// Anthropic refused an earlier request over billing; nothing is sent
  /// until AI is turned back on.
  billingLocked,

  /// This month's spend (reserved requests included) is at the limit.
  limitReached,

  /// The next request's worst case would take spend past the limit.
  wouldExceed,
}

/// The guard's answer, with [message] to show for a warning or a refusal.
class BudgetCheck {
  const BudgetCheck._(this.verdict, {this.refusal, this.message});

  final BudgetVerdict verdict;
  final BudgetRefusal? refusal;
  final String? message;

  bool get allowed => verdict != BudgetVerdict.refused;
}

/// Whether a request whose worst case is [nextCostMicros] may be sent,
/// given [spentMicros] settled this month, [pendingMicros] reserved for
/// requests still running (or never finished), and [limits]. Landing
/// exactly on the stop amount is allowed; a micro-dollar past it isn't.
/// [now] says which month it is (for the reset day); [dayFirst] how that
/// day is written.
BudgetCheck checkBudget({
  required int spentMicros,
  required int pendingMicros,
  required int nextCostMicros,
  required AiLimits limits,
  required DateTime now,
  bool billingLocked = false,
  bool dayFirst = true,
  WallClock local = DateTime.new,
}) {
  if (billingLocked) {
    return const BudgetCheck._(
      BudgetVerdict.refused,
      refusal: BudgetRefusal.billingLocked,
      message:
          'AI is paused because Anthropic refused a request over billing or '
          'a spend limit. Check your credit and limits in the Claude Console, '
          'then turn AI back on in Settings › AI.',
    );
  }
  final used = _sum(spentMicros, pendingMicros);
  final projected = _sum(used, nextCostMicros);
  final stop = limits.stopMicros;
  final limit = formatUsd(limits.stopAtCents);
  final (_, monthEnd) = spendMonth(now, local: local);
  final resets = resetDayLabel(monthEnd, dayFirst: dayFirst);
  final raise = limits.stopAtCents < aiStopCapCents
      ? ' To keep going sooner, raise the limit in Settings › AI (up to '
            '${formatUsd(aiStopCapCents)}).'
      : '';
  if (used >= stop) {
    return BudgetCheck._(
      BudgetVerdict.refused,
      refusal: BudgetRefusal.limitReached,
      message:
          "This month's AI spend has reached the $limit limit. It resets on "
          '$resets.$raise',
    );
  }
  if (projected > stop) {
    return BudgetCheck._(
      BudgetVerdict.refused,
      refusal: BudgetRefusal.wouldExceed,
      message:
          'This request could cost up to ${formatUsd(centsUp(nextCostMicros))}, '
          "which could take this month's AI spend past the $limit limit "
          '(${formatUsd(centsUp(used))} used so far). Lower Max reply length '
          'or choose a cheaper model in Settings › AI, or wait until '
          '$resets.',
    );
  }
  if (projected >= limits.warnMicros) {
    return BudgetCheck._(
      BudgetVerdict.warn,
      message:
          "This month's AI spend is ${formatUsd(centsUp(used))}, near the "
          '$limit limit (warning at ${formatUsd(limits.warnAtCents)}). '
          'Requests stop at $limit; the total resets on $resets.',
    );
  }
  return const BudgetCheck._(BudgetVerdict.allowed);
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// [day] as "1 February" (or "February 1" when not [dayFirst]).
String resetDayLabel(DateTime day, {bool dayFirst = true}) {
  final month = _months[day.month - 1];
  return dayFirst ? '${day.day} $month' : '$month ${day.day}';
}

int _sum(int a, int b) {
  final x = a < 0 ? 0 : a;
  final y = b < 0 ? 0 : b;
  return x > maxCostMicros * 8 - y ? maxCostMicros * 8 : x + y;
}
