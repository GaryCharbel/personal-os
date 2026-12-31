import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/features/palette/application/palette.dart';
import 'package:personal_os/features/palette/application/palette_records.dart';

PaletteItem _item(
  String label, {
  String? id,
  PaletteKind kind = PaletteKind.section,
  List<String> keywords = const [],
  String? shortcut,
  bool done = false,
  DateTime? changedAt,
}) => PaletteItem(
  id: id ?? label,
  shortcut: shortcut,
  done: done,
  changedAt: changedAt,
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
      expect(resultsAnnouncement(0, ' zebra '), 'Nothing matches “zebra”');
      // With tasks, notes and the rest among them: results.
      expect(resultsAnnouncement(1, 'web', pagesOnly: false), '1 result');
      expect(resultsAnnouncement(6, 'web', pagesOnly: false), '6 results');
    });

    test('the chosen row, with its place in the list', () {
      final item = _item('Calendar', shortcut: 'Ctrl + 4');
      expect(selectionAnnouncement(item, 1, 2), 'Calendar, Page, 2 of 2');
      expect(rowLabel(item), 'Calendar, Page, Ctrl + 4');
      expect(rowLabel(_item('Somewhere')), 'Somewhere, Page');
    });

    test('a task, project, note or habit says its side and its line of '
        'context', () {
      final item = PaletteItem(
        id: 'task:1',
        kind: PaletteKind.task,
        label: 'Send the invoice',
        icon: Icons.circle,
        side: LifeEnvironment.work,
        detail: 'Website relaunch · Due Tomorrow',
        run: (_) {},
      );
      expect(
        rowLabel(item),
        'Send the invoice, Task, Work, Website relaunch · Due Tomorrow',
      );
    });
  });

  group('ranking tasks, projects, notes and habits', () {
    test('equal matches: open before finished, then the most recently '
        'changed, whatever the ids', () {
      // A repeating task: six finished copies (older ids first) and the
      // open one, all called the same.
      final copies = [
        for (var i = 0; i < 6; i++)
          _item(
            'Weekly review',
            id: 'task:0$i',
            kind: PaletteKind.task,
            done: true,
            changedAt: DateTime(2026, 1, 1 + i),
          ),
        _item(
          'Weekly review',
          id: 'task:99',
          kind: PaletteKind.task,
          changedAt: DateTime(2025, 12, 1),
        ),
      ];
      final ranked = rankItems('weekly review', copies, limit: 5);
      expect(ranked.first.id, 'task:99', reason: 'the open one');
      expect(ranked.skip(1).map((i) => i.id), [
        'task:05',
        'task:04',
        'task:03',
        'task:02',
      ]);
      final groups = paletteGroups('weekly', const [], copies);
      expect(groups.single.items.first.id, 'task:99');
    });

    test('finished ones always come after open ones, even when their names '
        'match better', () {
      // A daily task finished many times, its name starting with the word,
      // and an open one that only contains it.
      final items = [
        for (var i = 0; i < 60; i++)
          _item(
            'Review inbox',
            id: 'task:a$i',
            kind: PaletteKind.task,
            done: true,
            changedAt: DateTime(2026, 1, 1).add(Duration(days: i)),
          ),
        _item(
          'Weekly review',
          id: 'task:open',
          kind: PaletteKind.task,
          changedAt: DateTime(2025, 1, 1),
        ),
      ];
      final group = paletteGroups('review', const [], items).single.items;
      expect(group, hasLength(5));
      expect(group.first.id, 'task:open');
      expect(group.where((i) => i.done), hasLength(4));
      expect(rankItems('review', items).first.id, 'task:open');
    });

    test('each word must appear unbroken; letters in order find pages '
        'only', () {
      final invoice = _item(
        'Send the invoice to Alex Doe',
        id: 'task:1',
        kind: PaletteKind.task,
      );
      final calendar = _item('Calendar');
      expect(rankItems('cal', [invoice, calendar]), [calendar]);
      expect(rankItems('cldr', [invoice, calendar]), [calendar]);
      expect(rankItems('voice ALEX', [invoice]), [invoice]);
      expect(rankItems('invoce', [invoice]), isEmpty);
      // Case and accents still don't matter.
      final cafe = _item('Café order', id: 'note:1', kind: PaletteKind.note);
      expect(rankItems('CAFE ord', [cafe]), [cafe]);
    });
  });

  group('paletteGroups', () {
    PaletteItem rec(String label, PaletteKind kind) =>
        _item(label, id: '${kind.name}:$label', kind: kind);
    final pages = [_item('Tasks'), _item('Notes'), _item('Settings')];
    final records = [
      rec('Note on tasks', PaletteKind.note),
      for (var i = 1; i <= 8; i++) rec('Task list $i', PaletteKind.task),
      rec('Old task', PaletteKind.task),
      rec('Taskforce', PaletteKind.project),
      rec('Morning run', PaletteKind.habit),
    ];

    test('a blank query: the pages alone, in their order, records left '
        'out', () {
      final groups = paletteGroups('  ', pages, records);
      expect(groups, hasLength(1));
      expect(groups.single.kind, PaletteKind.section);
      expect(groups.single.items.map((i) => i.label), [
        'Tasks',
        'Notes',
        'Settings',
      ]);
    });

    test('pages first, then each kind in order, best first, at most '
        '[perGroup] each; kinds with no match are left out', () {
      final groups = paletteGroups('task', pages, records, perGroup: 5);
      expect(groups.map((g) => g.kind), [
        PaletteKind.section,
        PaletteKind.task,
        PaletteKind.project,
        PaletteKind.note,
      ]);
      expect(groups[0].items.map((i) => i.label), ['Tasks']);
      final tasks = groups[1].items.map((i) => i.label).toList();
      // Names that start with it beat one where it starts a later word;
      // equals go by name.
      expect(tasks, [for (var i = 1; i <= 5; i++) 'Task list $i']);
      expect(
        paletteGroups('task', pages, records, perGroup: 10)[1].items.last.label,
        'Old task',
      );
      expect(groups[2].items.single.label, 'Taskforce');
      expect(groups[3].items.single.label, 'Note on tasks');
    });

    test('no page matches: the groups of records alone', () {
      final groups = paletteGroups('morning', pages, records);
      expect(groups.map((g) => g.kind), [PaletteKind.habit]);
    });
  });

  group('record details', () {
    const formats = DateFormats();
    final today = DateTime(2026, 3, 11);

    test('a task: its project and when it is due, or that it is done', () {
      expect(
        taskDetail(
          status: TaskStatus.todo,
          projectName: 'Website relaunch',
          dueAt: DateTime(2026, 3, 12),
          formats: formats,
          today: today,
        ),
        'Website relaunch · Due Tomorrow',
      );
      expect(
        taskDetail(
          status: TaskStatus.completed,
          projectName: 'Website relaunch',
          dueAt: DateTime(2026, 3, 12),
          formats: formats,
          today: today,
        ),
        'Website relaunch · Done',
      );
      expect(
        taskDetail(status: TaskStatus.inbox, formats: formats, today: today),
        'Inbox · No due date',
      );
    });

    test('a project: its status and deadline', () {
      expect(
        projectDetail(
          status: ProjectStatus.active,
          deadline: DateTime(2026, 4, 2),
          formats: formats,
          today: today,
        ),
        'Active · Due 2 Apr',
      );
      expect(
        projectDetail(
          status: ProjectStatus.onHold,
          formats: formats,
          today: today,
        ),
        'On Hold',
      );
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
      // A page past the ninth has its own key, or none.
      expect(
        items.firstWhere((i) => i.id == 'section:jarvis').shortcut,
        'Ctrl + J',
      );
      expect(items.firstWhere((i) => i.id == 'section:archive').shortcut, null);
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
