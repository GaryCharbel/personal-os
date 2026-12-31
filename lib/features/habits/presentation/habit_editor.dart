import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_row.dart';
import '../../../data/db/app_database.dart';
import '../application/habit_actions.dart';
import '../application/habit_draft.dart';

/// Opens the editor for a new habit, or to change [habit].
Future<void> showHabitEditor(BuildContext context, {Habit? habit}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final draft = habit != null
      ? HabitDraft.of(habit)
      : HabitDraft.fresh(
          container.read(environmentFilterProvider).environment ??
              LifeEnvironment.personal,
        );
  // The actions report through the app's messenger, which outlives the
  // dialog.
  final actions = HabitActions.of(context);
  return showAppDialog<void>(
    context: context,
    builder: (_) => HabitEditor(initial: draft, habit: habit, actions: actions),
  );
}

class HabitEditor extends StatefulWidget {
  const HabitEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.habit,
  });

  final HabitDraft initial;
  final HabitActions actions;

  /// The habit being changed; null for a new one.
  final Habit? habit;

  @override
  State<HabitEditor> createState() => _HabitEditorState();
}

class _HabitEditorState extends State<HabitEditor> {
  late HabitDraft _d = widget.initial;
  late final _name = TextEditingController(text: widget.initial.name);
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.habit != null;

  HabitDraft get _current => _d.copyWith(name: _name.text);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(HabitDraft d) => setState(() {
    _d = d;
    // Once a problem is showing, keep it current as they fix it.
    if (_problem != null) _problem = d.copyWith(name: _name.text).problem;
  });

  Future<void> _save() async {
    if (_saving) return;
    final draft = _current;
    final problem = draft.problem;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.save(draft, editing: widget.habit);
    } finally {
      // Whatever happened, the form is usable again (or closed).
      if (mounted) {
        if (saved) {
          Navigator.of(context).pop();
        } else {
          setState(() => _saving = false);
        }
      }
    }
  }

  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _dayLong = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: AlertDialog(
        key: const Key('habit-editor'),
        title: Text(_editing ? 'Edit habit' : 'New habit'),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('habit-name'),
                  controller: _name,
                  autofocus: true,
                  maxLength: HabitDraft.maxName,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  onChanged: (_) {
                    if (_problem != null) _set(_d);
                  },
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Habit name (Gym, Reading, …)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: Insets.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    message: _editing
                        ? 'A habit stays on the side it was created on'
                        : 'Work or Personal',
                    child: IgnorePointer(
                      ignoring: _editing,
                      child: Opacity(
                        opacity: _editing ? 0.6 : 1,
                        child: SegmentToggle<LifeEnvironment>(
                          value: d.environment,
                          options: [
                            for (final e in LifeEnvironment.values)
                              SegmentOption(e, e.label.toUpperCase()),
                          ],
                          onChanged: (e) => _set(d.copyWith(environment: e)),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Insets.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    message:
                        'Every day, a number of times a week (on any days), '
                        'or on the days you pick.\n'
                        'A change applies to its past days too.',
                    child: SegmentToggle<HabitSchedule>(
                      key: const Key('habit-schedule'),
                      value: d.schedule,
                      options: const [
                        SegmentOption(HabitSchedule.daily, 'EVERY DAY'),
                        SegmentOption(HabitSchedule.weekly, 'TIMES A WEEK'),
                        SegmentOption(HabitSchedule.custom, 'CHOSEN DAYS'),
                      ],
                      onChanged: (s) => _set(d.copyWith(schedule: s)),
                    ),
                  ),
                ),
                if (d.schedule == HabitSchedule.weekly)
                  FormRow(
                    label: 'How often',
                    children: [
                      IconButton(
                        key: const Key('habit-times-less'),
                        tooltip: 'Fewer times a week',
                        icon: const Icon(Icons.remove_rounded, size: 18),
                        onPressed: d.timesPerWeek <= 1
                            ? null
                            : () => _set(
                                d.copyWith(timesPerWeek: d.timesPerWeek - 1),
                              ),
                      ),
                      Text(
                        d.timesPerWeek == 1
                            ? 'Once a week'
                            : '${d.timesPerWeek} times a week',
                        key: const Key('habit-times'),
                        style: context.text.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      IconButton(
                        key: const Key('habit-times-more'),
                        tooltip: 'More times a week',
                        icon: const Icon(Icons.add_rounded, size: 18),
                        onPressed: d.timesPerWeek >= 7
                            ? null
                            : () => _set(
                                d.copyWith(timesPerWeek: d.timesPerWeek + 1),
                              ),
                      ),
                    ],
                  ),
                if (d.schedule == HabitSchedule.custom)
                  Padding(
                    padding: const EdgeInsets.only(top: Insets.md),
                    child: Wrap(
                      key: const Key('habit-days'),
                      spacing: Insets.xs,
                      runSpacing: Insets.xs,
                      children: [
                        for (var day = 1; day <= 7; day++)
                          Tooltip(
                            message: _dayLong[day - 1],
                            child: FilterChip(
                              key: Key('habit-day-$day'),
                              label: Text(
                                _dayNames[day - 1],
                                style: TextStyle(
                                  fontWeight: d.weekdays.contains(day)
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: d.weekdays.contains(day)
                                      ? context.glass.textPrimary
                                      : context.glass.textSecondary,
                                ),
                              ),
                              selected: d.weekdays.contains(day),
                              showCheckmark: false,
                              selectedColor: context.glass.accent.withValues(
                                alpha: 0.35,
                              ),
                              // A picked day is outlined in the accent
                              // (not told apart by its fill alone).
                              side: BorderSide(
                                color: d.weekdays.contains(day)
                                    ? context.glass.accent
                                    : context.glass.border,
                                width: d.weekdays.contains(day) ? 1.8 : 1,
                              ),
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => _set(d.toggleWeekday(day)),
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: Insets.sm),
                FormRow(
                  label: 'Colour',
                  children: [
                    _ColorRow(
                      value: d.color,
                      onChanged: (c) => _set(_d.copyWith(color: c)),
                    ),
                  ],
                ),
                if (_problem != null) ...[
                  const SizedBox(height: Insets.md),
                  Row(
                    key: const Key('habit-problem'),
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: AppPalette.danger,
                      ),
                      const SizedBox(width: Insets.sm),
                      Expanded(
                        child: Text(
                          _problem!,
                          style: context.text.bodyMedium?.copyWith(
                            color: AppPalette.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Tooltip(
            message: 'Save (Ctrl+Enter)',
            child: FilledButton(
              key: const Key('habit-save'),
              onPressed: _saving ? null : _save,
              child: Text(_editing ? 'Save' : 'Add habit'),
            ),
          ),
        ],
      ),
    );
  }
}

/// The habit's colour: one of the app's swatches.
class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Wrap(
      spacing: Insets.xs,
      children: [
        for (final (i, c) in AppPalette.swatches.indexed)
          Tooltip(
            message: AppPalette.swatchNames[i],
            child: Semantics(
              button: true,
              selected: c.toARGB32() == (value | 0xFF000000),
              label: AppPalette.swatchNames[i],
              child: InkWell(
                key: Key('habit-color-$i'),
                customBorder: const CircleBorder(),
                onTap: () => onChanged(c.toARGB32()),
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2,
                      color: c.toARGB32() == (value | 0xFF000000)
                          ? g.textPrimary
                          : Colors.transparent,
                    ),
                  ),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
