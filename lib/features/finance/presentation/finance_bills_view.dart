import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/bill_actions.dart';
import '../application/bills.dart';
import 'bill_editor.dart';

const _tabular = [FontFeature.tabularFigures()];

/// One payment per press, across the whole list: while a Mark paid is
/// being recorded, and for a moment after one was (a double click, or a
/// row that moved up under the pointer), further presses on any bill are
/// ignored. Each recorded payment keeps its own toast and Undo this way.
class _PayGate {
  _PayGate(this._onPaid);

  /// Longer than a double click (Windows' default is 500 ms), with a
  /// margin.
  static const quiet = Duration(milliseconds: 700);

  final void Function(String id) _onPaid;
  bool _busy = false;
  Timer? _quiet;

  /// Whether a press may record a payment now; if so, the gate is held
  /// until [end].
  bool begin() {
    if (_busy || _quiet != null) return false;
    _busy = true;
    return true;
  }

  /// The press for bill [id] is done; [paid] when it recorded a payment.
  void end(String id, {required bool paid}) {
    _busy = false;
    if (!paid) return;
    _quiet = Timer(quiet, () => _quiet = null);
    _onPaid(id);
  }

  void dispose() => _quiet?.cancel();
}

/// The Finance page's Bills view: bills and income that repeat, what is
/// due in the next 30 days per side and currency (never converted or
/// added together), and Mark paid, which records a payment on the bill's
/// due day. Follows the Work/Personal view.
///
/// Keys: N (or Ctrl+N) adds a bill; on a row, Enter changes it and Delete
/// removes it (with Undo). Page Up, Page Down and Home, which move the
/// Month view's month, do nothing here.
class FinanceBillsView extends ConsumerStatefulWidget {
  const FinanceBillsView({super.key, this.viewSwitch});

  /// The page's view switch, shown with the header's actions.
  final Widget? viewSwitch;

  @override
  ConsumerState<FinanceBillsView> createState() => _FinanceBillsViewState();
}

class _FinanceBillsViewState extends ConsumerState<FinanceBillsView> {
  /// The page itself: the keyboard comes back here after a row is deleted
  /// or paused, so N keeps working.
  final _pageFocus = FocusNode(debugLabel: 'finance-bills-page');

  /// Each bill's Mark paid button, kept here so the keyboard can go back
  /// to it after paying moves the bill to another group.
  final _payFocus = <String, FocusNode>{};

  /// The bill just paid: its button gets the keyboard once the list shows
  /// where the bill moved.
  String? _refocus;

  late final _gate = _PayGate(_paid);

  FocusNode _payNode(String id) =>
      _payFocus[id] ??= FocusNode(debugLabel: 'bill-pay-$id');

  @override
  void dispose() {
    _pageFocus.dispose();
    _gate.dispose();
    for (final n in _payFocus.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _add() => showBillEditor(context);

  /// After Mark paid: the keyboard stays on that bill's button (or comes
  /// back to the page when the button is gone).
  void _paid(String id) {
    _refocus = id;
    _focusPaid();
  }

  void _focusPaid() {
    final id = _refocus;
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = _payFocus[id];
      if (node != null && node.context != null) {
        node.requestFocus();
      } else {
        _pageFocus.requestFocus();
      }
    });
  }

