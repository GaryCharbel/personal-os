import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/features/finance/application/finance_summary.dart';
import 'package:personal_os/features/finance/application/finance_summary_providers.dart';

void main() {
  ProviderContainer at(DateTime today) {
    final c = ProviderContainer(
      overrides: [todayProvider.overrideWithValue(today)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('six months ending with the app day\'s month until another is '
      'picked', () {
    final c = at(DateTime(2026, 12, 31));
    expect(c.read(financeSummaryPeriodProvider), SummaryPeriod.six);
    expect(c.read(financeSummaryWindowProvider).range, (
      from: '2026-07-01',
      to: '2027-01-01',
    ));
    c.read(financeSummaryPeriodProvider.notifier).set(SummaryPeriod.three);
    expect(c.read(financeSummaryWindowProvider).range, (
      from: '2026-10-01',
      to: '2027-01-01',
    ));
  });

  test('on a new year\'s first day the window moves into the new year', () {
    final c = at(DateTime(2027, 1, 1));
    c.read(financeSummaryPeriodProvider.notifier).set(SummaryPeriod.twelve);
    final w = c.read(financeSummaryWindowProvider);
    expect(w.fromMonth, DateTime(2026, 2));
    expect(w.range, (from: '2026-02-01', to: '2027-02-01'));
  });
}
