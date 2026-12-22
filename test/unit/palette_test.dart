import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/features/palette/application/palette.dart';

PaletteItem _item(
  String label, {
  PaletteKind kind = PaletteKind.section,
  List<String> keywords = const [],
}) => PaletteItem(
  id: label,
  kind: kind,
  label: label,
  icon: Icons.circle,
  keywords: keywords,
  run: (_) {},
);

void main() {
  group('fuzzyScore', () {
    test('an empty or blank query matches anything', () {
      expect(fuzzyScore('', 'Tasks'), isNotNull);
      expect(fuzzyScore('   ', 'Tasks'), isNotNull);
    });

    test('ignores case, including outside ASCII', () {
      expect(fuzzyScore('TASKS', 'tasks'), isNotNull);
      expect(fuzzyScore('été', 'ÉTÉ PLANS'), isNotNull);
      expect(fuzzyScore('ÇA', 'ça va'), isNotNull);
      expect(fuzzyScore('straße', 'STRASSE'), isNull, reason: 'no spelling');
    });

    test('letters in order match; out of order or missing do not', () {
      expect(fuzzyScore('cldr', 'Calendar'), isNotNull);
      expect(fuzzyScore('rdlc', 'Calendar'), isNull);
      expect(fuzzyScore('calendars', 'Calendar'), isNull);
    });

    test('every word must match, in any order', () {
      expect(fuzzyScore('day my', 'My Day'), isNotNull);
      expect(fuzzyScore('my week', 'My Day'), isNull);
    });

    test('a prefix beats a word start, which beats the middle', () {
      final prefix = fuzzyScore('set', 'Settings')!;
      final wordStart = fuzzyScore('set', 'Reset settings')!;
      final middle = fuzzyScore('set', 'Asset list')!;
      expect(prefix, greaterThan(wordStart));
      expect(wordStart, greaterThan(middle));
    });

    test('a run of letters beats the same letters spread out', () {
      expect(
        fuzzyScore('cal', 'Calendar')!,
        greaterThan(fuzzyScore('cdr', 'Calendar')!),
      );
    });

    test('a long scattered word never beats a plain substring', () {
      expect(
        fuzzyScore('pjtsabcde', 'Projects abc de')!,
        lessThan(fuzzyScore('abc', 'Projects abc de')!),
      );
    });
  });

  group('rankItems', () {
    final items = [
      _item('Overview', keywords: ['home', 'dashboard']),
      _item('My Day', keywords: ['today']),
      _item('Tasks', keywords: ['to-do']),
      _item('Calendar', keywords: ['events', 'schedule']),
      _item('Settings', keywords: ['preferences']),
    ];

    test('an empty query keeps the given order', () {
      expect(rankItems('', items).map((i) => i.label), [
        'Overview',
        'My Day',
        'Tasks',
        'Calendar',
        'Settings',
      ]);
    });

    test('drops what does not match and puts the best first', () {
      expect(rankItems('ta', items).map((i) => i.label).first, 'Tasks');
      expect(rankItems('zzz', items), isEmpty);
    });

    test('a keyword finds an item, below a label match', () {
      expect(rankItems('today', items).map((i) => i.label), ['My Day']);
      final both = [
        _item('Agenda', keywords: ['schedule']),
        _item('Schedule'),
      ];
      expect(rankItems('schedule', both).map((i) => i.label), [
        'Schedule',
        'Agenda',
      ]);
    });

    test('keywords match as runs of letters, not letters scattered across '
        'them', () {
      final reminders = [
        _item('Reminders', keywords: ['alerts', 'notifications', 'alarm']),
      ];
      expect(rankItems('cal', reminders), isEmpty);
      expect(rankItems('alar', reminders), hasLength(1));
      expect(rankItems('rmd', reminders), hasLength(1), reason: 'label');
    });

    test('ties go by kind order, then by label', () {
      final tied = [
        _item('Beta'),
        _item('Alpha'),
        _item('Alpha', kind: PaletteKind.values.first),
      ];
      final ranked = rankItems('a', tied);
      expect(ranked.map((i) => i.label), ['Alpha', 'Alpha', 'Beta']);
    });

    test('keeps at most [limit] results', () {
      final many = [for (var i = 0; i < 80; i++) _item('Page $i')];
      expect(rankItems('page', many), hasLength(50));
      expect(rankItems('page', many, limit: 8), hasLength(8));
      expect(rankItems('', many, limit: 8), hasLength(8));
    });
  });

  group('sectionItems', () {
    test('lists every section in sidebar order with its shortcut', () {
      final items = sectionItems(appSections);
      expect(items.map((i) => i.label), appSections.map((s) => s.label));
      expect(items.first.shortcut, 'Ctrl + 1');
      expect(
        items.firstWhere((i) => i.id == 'section:settings').shortcut,
        'Ctrl + ,',
      );
      expect(items.every((i) => i.kind == PaletteKind.section), isTrue);
    });
  });
}
