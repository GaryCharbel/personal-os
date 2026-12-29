import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/services/focus_clock.dart';
import 'package:personal_os/features/focus/application/focus.dart';

void main() {
  group('the stored setting', () {
    test('settings saved before the field existed load as 25', () {
      final old = const AppSettings(currency: 'EUR').toJson()
        ..remove('pomodoroMinutes');
      final loaded = AppSettings.fromJson(old);
      expect(loaded.pomodoroMinutes, 25);
      expect(loaded.currency, 'EUR');
    });

    test('a length stored as the wrong type keeps every other setting', () {
      for (final (stored, expected) in [
        ('30', 30),
        (' 45 ', 45),
        (30.0, 30),
        ('thirty', 25),
        ('25.5', 25),
        (25.5, 25),
        (true, 25),
        (<int>[30], 25),
      ]) {
        final json = const AppSettings(
          userName: 'Alex Doe',
          currency: 'EUR',
          use24h: true,
        ).toJson()..['pomodoroMinutes'] = stored;
        final loaded = AppSettings.fromJson(json);
        expect(loaded.pomodoroMinutes, expected, reason: '$stored');
        expect(loaded.userName, 'Alex Doe', reason: '$stored');
        expect(loaded.currency, 'EUR', reason: '$stored');
        expect(loaded.use24h, isTrue, reason: '$stored');
      }
    });

    test('a chosen length survives a save and a load', () {
      final json = const AppSettings(pomodoroMinutes: 45).toJson();
      expect(AppSettings.fromJson(json).pomodoroMinutes, 45);
    });
  });

  group('parsePomodoroMinutes', () {
    test('whole minutes within the range are taken', () {
      expect(parsePomodoroMinutes('5'), 5);
      expect(parsePomodoroMinutes(' 30 '), 30);
      expect(parsePomodoroMinutes('120'), 120);
      expect(parsePomodoroMinutes('045'), 45);
    });

    test('anything else is refused', () {
      for (final bad in [
        '',
        ' ',
        '4',
        '0',
        '121',
        '-5',
        '25.5',
        '25,0',
        '2 5',
        'abc',
        '25m',
        '99999999999999999999',
      ]) {
        expect(parsePomodoroMinutes(bad), isNull, reason: '"$bad"');
      }
    });
  });

  group('pomodoroLength', () {
    test('a stored length within the range is used', () {
      expect(pomodoroLength(5), 5);
      expect(pomodoroLength(50), 50);
      expect(pomodoroLength(120), 120);
    });

    test('a stored length outside the range falls back to 25', () {
      for (final bad in [-1, 0, 4, 121, 100000]) {
        expect(pomodoroLength(bad), defaultPomodoroMinutes);
      }
    });
  });

  group('FocusSetup', () {
    test('a Pomodoro plans the chosen length', () {
      const s = FocusSetup(pomodoroMinutes: 40);
      expect(s.plannedMinutes, 40);
      expect(plannedLengthOk(FocusMode.pomodoro, s.plannedMinutes), isTrue);
    });

    test('25 by default; custom and stopwatch are not affected', () {
      expect(const FocusSetup().plannedMinutes, 25);
      const custom = FocusSetup(
        mode: FocusMode.custom,
        customMinutes: 70,
        pomodoroMinutes: 40,
      );
      expect(custom.plannedMinutes, 70);
      expect(
        const FocusSetup(
          mode: FocusMode.stopwatch,
          pomodoroMinutes: 40,
        ).plannedMinutes,
        isNull,
      );
    });

    test('copyWith keeps the length unless it is given', () {
      const s = FocusSetup(pomodoroMinutes: 40);
      expect(s.copyWith(mode: FocusMode.custom).pomodoroMinutes, 40);
      expect(s.copyWith(pomodoroMinutes: 15).pomodoroMinutes, 15);
    });
  });
}
