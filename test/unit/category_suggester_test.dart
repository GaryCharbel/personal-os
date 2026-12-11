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

  test('a category named in the title beats the project', () {
    expect(suggest('Pay the bills', projectId: 'acme'), 'Bills');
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

  group('review regressions', () {
    test("punctuation in categories (R&D, Sales/Leads, Mom's)", () {
      const u = [
        CategoryUsage('R&D', 1),
        CategoryUsage('Sales/Leads', 1),
        CategoryUsage("Mom's", 1),
      ];
      String? s(String t) => suggestCategory(title: t, usage: u);
      expect(s('R&D budget review'), 'R&D');
      expect(s('new sales leads from expo'), 'Sales/Leads');
      expect(s("Pick up mom's prescription"), "Mom's");
    });

    test('Arabic and accented names', () {
      const u = [CategoryUsage('فواتير', 1), CategoryUsage('Café', 1)];
      String? s(String t) => suggestCategory(title: t, usage: u);
      expect(s('دفع فواتير الكهرباء'), 'فواتير');
      expect(s('Meet at the café downtown'), 'Café');
    });

    test('case variants are one category; ties go alphabetically', () {
      expect(
        suggestCategory(
          title: 'bills and bills',
          usage: const [CategoryUsage('bills', 1), CategoryUsage('Bills', 3)],
        ),
        'Bills',
      );
      expect(
        suggestCategory(
          title: 'gym and work out',
          usage: const [CategoryUsage('Work', 2), CategoryUsage('Gym', 2)],
        ),
        'Gym',
      );
    });

    test('one- and two-letter names never match', () {
      expect(
        suggestCategory(
          title: 'go to the bank',
          usage: const [CategoryUsage('Go', 5)],
        ),
        isNull,
      );
    });
  });
}
