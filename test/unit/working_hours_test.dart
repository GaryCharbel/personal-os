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

    test('a bad stored value falls back and keeps every other setting', () {
      for (final field in ['workdayStartMinutes', 'workdayEndMinutes']) {
        final fallback = field == 'workdayStartMinutes' ? 540 : 1080;
        for (final (stored, expected) in [
          ('600', 600),
          (' 480 ', 480),
          (600.0, 600),
          (0, 0),
          (1439, 1439),
          ('nine', fallback),
          (540.5, fallback),
          (-1, fallback),
          (1440, fallback),
          (true, fallback),
          (<int>[600], fallback),
          (null, fallback),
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
