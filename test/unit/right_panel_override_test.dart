import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';

void main() {
  test('a screen only clears the panel content it put there', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final panel = container.read(rightPanelOverrideProvider.notifier);
    const mine = Text('tasks');
    const theirs = Text('calendar');

    panel.show(mine);
    panel.show(theirs); // the next screen took over
    panel.clearIf(mine); // the old screen leaves
    expect(container.read(rightPanelOverrideProvider), same(theirs));

    panel.clearIf(theirs);
    expect(container.read(rightPanelOverrideProvider), isNull);
  });

  test('changes after shutdown are ignored', () {
    final container = ProviderContainer();
    final panel = container.read(rightPanelOverrideProvider.notifier);
    container.dispose();
    expect(() => panel.show(const Text('late')), returnsNormally);
    expect(() => panel.clearIf(const Text('late')), returnsNormally);
  });
}