  /// Forgets the buttons of bills no longer listed.
  void _prune(BillsOverview o) {
    final shown = {
      for (final l in [o.overdue, o.dueToday, o.upcoming, o.later])
        for (final d in l) d.bill.id,
    };
    for (final id in _payFocus.keys.toList()) {
      if (!shown.contains(id)) _payFocus.remove(id)!.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(billsOverviewProvider, (_, next) {
      if (next.value case final o?) {
        // The list moved the bill just paid: give its button the keyboard
        // again, then forget it.
        if (_refocus != null) {
          _focusPaid();
          WidgetsBinding.instance.addPostFrameCallback((_) => _refocus = null);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _prune(o);
        });
      }
    });
    final side = ref.watch(environmentFilterProvider).environment;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): _add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _add,
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        child: Column(
          key: const Key('finance-bills-view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: side == null ? 'Finance' : 'Finance · ${side.label}',
              info:
                  'Bills and income that repeat. Mark paid records the '
                  'payment as a transaction on the bill’s due day (not '
                  'today), so it shows in the Month view and the Summary, '
                  'and moves the bill to its next date. Deleting that '
                  'transaction later doesn’t move the bill back. Each '
                  'currency is added up on its own and Work and Personal are '
                  'never added together. N adds a bill; Enter on a row '
                  'changes it, Delete removes it (Undo brings it back).',
              actions: [
                Tooltip(
                  message: 'New bill (N)',
                  child: FilledButton.icon(
                    key: const Key('bills-new'),
                    onPressed: _add,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New bill'),
                  ),
                ),
                ?widget.viewSwitch,
              ],
            ),
            Expanded(
              child: _Body(
                payNode: _payNode,
                gate: _gate,
                onLeft: _pageFocus.requestFocus,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({
    required this.payNode,
    required this.gate,
    required this.onLeft,
  });

  final FocusNode Function(String id) payNode;
  final _PayGate gate;

  /// A row the keyboard was on went away (deleted, paused, resumed).
  final VoidCallback onLeft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(billsOverviewProvider);
    if (overview.hasError) {
      return ErrorState(
        key: const Key('bills-error'),
        error: overview.error!,
        what: 'Couldn’t load your bills.',
        onRetry: () => ref.invalidate(billsOverviewProvider),
      );
    }
    final o = overview.value;
    if (o == null) return const LoadingState();
    const padding = EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.xxl);
    final nothing = [
      o.overdue,
      o.dueToday,
      o.upcoming,
      o.later,
    ].every((l) => l.isEmpty);
    if (nothing && o.paused.isEmpty) {
      return ListView(
        key: const Key('bills-list'),
        padding: padding,
        children: const [
          GlassCard(
            child: EmptyState(
              key: Key('bills-empty'),
              compact: true,
              icon: Icons.receipt_long_rounded,
              title: 'No bills yet',
              message:
                  'Add rent, internet or anything paid on a schedule with N '
                  'or New bill. Mark paid then records each payment in the '
                  'Month view.',
            ),
          ),
        ],
      );
    }
    Widget group(String key, String title, String info, List<DueBill> items) =>
        Padding(
          padding: const EdgeInsets.only(top: Insets.lg),
          child: SectionCard(
            key: ValueKey('bills-group-$key'),
            title: '$title · ${items.length}',
            info: info,
            padding: const EdgeInsets.fromLTRB(
              Insets.lg,
              Insets.md,
              Insets.sm,
              Insets.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final d in items)
                  _BillRow(
                    bill: d.bill,
                    due: d,
                    payNode: payNode(d.bill.id),
                    gate: gate,
                    onLeft: onLeft,
                  ),
              ],
            ),
          ),
        );
    return ListView(
      key: const Key('bills-list'),
      padding: padding,
      children: [
        _TotalsCard(totals: o.totals),
        if (o.overdue.isNotEmpty)
          group(
            'overdue',
            'Overdue',
            'Bills whose due date has passed without Mark paid, the longest '
                'overdue first. Mark paid records one payment at a time, on '
                'its own due day: a bill several payments behind needs one '
                'Mark paid for each.',
            o.overdue,
          ),
        if (o.dueToday.isNotEmpty)
          group('today', 'Due today', 'Bills due today.', o.dueToday),
        if (o.upcoming.isNotEmpty)
          group(
            'upcoming',
            'Next $billWindowDays days',
            'Bills due from tomorrow to $billWindowDays days ahead, the '
                'soonest first.',
            o.upcoming,
          ),
        if (o.later.isNotEmpty)
          group(
            'later',
            'Later',
            'Bills next due more than $billWindowDays days ahead.',
            o.later,
          ),
        if (o.paused.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Insets.lg),
            child: SectionCard(
              key: const ValueKey('bills-group-paused'),
              title: 'Paused · ${o.paused.length}',
              info:
                  'Paused bills aren’t due and aren’t counted. Resuming '
                  'moves it to its next date from today; anything due before '
                  'that is not counted.',
              padding: const EdgeInsets.fromLTRB(
                Insets.lg,
                Insets.md,
                Insets.sm,
                Insets.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final b in o.paused)
                    _BillRow(
                      bill: b,
                      due: null,
                      payNode: null,
                      gate: gate,
                      onLeft: onLeft,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// What is due in the window, one tile per side, currency and direction:
/// never added together.
class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});

  final List<BillTotal> totals;

  static String _label(BillTotal t) =>
      '${t.direction == MoneyDirection.income ? 'To receive' : 'To pay'} · '
      '${t.environment.label} · ${t.currency}';

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      key: const Key('bills-totals'),
      title: 'Due in $billWindowDays days',
      info:
          'What falls due from today to $billWindowDays days ahead, overdue '
          'payments included and every payment counted (a weekly bill four '
          'or five times). One figure per side and currency: never '
          'converted, and Work and Personal never added together, also when '
          'both are shown. Paused bills aren’t counted.',
      child: totals.isEmpty
          ? Text(
              'Nothing due in the next $billWindowDays days.',
              key: const Key('bills-totals-none'),
              style: context.text.bodyLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: context.glass.textPrimary,
              ),
            )
          : LayoutBuilder(
              builder: (context, c) {
                // As many tiles a row as fit whole labels, at least 220
                // wide; a tile never gets narrower than its label needs
                // unless the card itself is narrower.
                final min = math.min(
                  c.maxWidth,
                  math.max(
                    220.0,
                    StatTile.minWidthFor(context, totals.map(_label)),
                  ),
                );
                final perRow = math.max(
                  1,
                  math.min(
                    totals.length,
                    ((c.maxWidth + Insets.md) / (min + Insets.md)).floor(),
                  ),
                );
                final width = (c.maxWidth - Insets.md * (perRow - 1)) / perRow;
                return Wrap(
                  spacing: Insets.md,
                  runSpacing: Insets.md,
                  children: [
                    for (final t in totals)
                      SizedBox(
                        width: width,
                        child: StatTile(
                          key: ValueKey(
                            'bills-total-${t.environment.name}-'
                            '${t.currency}-${t.direction.name}',
                          ),
                          label: _label(t),
                          value: formatAmount(t.totalMinor, t.currency),
                          icon: t.direction == MoneyDirection.income
                              ? Icons.north_east_rounded
                              : Icons.receipt_long_rounded,
                          color: t.direction == MoneyDirection.income
                              ? AppPalette.success
                              : AppPalette.danger,
                          footnote: t.payments == 1
                              ? '1 payment'
                              : '${t.payments} payments',
                          shrinkFigure: true,
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

/// One bill: its name, category and how often, the side when both are
/// shown, the amount and when it is due in words. Click or Enter changes
/// it, Delete removes it; Mark paid records one payment; the menu pauses,
/// resumes or deletes it.
class _BillRow extends ConsumerStatefulWidget {
  const _BillRow({
    required this.bill,
    required this.due,
    required this.payNode,
    required this.gate,
    required this.onLeft,
  });

  final RecurringItem bill;

  /// When it is due; null for a paused bill.
  final DueBill? due;

  /// Its Mark paid button's focus (null when paused: it has none).
  final FocusNode? payNode;
  final _PayGate gate;
  final VoidCallback onLeft;

  @override
  ConsumerState<_BillRow> createState() => _BillRowState();
}

enum _Menu { edit, pause, resume, delete }

class _BillRowState extends ConsumerState<_BillRow> {
  bool _focused = false;
  bool _paying = false;

  void _edit() => showBillEditor(context, bill: widget.bill);

  /// Asks first, then deletes (with Undo). Asked only until the Archive
  /// lists deleted bills (slice A1): then a deleted bill can be restored
  /// later and this confirmation goes away.
  Future<void> _delete() async {
    final actions = BillActions.of(context);
    final onLeft = widget.onLeft;
    final b = widget.bill;
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('bill-delete-dialog'),
        title: Text('Delete ${b.name}?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            '${b.name} and its schedule are removed. Payments already '
            'recorded stay in the Month view. You can undo right after, '
            'but once that message is gone the bill can’t be restored.',
          ),
        ),
        actions: [
          // The safe choice has the keyboard: Enter keeps the bill.
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppPalette.dangerFill,
              foregroundColor: AppPalette.onDanger,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    onLeft();
    await actions.delete(b);
  }

  Future<void> _pay() async {
    final gate = widget.gate;
    if (_paying || !gate.begin()) return;
    final actions = BillActions.of(context);
    final id = widget.bill.id;
    setState(() => _paying = true);
    var paid = false;
    try {
      paid = await actions.markPaid(widget.bill);
    } finally {
      gate.end(id, paid: paid);
      if (mounted) setState(() => _paying = false);
    }
  }

  /// A held Enter or Space repeats: only the first press counts.
  static KeyEventResult _noRepeats(FocusNode _, KeyEvent e) =>
      e is KeyRepeatEvent ? KeyEventResult.handled : KeyEventResult.ignored;

  void _menu(_Menu m) {
    final actions = BillActions.of(context);
    switch (m) {
      case _Menu.edit:
        _edit();
      case _Menu.pause || _Menu.resume:
        widget.onLeft();
        actions.setActive(widget.bill, m == _Menu.resume);
      case _Menu.delete:
        _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final b = widget.bill;
    final due = widget.due;
    final today = ref.watch(todayProvider);
    final bothSides = ref.watch(environmentFilterProvider).environment == null;
    final income = b.direction == MoneyDirection.income;
    final overdue = due != null && due.daysAway < 0;
    final amount = formatAmount(b.amountMinor, b.currency);
    final danger = AppPalette.dangerText(isDark: g.isDark);
    final words = due == null ? 'paused' : dueWords(due.due, today);
    final missed = due != null && due.missed > 1
        ? '${due.missed} payments missed'
        : null;
    final when = due == null ? null : billDate(due.due, today);
    final how = billRepeatWords(b.recurrence);
    final iconColor = overdue
        ? AppPalette.danger
        : income
        ? AppPalette.success
        : g.accent;
    final payTip = due == null
        ? ''
        : due.missed > 1
        ? 'Record the payment due $when (the oldest of ${due.missed} '
              'missed) on that day. Mark paid again for each of the others.'
        : 'Record this payment on its due day, $when, and move '
              '${b.name} to its next date.';
    return Padding(
      key: ValueKey('bill-${b.id}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: LayoutBuilder(
        builder: (context, c) {
          // A narrow row (a small window with large text) keeps Mark paid
          // as an icon with its tooltip.
          final compact =
              c.maxWidth < MediaQuery.textScalerOf(context).scale(600);
          return Row(
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.delete): _delete,
                  },
                  child: Semantics(
                    button: true,
                    label:
                        '${b.name}, $amount, $how, '
                        '${due == null ? 'paused' : '$words, $when'}'
                        '${missed == null ? '' : ', $missed'}'
                        '${bothSides ? ', ${b.environment.label}' : ''}',
                    excludeSemantics: true,
                    child: InkWell(
                      key: ValueKey('bill-edit-${b.id}'),
                      borderRadius: BorderRadius.circular(Radii.sm),
                      // The focus shows as an outline, not a fill.
                      focusColor: Colors.transparent,
                      onFocusChange: (v) => setState(() => _focused = v),
                      onTap: _edit,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Insets.sm,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Radii.sm),
                          border: Border.all(
                            width: 2,
                            color: _focused ? g.accent : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          children: [
                            IconChip(
                              icon: due == null
                                  ? Icons.pause_rounded
                                  : overdue
                                  ? Icons.warning_amber_rounded
                                  : income
                                  ? Icons.north_east_rounded
                                  : Icons.receipt_long_rounded,
                              color: due == null ? g.textSecondary : iconColor,
                              size: 30,
                            ),
                            const SizedBox(width: Insets.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.name,
                                    key: ValueKey('bill-name-${b.id}'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: g.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Flexible(
                                        flex: 3,
                                        child: Text(
                                          [
                                            b.category,
                                            how,
                                            if (b.isSubscription)
                                              'subscription',
                                          ].join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.text.labelMedium
                                              ?.copyWith(
                                                color: g.textSecondary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      if (bothSides) ...[
                                        const SizedBox(width: Insets.sm),
                                        // In a very narrow row the side
                                        // shortens too, never past the edge.
                                        Flexible(
                                          child: Pill(
                                            label: b.environment.label,
                                            color: AppPalette.environment(
                                              b.environment,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: Insets.md),
                            // The amount and when, right-aligned; room for
                            // the largest amount, past that it shrinks.
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: math.min(240, c.maxWidth * 0.3),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      income ? '+$amount' : amount,
                                      key: ValueKey('bill-amount-${b.id}'),
                                      maxLines: 1,
                                      style: context.text.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: _tabular,
                                        color: income
                                            ? AppPalette.success
                                            : g.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    when == null ? words : '$words · $when',
                                    key: ValueKey('bill-due-${b.id}'),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.end,
                                    style: context.text.labelMedium?.copyWith(
                                      fontWeight: overdue
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: overdue ? danger : g.textSecondary,
                                    ),
                                  ),
                                  // Several behind: how many, on a line of
                                  // its own (each is paid on its own).
                                  if (missed != null)
                                    Text(
                                      missed,
                                      key: ValueKey('bill-missed-${b.id}'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.end,
                                      style: context.text.labelMedium?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: danger,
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
                ),
              ),
              const SizedBox(width: Insets.sm),
              if (due != null)
                Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _noRepeats,
                  child: compact
                      ? IconButton(
                          key: ValueKey('bill-pay-${b.id}'),
                          focusNode: widget.payNode,
                          tooltip: 'Mark paid: $payTip',
                          icon: const Icon(Icons.task_alt_rounded, size: 20),
                          onPressed: _paying ? null : _pay,
                        )
                      : Tooltip(
                          message: payTip,
                          child: OutlinedButton.icon(
                            key: ValueKey('bill-pay-${b.id}'),
                            focusNode: widget.payNode,
                            onPressed: _paying ? null : _pay,
                            icon: const Icon(Icons.task_alt_rounded, size: 18),
                            label: Text(income ? 'Mark received' : 'Mark paid'),
                          ),
                        ),
                ),
              PopupMenuButton<_Menu>(
                key: ValueKey('bill-menu-${b.id}'),
                tooltip: 'More for ${b.name}: edit, pause, delete',
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onSelected: _menu,
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    key: Key('bill-menu-edit'),
                    value: _Menu.edit,
                    child: Text('Edit (Enter)'),
                  ),
                  if (due == null)
                    const PopupMenuItem(
                      key: Key('bill-menu-resume'),
                      value: _Menu.resume,
                      child: Text('Resume'),
                    )
                  else
                    const PopupMenuItem(
                      key: Key('bill-menu-pause'),
                      value: _Menu.pause,
                      child: Text('Pause'),
                    ),
                  const PopupMenuItem(
                    key: Key('bill-menu-delete'),
                    value: _Menu.delete,
                    child: Text('Delete (Delete)'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
