import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/common.dart';
import '../application/finance_view.dart';
import 'finance_bills_view.dart';
import 'finance_month_view.dart';
import 'finance_summary_view.dart';

/// The Finance page: hosts the view switch and the view picked. Each view
/// is its own widget and file, and builds its whole page (header, keys,
/// body) with the switch among its header's actions.
class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  /// Keeps the switch (and the keyboard on it) the same widget when the
  /// view under it changes, so the arrows go on switching.
  final _switchKey = GlobalKey(debugLabel: 'finance-view-switch');

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(financeViewProvider);
    // Only views that exist are offered; with one there is nothing to
    // switch.
    final viewSwitch = FinanceView.values.length < 2
        ? null
        : KeyedSubtree(
            key: _switchKey,
            child: SegmentToggle<FinanceView>(
              key: const Key('finance-view'),
              value: view,
              onChanged: ref.read(financeViewProvider.notifier).set,
              options: [
                for (final v in FinanceView.values)
                  SegmentOption(v, v.label, tooltip: v.tooltip),
              ],
            ),
          );
    return switch (view) {
      FinanceView.month => FinanceMonthView(viewSwitch: viewSwitch),
      FinanceView.bills => FinanceBillsView(viewSwitch: viewSwitch),
      FinanceView.summary => FinanceSummaryView(viewSwitch: viewSwitch),
    };
  }
}
