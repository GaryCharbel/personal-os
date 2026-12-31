import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/form_row.dart';
import '../../../domain/models/enums.dart';
import '../../../domain/services/focus_clock.dart';
import '../../../domain/services/working_hours.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class GeneralSection extends ConsumerStatefulWidget {
  const GeneralSection({super.key});

  @override
  ConsumerState<GeneralSection> createState() => _GeneralSectionState();
}

class _GeneralSectionState extends ConsumerState<GeneralSection> {
  late final _name = TextEditingController(
    text: ref.read(settingsProvider).userName,
  );
  late final _currency = TextEditingController(
    text: ref.read(settingsProvider).currency,
  );

  late final _pomodoro = TextEditingController(
    text: '${pomodoroLength(ref.read(settingsProvider).pomodoroMinutes)}',
  );

  /// Whether the currency typed isn't a code (it isn't saved until it is).
  bool _badCurrency = false;

  /// Whether the Pomodoro length typed isn't one (it isn't saved until it
  /// is).
  bool _badPomodoro = false;

  /// The working hours as last picked. Saved when the end is after the
  /// start; otherwise held here, with [_workdayError] saying what to
  /// change, until they are.
  late var _workday = () {
    final s = ref.read(settingsProvider);
    return workdayHours(s.workdayStartMinutes, s.workdayEndMinutes);
  }();

  String? _workdayError;

  @override
  void dispose() {
    _name.dispose();
    _currency.dispose();
    _pomodoro.dispose();
    super.dispose();
  }

