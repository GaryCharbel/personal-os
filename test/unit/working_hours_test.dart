import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/working_hours.dart';

void main() {
  group('the stored setting', () {
    test('settings saved before the fields existed load as 09:00 to 18:00', () {
      final old = const AppSettings(currency: 'EUR').toJson()
        ..remove('workdayStartMinutes')
        ..remove('workdayEndMinutes');
      final loaded = AppSettings.fromJson(old);
      expect(loaded.workdayStartMinutes, 540);
      expect(loaded.workdayEndMinutes, 1080);
      expect(loaded.currency, 'EUR');
    });

    test(
      'a readable value is kept and a bad one keeps every other setting',
      () {
        for (final field in ['workdayStartMinutes', 'workdayEndMinutes']) {
          for (final (stored, expected) in [
            ('600', 600),
            (' 480 ', 480),
            (600.0, 600),
            (0, 0),
            (1439, 1439),
            // Out of the day: kept, so workdayHours can drop the whole pair.
            (1440, 1440),
            (2000, 2000),
            // Not a whole number: read as -1, which is not a time of day.
            ('nine', -1),
            (540.5, -1),
            (true, -1),
            (<int>[600], -1),
          ]) {
            final json = const AppSettings(
              userName: 'Alex Doe',
              currency: 'EUR',
              use24h: true,
            ).toJson()..[field] = stored;
            final loaded = AppSettings.fromJson(json);
            final value = field == 'workdayStartMinutes'
                ? loaded.workdayStartMinutes
                : loaded.workdayEndMinutes;
            expect(value, expected, reason: '$field: $stored');
            expect(loaded.userName, 'Alex Doe', reason: '$field: $stored');
            expect(loaded.currency, 'EUR', reason: '$field: $stored');
            expect(loaded.use24h, isTrue, reason: '$field: $stored');
          }
        }
      },
    );

    test('one bad half of a stored pair gives both default hours', () {
      ({int start, int end}) read(Object? start, Object? end) {
        final loaded = AppSettings.fromJson(
          const AppSettings().toJson()
            ..['workdayStartMinutes'] = start
            ..['workdayEndMinutes'] = end,
        );
        return workdayHours(
          loaded.workdayStartMinutes,
          loaded.workdayEndMinutes,
        );
      }

      const defaults = (start: 540, end: 1080);
      // A good start never pairs with a default end, nor the other way.
      expect(read(600, 2000), defaults);
      expect(read(600, 'six'), defaults);
      expect(read(600, 600.5), defaults);
      expect(read(-1, 1000), defaults);
      expect(read('ten', 1000), defaults);
      expect(read(1440, 1000), defaults);
      // Both good: used as stored.
      expect(read(600, 1000), (start: 600, end: 1000));
      expect(read('420', ' 990 '), (start: 420, end: 990));
      // Missing (null) halves are the defaults themselves.
      expect(read(null, null), defaults);
      expect(read(null, 600), (start: 540, end: 600));
      expect(read(1200, null), defaults);
    });

    test('chosen hours survive a save and a load', () {
      final json = const AppSettings(
        workdayStartMinutes: 450,
        workdayEndMinutes: 1005,
      ).toJson();
      final loaded = AppSettings.fromJson(json);
      expect(loaded.workdayStartMinutes, 450);
      expect(loaded.workdayEndMinutes, 1005);
    });
  });

  group('workdayHours', () {
    test('hours that end after they start are used as they are', () {
      expect(workdayHours(540, 1080), (start: 540, end: 1080));
      expect(workdayHours(0, 1), (start: 0, end: 1));
      expect(workdayHours(420, 1439), (start: 420, end: 1439));
    });

    test('an end not after the start gives the default hours', () {
      expect(workdayHours(600, 600), (start: 540, end: 1080));
      expect(workdayHours(1080, 540), (start: 540, end: 1080));
    });

    test('a value outside the day gives the default hours', () {
      expect(workdayHours(-5, 1080), (start: 540, end: 1080));
      expect(workdayHours(540, 1440), (start: 540, end: 1080));
      expect(workdayHours(540, 99999), (start: 540, end: 1080));
    });
  });

  group('workdayError', () {
    test('no error when the end is after the start', () {
      expect(workdayError(540, 1080), isNull);
      expect(workdayError(540, 541), isNull);
    });

    test('an end at or before the start says nothing was saved and why', () {
      expect(
        workdayError(540, 540),
        'Not saved: the workday must end after it starts.',
      );
      expect(
        workdayError(1080, 540),
        'Not saved: the workday must end after it starts.',
      );
    });
  });
}
