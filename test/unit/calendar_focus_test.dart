import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/features/calendar/application/calendar.dart';

/// The app's clock, moved by the test.
class _FakeClock extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime(2031, 3, 17, 23, 58);

  void set(DateTime at) => state = at;
}

final _fakeClockProvider = NotifierProvider<_FakeClock, DateTime>(
  _FakeClock.new,
);

/// The Calendar page's focus day at midnight: on today it moves to the new
/// day; a day or month the user moved to stays.
void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        nowProvider.overrideWith((ref) => ref.watch(_fakeClockProvider)),
      ],
    );
    // Keeps the auto-disposed calendar alive, as the open page does.
    container.listen(calendarProvider, (_, _) {});
  });
  tearDown(() => container.dispose());

  CalendarState calendar() => container.read(calendarProvider);
  CalendarController cal() => container.read(calendarProvider.notifier);
  void setClock(DateTime at) =>
      container.read(_fakeClockProvider.notifier).set(at);

  test('a focus on today moves to the new day', () {
    expect(calendar().focus, DateTime(2031, 3, 17));

    setClock(DateTime(2031, 3, 18, 0, 1));
    expect(calendar().focus, DateTime(2031, 3, 18));
    expect(calendar().view, CalendarView.month);
  });

  test('the view is kept when the focus follows', () {
    cal().setView(CalendarView.day);

    setClock(DateTime(2031, 3, 18, 0, 1));
    expect(calendar(), (view: CalendarView.day, focus: DateTime(2031, 3, 18)));
  });

  test('a month on today turns to the new month', () {
    setClock(DateTime(2031, 3, 31, 23, 58));
    cal().today();

    setClock(DateTime(2031, 4, 1, 0, 1));
    expect(calendar().focus, DateTime(2031, 4));
  });

  test('a day the user moved to stays', () {
    cal().openDay(DateTime(2031, 3, 20));

    setClock(DateTime(2031, 3, 18, 0, 1));
    expect(calendar(), (view: CalendarView.day, focus: DateTime(2031, 3, 20)));
  });

  test('a month the user moved to stays', () {
    cal().next();
    final april = calendar().focus;

    setClock(DateTime(2031, 3, 18, 0, 1));
    expect(calendar().focus, april);
  });

  test('back on today, it follows again', () {
    cal().next();
    cal().today();

    setClock(DateTime(2031, 3, 18, 0, 1));
    expect(calendar().focus, DateTime(2031, 3, 18));
  });

  test('the PC slept for days: a focus on today still follows', () {
    setClock(DateTime(2031, 3, 21, 9));
    expect(calendar().focus, DateTime(2031, 3, 21));
  });
}
