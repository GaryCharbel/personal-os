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
  setUpAll(() async {
    final loader = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  });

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

  /// The weekday headers (short, "Mon", or one letter, "M").
  const weekdays = {
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
    'M', 'T', 'W', 'F', 'S',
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
          expect(
            tester.widget<Text>(more).data,
            '+${items - shown}',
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
      if (size.height >= 1000) {
        expect(chipsShown, greaterThan(0), reason: 'chips still fit');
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
