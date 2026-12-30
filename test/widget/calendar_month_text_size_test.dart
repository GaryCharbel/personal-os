import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/fonts.dart';
import '../helpers/test_db.dart';

/// The month view with larger text (an accessibility setting): the day
/// numbers, the event chips and the "+N" stay whole and readable, with
/// fewer chips per day; at normal size nothing changes.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late EventRepository events;

  /// Today, fixed: a month whose grid is the same on any machine.
  final today = DateTime(2026, 3, 18);

  /// The busy day, with more than fits anywhere.
  final busy = DateTime(2026, 3, 11);

  /// Each event's title, by its id.
  final titles = <String, String>{};

  /// How many items each day of the month holds.
  final count = <String, int>{};

  const sample = [
    'Team standup',
    'Design review',
    'Pay rent',
    'Gym',
    'Call with Alex Doe',
    'Website relaunch kickoff',
    'Dentist',
  ];

  // The app's own font: how wide a day number or "+N" is decides what fits
  // beside what (the test font draws every letter a full square wide).
  setUpAll(loadAppFonts);

  setUp(() async {
    db = newTestDatabase();
    events = EventRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_month_text');
    titles.clear();
    count.clear();
    // A full month: one to five events a day, twelve on the busy day.
    for (var d = 1; d <= 31; d++) {
      final day = DateTime(2026, 3, d);
      final n = day.isSameDay(busy) ? 12 : d % 5 + 1;
      count[dayKey(day)] = n;
      for (var i = 0; i < n; i++) {
        final title = sample[(d + i) % sample.length];
        final id = await events.create(
          title: title,
          environment: i.isEven
              ? LifeEnvironment.work
              : LifeEnvironment.personal,
          startAt: DateTime(2026, 3, d, 8 + i),
          endAt: DateTime(2026, 3, d, 8 + i, 30),
        );
        titles[id] = title;
      }
    }
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, Size size, double scale) async {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/calendar',
      size: size,
      overrides: [todayProvider.overrideWithValue(today)],
    );
  }

  Finder cellOf(DateTime d) =>
      find.byKey(ValueKey('calendar-day-${dayKey(d)}'));

  Finder chipsIn(DateTime d) => find.descendant(
    of: cellOf(d),
    matching: find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('calendar-item-'),
    ),
  );

  String idOf(Widget chip) => (chip.key! as ValueKey<String>).value.substring(
    'calendar-item-event-'.length,
  );

  Finder moreOf(DateTime d) =>
      find.byKey(ValueKey('calendar-more-${dayKey(d)}'));

  final inMonth = [for (var d = 1; d <= 31; d++) DateTime(2026, 3, d)];

  /// The weekday headers (short, "Mon", or two letters, "Mo").
  const weekdays = {
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
    'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su',
  };
  Finder headers() => find.descendant(
    of: find.byKey(const Key('calendar-month-grid')),
    matching: find.byWidgetPredicate(
      (w) => w is Text && weekdays.contains(w.data),
    ),
  );

  /// The text [t] is drawn whole: at least as tall as its letters, inside
  /// [cell], and not cut short by its line limit.
  void expectWhole(WidgetTester tester, Finder t, Rect cell, String why) {
    final p = tester.renderObject<RenderParagraph>(t);
    final style = tester.widget<Text>(t).style;
    final scaler = MediaQuery.textScalerOf(tester.element(t));
    final letters = scaler.scale(style?.fontSize ?? 14);
    expect(p.size.height, greaterThanOrEqualTo(letters), reason: why);
    final r = tester.getRect(t);
    expect(r.top, greaterThanOrEqualTo(cell.top - 0.5), reason: why);
    expect(r.bottom, lessThanOrEqualTo(cell.bottom + 0.5), reason: why);
    expect(r.right, lessThanOrEqualTo(cell.right + 0.5), reason: why);
  }

  for (final (size, scale) in [
    (const Size(1100, 700), 2.0),
    (const Size(1600, 1000), 2.0),
    (const Size(1100, 700), 1.5),
    (const Size(1600, 1000), 1.5),
  ]) {
    final name = '${size.width.toInt()}x${size.height.toInt()} at ${scale}x';

    testWidgets('$name: day numbers, chips and "+N" are whole and the count '
        'is right', (tester) async {
      await open(tester, size, scale);
      expect(tester.takeException(), isNull);

      var chipsShown = 0;
      for (final d in inMonth) {
        final cell = tester.getRect(cellOf(d));
        final why = dayKey(d);
        expectWhole(
          tester,
          find.descendant(of: cellOf(d), matching: find.text('${d.day}')),
          cell,
          '$why number',
        );
        final chips = chipsIn(d);
        final shown = chips.evaluate().length;
        chipsShown += shown;
        final items = count[dayKey(d)]!;
        if (shown < items) {
          final more = find.descendant(
            of: moreOf(d),
            matching: find.byType(Text),
          );
          final n = items - shown;
          expect(
            tester.widget<Text>(more).data,
            shown == 0 ? anyOf('+$n', n == 1 ? '1 item' : '$n items') : '+$n',
            reason: '$why: the "+N" counts what is not shown',
          );
          expectWhole(tester, more, cell, '$why +N');
        } else {
          expect(moreOf(d), findsNothing, reason: why);
        }
        for (final chip in chips.evaluate()) {
          final title = titles[idOf(chip.widget)]!;
          final r = tester.getRect(find.byWidget(chip.widget));
          expect(r.bottom, lessThanOrEqualTo(cell.bottom + 0.5), reason: why);
          final text = find
              .descendant(
                of: find.byWidget(chip.widget),
                matching: find.byType(Text),
              )
              .last;
          expectWhole(tester, text, cell, '$why chip');
          // The title is whole, or whole words and "…": never cut
          // mid-word, unless its first word alone is longer than the chip.
          final shownText = tester.widget<Text>(text).data!;
          final p = tester.renderObject<RenderParagraph>(text);
          if (p.didExceedMaxLines) {
            final firstWord = TextPainter(
              text: TextSpan(
                text: '${title.split(' ').first}…',
                style: tester.widget<Text>(text).style,
              ),
              textDirection: TextDirection.ltr,
              textScaler: MediaQuery.textScalerOf(tester.element(text)),
              maxLines: 1,
            )..layout();
            expect(
              firstWord.width,
              greaterThan(p.size.width),
              reason: '$why "$title" is cut mid-word, yet a word fits',
            );
            firstWord.dispose();
            expect(title, startsWith('Website'), reason: 'the long word');
          } else if (shownText != title) {
            expect(shownText, endsWith('…'), reason: title);
            final kept = shownText.substring(0, shownText.length - 1);
            expect(title.startsWith('$kept '), isTrue, reason: shownText);
          }
        }
      }
      if (size.height >= 1000 || scale <= 1.5) {
        expect(chipsShown, greaterThan(0), reason: 'chips still fit');
      }
      if (scale <= 1.5) {
        // One readable title on every day with something on it.
        for (final d in inMonth) {
          expect(
            chipsIn(d).evaluate().length,
            greaterThanOrEqualTo(1),
            reason: '${dayKey(d)} shows no title',
          );
        }
      }

      // The weekday headers each on one line, whole, in their column.
      final grid = tester.getRect(find.byKey(const Key('calendar-month-grid')));
      for (final w in headers().evaluate().toList()) {
        final t = find.byWidget(w.widget);
        final p = tester.renderObject<RenderParagraph>(t);
        expect(p.didExceedMaxLines, isFalse);
        final line = MediaQuery.textScalerOf(
          tester.element(t),
        ).scale(tester.widget<Text>(t).style!.fontSize!);
        expect(p.size.height, lessThan(line * 2), reason: 'one line');
        expect(tester.getRect(t).right, lessThanOrEqualTo(grid.right));
      }
      expect(headers(), findsNWidgets(7));
    });

    testWidgets('$name: the "+N" lists the whole day, by click and by key; '
        'the number opens the day', (tester) async {
      await open(tester, size, scale);
      final more = moreOf(busy);
      expect(more, findsOneWidget);
      await tester.tap(more);
      await settleApp(tester);
      final list = find.byKey(const Key('calendar-day-list'));
      expect(list, findsOneWidget);
      expect(
        find.descendant(
          of: list,
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('calendar-item-'),
          ),
        ),
        findsNWidgets(12),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Close'));
      await settleApp(tester);

      // From the keyboard: the "+N" takes focus and Enter opens the list.
      Focus.of(
        tester.element(find.descendant(of: more, matching: find.byType(Text))),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byKey(const Key('calendar-day-list')), findsOneWidget);
      await tester.tap(find.text('Close'));
      await settleApp(tester);

      await tester.tap(find.byKey(ValueKey('calendar-open-${dayKey(busy)}')));
      await settleApp(tester);
      expect(cellOf(busy), findsNothing, reason: 'the day view is open');
      expect(tester.takeException(), isNull);
    });
  }

  /// A day with five items (more than fit at large text).
  final five = DateTime(2026, 3, 4);

  for (final (scale, chips) in [(2.0, 2), (1.5, 3)]) {
    testWidgets('1600x1000 at ${scale}x: a five-item day shows $chips '
        'chip(s) and counts the rest', (tester) async {
      await open(tester, const Size(1600, 1000), scale);
      expect(count[dayKey(five)], 5);
      expect(chipsIn(five), findsNWidgets(chips));
      expect(
        find.descendant(of: moreOf(five), matching: find.text('+${5 - chips}')),
        findsOneWidget,
      );
    });
  }

  for (final scale in [2.25, 2.5]) {
    testWidgets('1100x700 at ${scale}x: every cell holds its number, nothing '
        'overflows', (tester) async {
      await open(tester, const Size(1100, 700), scale);
      expect(tester.takeException(), isNull);
      for (final d in inMonth) {
        final cell = tester.getRect(cellOf(d));
        final number = find.descendant(
          of: cellOf(d),
          matching: find.text('${d.day}'),
        );
        expect(number, findsOneWidget, reason: dayKey(d));
        final r = tester.getRect(number);
        expect(r.height, greaterThan(0), reason: dayKey(d));
        expect(r.top, greaterThanOrEqualTo(cell.top - 0.5), reason: dayKey(d));
        expect(r.bottom, lessThanOrEqualTo(cell.bottom + 0.5));
        expect(r.right, lessThanOrEqualTo(cell.right + 0.5));
        // What isn't shown is still counted and reachable.
        if (chipsIn(d).evaluate().length < count[dayKey(d)]!) {
          expect(moreOf(d), findsOneWidget, reason: dayKey(d));
        }
      }
    });
  }

  testWidgets('a tall, narrow window at 3x: where the count does not fit '
      'beside the number it goes on its own line under the chips', (
    tester,
  ) async {
    // (At 2.5x the count still fits beside the number here.)
    await open(tester, const Size(1100, 1400), 3);
    expect(tester.takeException(), isNull);
    var ownLine = 0;
    for (final d in inMonth) {
      final more = moreOf(d);
      if (more.evaluate().isEmpty) continue;
      final cell = tester.getRect(cellOf(d));
      final number = tester.getRect(
        find.descendant(of: cellOf(d), matching: find.text('${d.day}')),
      );
      final r = tester.getRect(more);
      expect(r.bottom, lessThanOrEqualTo(cell.bottom + 0.5), reason: dayKey(d));
      expect(r.right, lessThanOrEqualTo(cell.right + 0.5), reason: dayKey(d));
      if (r.top >= number.bottom) {
        ownLine++;
        // Under the last chip shown.
        final chips = chipsIn(d).evaluate().toList();
        if (chips.isNotEmpty) {
          final last = tester.getRect(find.byWidget(chips.last.widget));
          expect(r.top, greaterThanOrEqualTo(last.bottom), reason: dayKey(d));
        }
      }
    }
    expect(ownLine, greaterThan(0), reason: 'the own-line path was not used');
  });

  testWidgets('a day with no room for a chip says how many items it has, '
      'or "+N" where that does not fit', (tester) async {
    // A wide, short window at 2x: no chip fits under the number.
    await open(tester, const Size(1600, 700), 2);
    expect(tester.takeException(), isNull);
    String label(DateTime d) => tester
        .widget<Text>(
          find.descendant(of: moreOf(d), matching: find.byType(Text)),
        )
        .data!;
    String tip(DateTime d) => tester
        .widget<Tooltip>(
          find.ancestor(of: moreOf(d), matching: find.byType(Tooltip)).first,
        )
        .message!;

    final one = DateTime(2026, 3, 5);
    expect(count[dayKey(one)], 1);
    for (final d in [five, one, busy]) {
      expect(chipsIn(d), findsNothing, reason: dayKey(d));
    }
    expect(label(five), '5 items');
    expect(tip(five), 'Show all 5 on 4 March');
    expect(label(one), '1 item');
    expect(tip(one), 'Show all 1 on 5 March');
    // "12 items" is too wide beside the number.
    expect(label(busy), '+12');
    expect(tip(busy), 'Show all 12 on 11 March');
  });

  for (final size in [const Size(1100, 700), const Size(1600, 1000)]) {
    testWidgets('${size.width.toInt()}x${size.height.toInt()} at normal size '
        'nothing changes', (tester) async {
      await open(tester, size, 1);
      expect(tester.takeException(), isNull);
      for (final d in inMonth) {
        final chips = chipsIn(d).evaluate().toList();
        final items = count[dayKey(d)]!;
        if (chips.isEmpty) continue;
        final top = tester.getTopLeft(cellOf(d)).dy;
        final first = tester.getRect(find.byWidget(chips.first.widget));
        // The number row is 22 high, each chip 20 with a 2 gap.
        expect(first.top - top, 22, reason: dayKey(d));
        expect(first.height, 20, reason: dayKey(d));
        // Every line holds an item: as many as fit, the rest counted.
        final room = ((tester.getSize(cellOf(d)).height - 22) / 22).floor();
        expect(chips.length, items < room ? items : room);
        // Titles as they are (the line end cuts them, with "…").
        for (final c in chips) {
          final text = find
              .descendant(
                of: find.byWidget(c.widget),
                matching: find.byType(Text),
              )
              .last;
          expect(tester.widget<Text>(text).data, titles[idOf(c.widget)]);
        }
      }
      expect(
        [for (final w in headers().evaluate()) (w.widget as Text).data],
        ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      );
    });
  }
}
