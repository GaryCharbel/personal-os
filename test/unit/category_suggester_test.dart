import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/category_suggester.dart';

void main() {
  const usage = [
    CategoryUsage('Bills', 4),
    CategoryUsage('Development', 6, projectId: 'acme'),
    CategoryUsage('Design', 2, projectId: 'acme'),
    CategoryUsage('Errands', 3),
    CategoryUsage('Client calls', 1),
  ];

  String? suggest(String title, {String? projectId}) =>
      suggestCategory(title: title, projectId: projectId, usage: usage);

  test("a matched project suggests its tasks' most used category", () {
    expect(suggest('Finish landing page', projectId: 'acme'), 'Development');
  });

  test('a category named in the title, ignoring case and plural', () {
    expect(suggest('Pay electricity bill'), 'Bills');
    expect(suggest('BILLS for december'), 'Bills');
    expect(suggest('run errand at the bank'), 'Errands');
  });

  test('multi-word categories match as a phrase', () {
    expect(suggest('Schedule client calls for Monday'), 'Client calls');
    expect(suggest('Call the client'), isNull);
  });

  test('nothing fits: no suggestion (never invented)', () {
    expect(suggest('Buy flowers'), isNull);
    expect(suggest('Buy flowers', projectId: 'unknown'), isNull);
    expect(suggestCategory(title: 'Pay bill', usage: const []), isNull);
  });

  test('short words are not de-pluralised into false matches', () {
    expect(
      suggestCategory(title: 'bus pass', usage: const [CategoryUsage('Bu', 1)]),
      isNull,
    );
  });
}
