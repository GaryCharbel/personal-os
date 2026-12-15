// A manual check of what the operating system reports when a reminder
// notification is used. Not part of the app or the test suite.
//
// Run:  flutter run -d windows -t tool/manual/toast_check.dart
//
// It shows real reminder notifications through the app's own
// LocalNotificationService, one after another, each saying what to do with
// it (press Done, pick a snooze and press Snooze, press Open, press
// Dismiss, click the notification itself). What comes back is shown in the
// window and written to build/toast_check.log, next to what was expected.
//
// It uses no database and none of the app's data. Close Personal OS first:
// both use the same notification identity, so a press could go to the
// other one.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/services/notification_service.dart';

const _id = 'toast-check-0001';

final _steps =
    <
      ({
        String title,
        String body,
        NotificationActionKind kind,
        SnoozeOption? snooze,
      })
    >[
      (
        title: 'Toast check 1 of 5',
        body: 'Press DONE',
        kind: NotificationActionKind.complete,
        snooze: null,
      ),
      (
        title: 'Toast check 2 of 5',
        body: 'Choose 1 hour, then press SNOOZE',
        kind: NotificationActionKind.snooze,
        snooze: SnoozeOption.hour1,
      ),
      (
        title: 'Toast check 3 of 5',
        body: 'Press OPEN',
        kind: NotificationActionKind.open,
        snooze: null,
      ),
      (
        title: 'Toast check 4 of 5',
        body: 'Press DISMISS',
        kind: NotificationActionKind.dismiss,
        snooze: null,
      ),
      (
        title: 'Toast check 5 of 5',
        body: 'Click this notification itself (not a button)',
        kind: NotificationActionKind.open,
        snooze: null,
      ),
    ];

/// With `--dart-define=ONLY=snooze`: only the snooze dropdown, three
/// times with different choices. With `ONLY=photo`: one notification,
/// left up for 25 seconds and then removed.
const _only = String.fromEnvironment('ONLY');

final _snoozeSteps = [
  for (final o in [SnoozeOption.min30, SnoozeOption.hour1, SnoozeOption.min5])
    (
      title: 'Snooze check: ${o.label}',
      body: 'Choose ${o.label}, then press SNOOZE',
      kind: NotificationActionKind.snooze,
      snooze: o as SnoozeOption?,
    ),
];

final _lines = ValueNotifier<List<String>>(const []);
final _log = File('build/toast_check.log');

void _say(String line) {
  _lines.value = [..._lines.value, line];
  _log.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  // ignore: avoid_print
  print(line);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _log.parent.createSync(recursive: true);
  _log.writeAsStringSync('');
  runApp(const _View());

  final service = LocalNotificationService();
  final ready = await service.initialize();
  _say('notifications ready: $ready (${Platform.operatingSystem})');
  if (!ready) {
    _say('RESULT: could not start notifications');
    return;
  }

  if (_only == 'photo') {
    // One notification as the app shows it, left up to be photographed,
    // then taken away.
    await service.showReminder(
      osId: 9100,
      reminderId: _id,
      title: 'Call Sam about Friday',
      body: 'Taking a picture of this one: please leave it for a moment',
    );
    _say('shown: photo');
    await Future<void>.delayed(const Duration(seconds: 25));
    await service.cancel(9100);
    _say('RESULT: photo done');
    return;
  }
  final steps = _only == 'snooze' ? _snoozeSteps : _steps;
  var step = 0;
  var failures = 0;
  Future<void> show() => service.showReminder(
    osId: 9000 + step,
    reminderId: _id,
    title: steps[step].title,
    body: steps[step].body,
  );

  service.actions.listen((a) async {
    if (step >= steps.length) return;
    final want = steps[step];
    final ok =
        a.kind == want.kind &&
        a.reminderId == _id &&
        (want.snooze == null || a.snooze == want.snooze);
    if (!ok) failures++;
    _say(
      '${ok ? 'PASS' : 'FAIL'} step ${step + 1} (${want.body}): got '
      '${a.kind.name} for "${a.reminderId}"'
      '${a.snooze == null ? '' : ' snooze=${a.snooze!.name}'}; expected '
      '${want.kind.name} for "$_id"'
      '${want.snooze == null ? '' : ' snooze=${want.snooze!.name}'}',
    );
    step++;
    if (step < steps.length) {
      await show();
      _say('shown: ${steps[step].title}: ${steps[step].body}');
    } else {
      _say(
        'RESULT: ${failures == 0 ? 'all ${steps.length} passed' : '$failures failed'}',
      );
    }
  });

  await show();
  _say('shown: ${steps[0].title}: ${steps[0].body}');
}

class _View extends StatelessWidget {
  const _View();

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFF0B1020),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ValueListenableBuilder<List<String>>(
          valueListenable: _lines,
          builder: (_, lines, _) => ListView(
            children: [
              const Text(
                'Toast check: follow each notification',
                style: TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    l,
                    style: TextStyle(
                      color: l.startsWith('FAIL')
                          ? const Color(0xFFF87171)
                          : l.startsWith('PASS')
                          ? const Color(0xFF4ADE80)
                          : const Color(0xFFCBD5E1),
                      fontSize: 14,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
