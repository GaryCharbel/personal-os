import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/features/palette/application/palette.dart';

PaletteItem _item(
  String label, {
  String? id,
  PaletteKind kind = PaletteKind.section,
  List<String> keywords = const [],
  String? shortcut,
}) => PaletteItem(
  id: id ?? label,
  shortcut: shortcut,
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
    });

    test('ignores common Latin accents, in the query and the text', () {
      expect(fuzzyScore('ete', 'Été plans'), isNotNull);
      expect(fuzzyScore('cafe', 'Café'), isNotNull);
      expect(fuzzyScore('café', 'CAFE'), isNotNull);
      expect(fuzzyScore('strasse', 'Straße'), isNotNull);
      expect(fuzzyScore('cafe', 'Tea'), isNull);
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

    test('equal scores go by label, then by id, whatever the input order', () {
      // "x" starts a word in both labels: the same score.
      expect(fuzzyScore('x', 'Abd x'), fuzzyScore('x', 'Abc x'));
      final tied = [
        _item('Abd x', id: 'b'),
        _item('Abc x', id: 'z'),
        _item('Abc x', id: 'a'),
      ];
      for (final order in [tied, tied.reversed.toList()]) {
        expect(rankItems('x', order).map((i) => i.id), ['a', 'z', 'b']);
      }
    });

    test('keeps at most [limit] results', () {
      final many = [for (var i = 0; i < 80; i++) _item('Page $i')];
      expect(rankItems('page', many), hasLength(50));
      expect(rankItems('page', many, limit: 8), hasLength(8));
      expect(rankItems('', many, limit: 8), hasLength(8));
    });
  });

  group('foldText', () {
    test('lower-cases and drops common Latin accents', () {
      expect(foldText('ÉTÉ À Noël'), 'ete a noel');
      expect(foldText('Ça, ñandú, Øre, Łódź'), 'ca, nandu, ore, lodz');
      expect(foldText('Straße, Æther, Œuvre'), 'strasse, aether, oeuvre');
      expect(foldText('İstanbul'), 'istanbul', reason: 'combining dot');
      expect(foldText('Plain 123'), 'plain 123');
    });
  });

  group('palette shortcut', () {
    test('Cmd+K on macOS, Ctrl+K everywhere else', () {
      final mac = paletteActivator(TargetPlatform.macOS);
      expect((mac.meta, mac.control), (true, false));
      expect(paletteShortcutLabel(TargetPlatform.macOS), '⌘ + K');
      for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
        final a = paletteActivator(p);
        expect((a.meta, a.control), (false, true));
        expect(paletteShortcutLabel(p), 'Ctrl + K');
      }
    });
  });

  group('what a screen reader hears', () {
    test('the number of results, or that nothing matches', () {
      expect(resultsAnnouncement(8, 'set'), '8 pages');
      expect(resultsAnnouncement(1, 'cal'), '1 page');
      expect(resultsAnnouncement(0, ' zebra '), 'No page matches “zebra”');
    });

    test('the chosen row, with its place in the list', () {
      final item = _item('Calendar', shortcut: 'Ctrl + 4');
      expect(selectionAnnouncement(item, 1, 2), 'Calendar, Page, 2 of 2');
      expect(rowLabel(item), 'Calendar, Page, Ctrl + 4');
      expect(rowLabel(_item('Somewhere')), 'Somewhere, Page');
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

    test('every page has other words that find it', () {
      expect(
        appSections.where((s) => s.keywords.isEmpty).map((s) => s.id),
        isEmpty,
      );
    });
  });
}
