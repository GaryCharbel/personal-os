import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/finance.dart';
import '../application/finance_actions.dart';
import 'transaction_editor.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Income and expenses, one month at a time: the month's figures per
/// currency (never converted or added across currencies) and what came in
/// and went out, by day. Follows the Work/Personal view.
class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  /// The page itself: the keyboard comes back here after a row is
  /// deleted, so N and Page Up / Page Down keep working.
  final _pageFocus = FocusNode(debugLabel: 'finance-page');

  @override
  void dispose() {
    _pageFocus.dispose();
    super.dispose();
  }

  /// A new transaction: on today when this month is shown, else on the
  /// shown month's first day (not off-screen today).
  void _add() {
    final month = ref.read(financeMonthProvider);
    final today = ref.read(todayProvider);
    showTransactionEditor(
      context,
      day: isSameMonth(month, today) ? today : month,
    );
  }

  @override
  Widget build(BuildContext context) {
    final month = ref.watch(financeMonthProvider);
    final paging = ref.read(financeMonthProvider.notifier);
    final today = ref.watch(todayProvider);
    final thisMonth = isSameMonth(month, today);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): _add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _add,
        const SingleActivator(LogicalKeyboardKey.pageUp): paging.previous,
        const SingleActivator(LogicalKeyboardKey.pageDown): paging.next,
        const SingleActivator(LogicalKeyboardKey.home): paging.thisMonth,
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Finance',
              info:
                  'Income and expenses for the month, by day. Each currency '
                  'is added up on its own and never converted. Follows the '
                  'Work/Personal view. N adds one; Enter on a row changes '
                  'it, Delete removes it (with Undo). Page Up / Page Down '
                  'move a month, Home comes back to this month.',
              actions: [
                Tooltip(
                  message: 'Back to this month (Home)',
                  child: OutlinedButton(
                    key: const Key('finance-this-month'),
                    onPressed: thisMonth ? null : paging.thisMonth,
                    child: const Text('This month'),
                  ),
                ),
                Tooltip(
                  message: 'New transaction (N)',
                  child: FilledButton.icon(
                    key: const Key('finance-new'),
                    onPressed: _add,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New transaction'),
                  ),
                ),
              ],
              bottom: Row(
                children: [
                  IconButton(
                    key: const Key('finance-previous'),
                    tooltip: 'Previous month (Page Up)',
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: paging.previous,
                  ),
                  IconButton(
                    key: const Key('finance-next'),
                    tooltip: 'Next month (Page Down)',
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: paging.next,
                  ),
                  const SizedBox(width: Insets.sm),
                  Expanded(
                    child: Text(
                      DateFormat('MMMM yyyy').format(month),
                      key: const Key('finance-month'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _Body(onRowDeleted: _pageFocus.requestFocus)),
          ],
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.onRowDeleted});

  final VoidCallback onRowDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(financeSummaryProvider);
    final transactions = ref.watch(financeTransactionsProvider);
    void retry() {
      ref.invalidate(financeSummaryProvider);
      ref.invalidate(financeTransactionsProvider);
    }

    // The figures and the list come from the same rows: one waits for
    // the other, so the page never shows totals without their entries.
    final error = summary.error ?? transactions.error;
    if (error != null) {
      return ErrorState(
        error: error,
        what: "Couldn't load your transactions.",
        onRetry: retry,
      );
    }
    final rows = summary.value;
    final list = transactions.value;
    if (rows == null || list == null) return const LoadingState();
    final groups = groupByDay(list);
    final several = rows.length > 1;
    return ListView(
      key: const Key('finance-list'),
      padding: const EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.xxl),
      children: [
        for (final r in rows) ...[
          _SummaryRow(summary: r, showCode: several),
          const SizedBox(height: Insets.md),
        ],
        const SizedBox(height: Insets.sm),
        if (groups.isEmpty)
          const GlassCard(
            child: EmptyState(
              key: Key('finance-empty'),
              compact: true,
              icon: Icons.account_balance_wallet_outlined,
              title: 'Nothing this month',
              message:
                  'Add what came in or went out with N. Other months are '
                  'a Page Up or Page Down away.',
            ),
          )
        else
          for (final g in groups) ...[
            _DayCard(group: g, onRowDeleted: onRowDeleted),
            const SizedBox(height: Insets.md),
          ],
      ],
    );
  }
}