  /// Opens the time picker on the workday's [start] (or its end) and saves
  /// the pair when the end is still after the start.
  Future<void> _pickWorkday({required bool start}) async {
    final current = start ? _workday.start : _workday.end;
    final use24h = ref.read(settingsProvider).use24h;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      helpText: start ? 'Workday starts' : 'Workday ends',
      // The dial and the typed time follow the app's 12/24-hour setting.
      // The stock picker's typing mode runs out of height in the smallest
      // window at double text size, so its text grows to 1.5x at most.
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(alwaysUse24HourFormat: use24h),
            child: child!,
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final minutes = picked.hour * 60 + picked.minute;
    final next = start
        ? (start: minutes, end: _workday.end)
        : (start: _workday.start, end: minutes);
    final error = workdayError(next.start, next.end);
    setState(() {
      _workday = next;
      _workdayError = error;
    });
    if (error == null) {
      await ref
          .read(settingsProvider.notifier)
          .update(
            (x) => x.copyWith(
              workdayStartMinutes: next.start,
              workdayEndMinutes: next.end,
            ),
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    final formats = ref.watch(dateFormatsProvider);
    String time(int minutes) =>
        formats.time(DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60));
    const workdayHelp =
        'Suggested time blocks for today are placed between the start and '
        'the end of your workday, around your events.';
    return Column(
      children: [
        SettingsGroup(
          title: 'Profile',
          children: [
            SettingRow(
              label: 'Your name',
              help: 'Used in greetings.',
              control: SizedBox(
                width: 260,
                child: TextField(
                  controller: _name,
                  maxLength: 40,
                  decoration: const InputDecoration(counterText: ''),
                  onChanged: (v) {
                    final name = v.trim();
                    if (name.isNotEmpty) {
                      ctrl.update((x) => x.copyWith(userName: name));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Work & personal',
          children: [
            SettingChoice<EnvironmentFilter>(
              label: 'Default view',
              help:
                  'Which environment the ALL | WORK | PERSONAL toggle starts on.',
              value: s.defaultEnvironment,
              options: {for (final e in EnvironmentFilter.values) e: e.label},
              onChanged: (v) {
                ctrl.update((x) => x.copyWith(defaultEnvironment: v));
                ref.read(environmentFilterProvider.notifier).set(v);
              },
            ),
            SettingChoice<LifeEnvironment>(
              label: 'New items go to',
              help:
                  'Used when nothing in what you type points to work or personal.',
              value: s.defaultCaptureEnvironment,
              options: {for (final e in LifeEnvironment.values) e: e.label},
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(defaultCaptureEnvironment: v)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Finance',
          children: [
            SettingRow(
              label: 'Default currency',
              help:
                  'New transactions start in this currency (three letters, '
                  'such as USD or EUR). Each one can use another; totals in '
                  'different currencies are shown side by side, never '
                  'converted.',
              control: SizedBox(
                width: 120,
                child: TextField(
                  key: const Key('settings-currency'),
                  controller: _currency,
                  maxLength: 3,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    counterText: '',
                    errorText: _badCurrency ? 'Three letters' : null,
                  ),
                  onChanged: (v) {
                    final code = normalizeCurrency(v);
                    setState(() => _badCurrency = code == null);
                    if (code != null) {
                      ctrl.update((x) => x.copyWith(currency: code));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Focus',
          children: [
            SettingRow(
              label: 'Pomodoro length',
              help:
                  'How long a Pomodoro block runs on the Focus page, in '
                  'whole minutes from ${pomodoroMinutesRange.min} to '
                  '${pomodoroMinutesRange.max}. A session already running '
                  'keeps the length it started with.',
              control: SizedBox(
                // Grows with the text size, so the message stays whole.
                width: MediaQuery.textScalerOf(context).scale(200),
                // Named for screen readers, which would otherwise hear only
                // the number and "min".
                child: Semantics(
                  label: 'Pomodoro length',
                  child: TextField(
                    key: const Key('settings-pomodoro-minutes'),
                    controller: _pomodoro,
                    maxLength: 3,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      counterText: '',
                      suffixText: 'min',
                      errorMaxLines: 3,
                      errorText: _badPomodoro
                          ? 'Whole minutes, ${pomodoroMinutesRange.min} to '
                                '${pomodoroMinutesRange.max}'
                          : null,
                    ),
                    onChanged: (v) {
                      final minutes = parsePomodoroMinutes(v);
                      setState(() => _badPomodoro = minutes == null);
                      if (minutes != null) {
                        ctrl.update(
                          (x) => x.copyWith(pomodoroMinutes: minutes),
                        );
                      }
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Planner',
          info: workdayHelp,
          children: [
            SettingRow(
              label: 'Workday starts',
              control: ValueButton(
                key: const Key('settings-workday-start'),
                tooltip: 'Pick when your workday starts',
                label: time(_workday.start),
                onPressed: () => _pickWorkday(start: true),
              ),
            ),
            SettingRow(
              label: 'Workday ends',
              control: ValueButton(
                key: const Key('settings-workday-end'),
                tooltip: 'Pick when your workday ends',
                label: time(_workday.end),
                onPressed: () => _pickWorkday(start: false),
              ),
            ),
            if (_workdayError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Insets.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _workdayError!,
                    key: const Key('settings-workday-error'),
                    style: context.text.bodySmall?.copyWith(
                      color: AppPalette.dangerText(
                        isDark: context.glass.isDark,
                      ),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        SettingsGroup(
          title: 'Date & time',
          children: [
            SettingChoice<int>(
              label: 'Week starts on',
              value: s.weekStart,
              options: const {
                DateTime.monday: 'Monday',
                DateTime.sunday: 'Sunday',
                DateTime.saturday: 'Saturday',
              },
              onChanged: (v) => ctrl.update((x) => x.copyWith(weekStart: v)),
            ),
            SettingChoice<bool>(
              label: 'Time format',
              value: s.use24h,
              options: const {false: '1:30 PM', true: '13:30'},
              onChanged: (v) => ctrl.update((x) => x.copyWith(use24h: v)),
            ),
            SettingChoice<bool>(
              label: 'Date format',
              help:
                  'Also decides how numeric dates like 05/06 are read in quick capture.',
              value: s.dayFirst,
              options: const {true: '31 Dec', false: 'Dec 31'},
              onChanged: (v) => ctrl.update((x) => x.copyWith(dayFirst: v)),
            ),
          ],
        ),
      ],
    );
  }
}
