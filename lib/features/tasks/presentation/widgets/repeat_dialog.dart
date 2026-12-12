import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../domain/models/recurrence_rule.dart';

/// What the repeat dialog returns: a rule, or null to stop repeating.
class RepeatResult {
  const RepeatResult(this.rule);
  final RecurrenceRule? rule;
}

enum _Ends { never, after, on }

/// Edits how something repeats (tasks, events): frequency, interval,
/// weekdays and when it ends. Returns a [RepeatResult], or null when
/// cancelled. Callers inside a re-themed area (the details panel) wrap it in
/// the app's normal theme.
class RepeatDialog extends StatefulWidget {
  const RepeatDialog({super.key, required this.initial, required this.starts});
  final RecurrenceRule? initial;

  /// The series' first date: an end date can't be before it.
  final DateTime starts;

  @override
  State<RepeatDialog> createState() => _RepeatDialogState();
}

class _RepeatDialogState extends State<RepeatDialog> {
  late RecurrenceFrequency _frequency =
      widget.initial?.frequency ?? RecurrenceFrequency.weekly;
  late int _interval = widget.initial?.interval ?? 1;
  late final Set<int> _weekdays = {...?widget.initial?.weekdays};
  late _Ends _ends = widget.initial?.count != null
      ? _Ends.after
      : widget.initial?.until != null
      ? _Ends.on
      : _Ends.never;
  late int _count = widget.initial?.count ?? 10;
  late DateTime _until =
      widget.initial?.until ?? widget.starts.startOfDay.addDays(90);

  /// What's typed in the number fields (validated, never silently ignored).
  late String _intervalText = '$_interval';
  late String _countText = '$_count';

  static int? _parse(String text, int max) {
    final n = int.tryParse(text.trim());
    return n != null && n >= 1 && n <= max ? n : null;
  }

  String? get _intervalError =>
      _parse(_intervalText, 99) == null ? '1–99' : null;
  String? get _countError =>
      _ends == _Ends.after && _parse(_countText, 999) == null ? '1–999' : null;
  String? get _untilError =>
      _ends == _Ends.on && _until.isBefore(widget.starts.startOfDay)
      ? 'Before the first date'
      : null;
  bool get _valid =>
      _intervalError == null && _countError == null && _untilError == null;

  RecurrenceRule get _rule => RecurrenceRule(
    frequency: _frequency,
    interval: _interval,
    weekdays: _frequency == RecurrenceFrequency.weekly
        ? (_weekdays.toList()..sort())
        : const [],
    count: _ends == _Ends.after ? _count : null,
    until: _ends == _Ends.on
        ? DateTime(_until.year, _until.month, _until.day, 23, 59, 59)
        // A rule made elsewhere with both limits keeps its end date.
        : _ends == _Ends.after && widget.initial?.count != null
        ? widget.initial?.until
        : null,
  );

  static const _unit = {
    RecurrenceFrequency.daily: ('day', 'days'),
    RecurrenceFrequency.weekly: ('week', 'weeks'),
    RecurrenceFrequency.monthly: ('month', 'months'),
    RecurrenceFrequency.yearly: ('year', 'years'),
  };

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Repeat'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Every'),
                const SizedBox(width: Insets.sm),
                SizedBox(
                  width: 64,
                  child: TextFormField(
                    key: const Key('repeat-interval'),
                    initialValue: '$_interval',
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(errorText: _intervalError),
                    onChanged: (v) => setState(() {
                      _intervalText = v;
                      _interval = _parse(v, 99) ?? _interval;
                    }),
                  ),
                ),
                const SizedBox(width: Insets.sm),
                DropdownButton<RecurrenceFrequency>(
                  value: _frequency,
                  onChanged: (f) => setState(() => _frequency = f!),
                  items: [
                    for (final f in RecurrenceFrequency.values)
                      DropdownMenuItem(
                        value: f,
                        child: Text(
                          _interval == 1 ? _unit[f]!.$1 : _unit[f]!.$2,
                        ),
                      ),
                  ],
                ),
              ],
            ),
            if (_frequency == RecurrenceFrequency.weekly) ...[
              const SizedBox(height: Insets.md),
              const Text('On'),
              const SizedBox(height: Insets.xs),
              Wrap(
                spacing: 6,
                children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(
                        const [
                          'Mon',
                          'Tue',
                          'Wed',
                          'Thu',
                          'Fri',
                          'Sat',
                          'Sun',
                        ][d - 1],
                      ),
                      selected: _weekdays.contains(d),
                      onSelected: (on) => setState(
                        () => on ? _weekdays.add(d) : _weekdays.remove(d),
                      ),
                    ),
                ],
              ),
              Text(
                'None picked: the same weekday as the due date.',
                style: context.text.bodySmall?.copyWith(
                  color: context.glass.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: Insets.md),
            const Text('Ends'),
            RadioGroup<_Ends>(
              groupValue: _ends,
              onChanged: (e) => setState(() => _ends = e!),
              child: Column(
                children: [
                  const RadioListTile<_Ends>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _Ends.never,
                    title: Text('Never'),
                  ),
                  RadioListTile<_Ends>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _Ends.after,
                    title: Row(
                      children: [
                        const Text('After'),
                        const SizedBox(width: Insets.sm),
                        SizedBox(
                          width: 56,
                          child: TextFormField(
                            initialValue: '$_count',
                            enabled: _ends == _Ends.after,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(errorText: _countError),
                            onChanged: (v) => setState(() {
                              _countText = v;
                              _count = _parse(v, 999) ?? _count;
                            }),
                          ),
                        ),
                        const SizedBox(width: Insets.sm),
                        const Text('times'),
                      ],
                    ),
                  ),
                  RadioListTile<_Ends>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _Ends.on,
                    title: Row(
                      children: [
                        const Text('On'),
                        const SizedBox(width: Insets.sm),
                        TextButton(
                          onPressed: _ends != _Ends.on
                              ? null
                              : () async {
                                  final first = widget.starts.startOfDay;
                                  final d = await showDatePicker(
                                    context: context,
                                    initialDate: _until.isBefore(first)
                                        ? first
                                        : _until,
                                    // Not before the series starts.
                                    firstDate: first,
                                    lastDate: DateTime(2100),
                                  );
                                  if (d != null) setState(() => _until = d);
                                },
                          child: Text(
                            '${_until.year}-${_until.month.toString().padLeft(2, '0')}-${_until.day.toString().padLeft(2, '0')}',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Insets.sm),
            if (_untilError != null)
              Text(
                'The end date is before the first date '
                '(${widget.starts.year}-${widget.starts.month.toString().padLeft(2, '0')}-${widget.starts.day.toString().padLeft(2, '0')}): '
                'pick a later one.',
                style: context.text.bodySmall?.copyWith(
                  color: AppPalette.danger,
                ),
              ),
            Text(
              _rule.describe(),
              key: const Key('repeat-preview'),
              style: context.text.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.initial != null)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(const RepeatResult(null)),
            child: const Text('Stop repeating'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          // Fix the highlighted fields first.
          onPressed: _valid
              ? () => Navigator.of(context).pop(RepeatResult(_rule))
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