/// One currency's month: Income, Expenses and Net, side by side.
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.summary, required this.showCode});

  final CurrencySummary summary;

  /// With several currencies, each tile names its currency.
  final bool showCode;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final code = s.currency;
    String label(String what) => showCode ? '$what · $code' : what;
    return Row(
      key: ValueKey('finance-summary-$code'),
      children: [
        Expanded(
          child: StatTile(
            key: ValueKey('finance-income-$code'),
            label: label('Income'),
            value: formatAmount(s.income, code),
            icon: Icons.north_east_rounded,
            color: AppPalette.success,
          ),
        ),
        const SizedBox(width: Insets.md),
        Expanded(
          child: StatTile(
            key: ValueKey('finance-expenses-$code'),
            label: label('Expenses'),
            value: formatAmount(s.expenses, code),
            icon: Icons.south_east_rounded,
            color: AppPalette.danger,
          ),
        ),
        const SizedBox(width: Insets.md),
        Expanded(
          child: StatTile(
            key: ValueKey('finance-net-$code'),
            label: label('Net'),
            value: formatAmount(s.net, code),
            icon: Icons.balance_rounded,
            color: s.net < 0 ? AppPalette.warning : AppPalette.blue,
          ),
        ),
      ],
    );
  }
}

/// One day of the list and its transactions.
class _DayCard extends ConsumerWidget {
  const _DayCard({required this.group, required this.onRowDeleted});

  final DayGroup group;
  final VoidCallback onRowDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final today = ref.watch(todayProvider);
    final day = parseDayKey(group.day);
    final title = day.isSameDay(today)
        ? 'Today'
        : day.isSameDay(today.addDays(-1))
        ? 'Yesterday'
        : DateFormat('EEEE d MMMM').format(day);
    return GlassCard(
      key: ValueKey('finance-day-${group.day}'),
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.md,
        Insets.sm,
        Insets.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Insets.xs),
            child: Text(
              title,
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
              ),
            ),
          ),
          for (final t in group.items)
            _TransactionRow(transaction: t, onDeleted: onRowDeleted),
        ],
      ),
    );
  }
}

/// One transaction: what it was for, its side when both are shown, and
/// the amount. Click or Enter changes it; Delete removes it.
class _TransactionRow extends ConsumerStatefulWidget {
  const _TransactionRow({required this.transaction, required this.onDeleted});

  final MoneyTransaction transaction;

  /// After the keyboard deleted it: where the focus goes next.
  final VoidCallback onDeleted;

  @override
  ConsumerState<_TransactionRow> createState() => _TransactionRowState();
}

class _TransactionRowState extends ConsumerState<_TransactionRow> {
  bool _focused = false;

  void _edit() =>
      showTransactionEditor(context, transaction: widget.transaction);

  void _delete({bool fromKeyboard = false}) {
    final actions = FinanceActions.of(context);
    if (fromKeyboard) widget.onDeleted();
    actions.delete(widget.transaction);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final t = widget.transaction;
    final income = t.direction == MoneyDirection.income;
    final bothSides = ref.watch(environmentFilterProvider).environment == null;
    final amount = formatAmount(
      income ? t.amountMinor : -t.amountMinor,
      t.currency,
    );
    final shown = income ? '+$amount' : amount;
    final color = income ? AppPalette.success : AppPalette.danger;
    return Padding(
      key: ValueKey('finance-tx-${t.id}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.delete): () =>
                    _delete(fromKeyboard: true),
              },
              child: Semantics(
                button: true,
                label: '${t.direction.label} $shown, ${t.category}',
                child: InkWell(
                  key: ValueKey('finance-edit-${t.id}'),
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
                          icon: income
                              ? Icons.north_east_rounded
                              : Icons.south_east_rounded,
                          color: color,
                          size: 30,
                        ),
                        const SizedBox(width: Insets.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.category,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: g.textPrimary,
                                ),
                              ),
                              if (t.description.isNotEmpty)
                                Tooltip(
                                  message: t.description,
                                  waitDuration: const Duration(
                                    milliseconds: 500,
                                  ),
                                  child: Text(
                                    t.description,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.labelMedium?.copyWith(
                                      color: g.textSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (bothSides) ...[
                          const SizedBox(width: Insets.sm),
                          Pill(
                            label: t.environment.label,
                            color: AppPalette.environment(t.environment),
                          ),
                        ],
                        const SizedBox(width: Insets.md),
                        // Room for the largest amount; past that it shrinks
                        // rather than pushing the row off the card.
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              shown,
                              key: ValueKey('finance-amount-${t.id}'),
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
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: ValueKey('finance-delete-${t.id}'),
            tooltip: 'Delete (Delete)',
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: _delete,
          ),
        ],
      ),
    );
  }
}
