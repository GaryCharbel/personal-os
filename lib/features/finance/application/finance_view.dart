import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The ways the Finance page can be looked at, in the order its view
/// switch shows them. Only views that exist are listed: a new view is a
/// line here and its own file in `presentation/`, shown by the page's
/// switch (the compiler points at the one place that picks its widget).
enum FinanceView {
  month('Month', 'One month by day: add, change and remove entries'),
  bills('Bills', 'Bills that repeat: what is due and Mark paid'),
  summary('Summary', 'The last months: trend and top spending categories');

  const FinanceView(this.label, this.tooltip);

  /// As the switch shows it.
  final String label;

  /// What the view shows, on hover over its segment.
  final String tooltip;
}

/// The Finance view picked: Month until another is, then that one for the
/// rest of the session (like the Tasks views).
class FinanceViewController extends Notifier<FinanceView> {
  @override
  FinanceView build() => FinanceView.month;

  void set(FinanceView view) => state = view;
}

final financeViewProvider =
    NotifierProvider<FinanceViewController, FinanceView>(
      FinanceViewController.new,
    );
