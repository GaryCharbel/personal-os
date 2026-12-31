import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_row.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import '../../../data/repositories/recurring_repository.dart';
import '../application/bill_actions.dart';
import '../application/bills.dart';
import '../application/finance.dart';
import 'transaction_editor.dart';

/// Opens the editor for a new bill, or to change [bill]. A new one is on
/// the side being viewed (when both are shown, the editor asks), in the
/// default currency, first due today, monthly.
Future<void> showBillEditor(BuildContext context, {RecurringItem? bill}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final draft = bill != null
      ? BillDraft.of(bill)
      : BillDraft.fresh(
          environment: container.read(environmentFilterProvider).environment,
          currency: container.read(settingsProvider).currency,
          today: container.read(todayProvider),
        );
  // The page's actions report through the app's messenger, which outlives
  // the dialog.
  final actions = BillActions.of(context);
  return showAppDialog<void>(
    context: context,
    builder: (_) => BillEditor(initial: draft, bill: bill, actions: actions),
  );
}

class BillEditor extends ConsumerStatefulWidget {
  const BillEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.bill,
  });

  final BillDraft initial;
  final BillActions actions;

  /// The bill being changed; null for a new one.
  final RecurringItem? bill;

  @override
  ConsumerState<BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends ConsumerState<BillEditor> {
  late BillDraft _d = widget.initial;
  late final _name = TextEditingController(text: widget.initial.name);
  late final _amount = TextEditingController(text: widget.initial.amount);
  late final _currency = TextEditingController(text: widget.initial.currency);
  late final _category = TextEditingController(text: widget.initial.category);
  late final _every = TextEditingController(text: widget.initial.every);
  final _categoryFocus = FocusNode();
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.bill != null;

  BillDraft get _current => _d.copyWith(
    name: _name.text,
    amount: _amount.text,
    currency: _currency.text,
    category: _category.text,
    every: _every.text,
  );

  bool get _dirty => _current.differsFrom(widget.initial);

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _currency.dispose();
    _category.dispose();
    _every.dispose();
    _categoryFocus.dispose();
    super.dispose();
  }

  void _set(BillDraft d) => setState(() {
    _d = d;
    // Once a problem is showing, keep it current as they fix it.
    if (_problem != null) _problem = _current.problem;
  });

  /// After each keystroke: the preview, and a problem on show, follow
  /// what's typed.
  void _typed() => _set(_d);

  Future<void> _save() async {
    if (_saving) return;
    final draft = _current;
    final problem = draft.problem;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    // Nothing changed: there's nothing to save.
    if (_editing && !_dirty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.save(draft, editing: widget.bill);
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

  /// Closes without saving; asks first when something would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await confirmDiscard(
        context,
        title: _editing ? 'Discard your changes?' : 'Discard this bill?',
        message: 'What you typed hasn’t been saved.',
      );
      if (!discard || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDue() async {
    final p = await showDatePicker(
      context: context,
      initialDate: _d.due,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (p != null) _set(_d.copyWith(due: p));
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final side = d.environment;
    // Suggestions come from the chosen side only: none before one is
    // picked, so Work and Personal categories never mix.
    final used = side == null
        ? const <CategoryUse>[]
        : ref.watch(financeCategoriesProvider(side)).value ?? const [];
    final current = _current;
    final preview = current.preview;
    final decimals = currencyDecimals(current.currencyCode ?? 'USD');
    // (the name is asked for first, in the problem line)
    final sideMissing =
        _problem != null && side == null && current.name.trim().isNotEmpty;
    final one = current.interval == 1;
    final g = context.glass;
    final today = ref.watch(todayProvider);
    return PopScope(
      // Escape and Cancel go through [_leave].
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: AlertDialog(
          key: const Key('bill-editor'),
          title: InfoTitle(
            _editing ? 'Edit bill' : 'New bill',
            info:
                'Something paid or received on a schedule: rent, internet, a '
                'subscription. Mark paid on the Bills view records each '
                'payment in the Month view on its due day. Enter in a field '
                'or Ctrl+Enter saves; Escape closes.',
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('bill-name'),
                    controller: _name,
                    autofocus: true,
                    maxLength: maxBillNameLength,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => _typed(),
                    onSubmitted: (_) => _save(),
                    style: context.text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      hintText: 'Rent, Internet, Design tool',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: Insets.sm),
                  // Segmented buttons, not the app's SegmentToggle: each
                  // choice is a tab stop picked with Space or Enter, and
                  // the side can show "none picked yet".
                  FormRow(
                    label: 'Type',
                    children: [
                      SegmentedButton<MoneyDirection>(
                        key: const Key('bill-direction'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: MoneyDirection.expense,
                            icon: Icon(Icons.south_east_rounded, size: 16),
                            label: Text('Expense'),
                            tooltip: 'A bill you pay',
                          ),
                          ButtonSegment(
                            value: MoneyDirection.income,
                            icon: Icon(Icons.north_east_rounded, size: 16),
                            label: Text('Income'),
                            tooltip: 'Money you receive on a schedule',
                          ),
                        ],
                        selected: {d.direction},
                        onSelectionChanged: (v) =>
                            _set(_d.copyWith(direction: v.first)),
                      ),
                    ],
                  ),
                  // Viewing both sides, a new one starts on neither:
                  // saving asks for one, outlined here.
                  FormRow(
                    label: 'For',
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(Radii.xl),
                              border: Border.all(
                                width: 2,
                                color: sideMissing
                                    ? AppPalette.danger
                                    : Colors.transparent,
                              ),
                            ),
                            child: SegmentedButton<LifeEnvironment>(
                              key: const Key('bill-environment'),
                              showSelectedIcon: false,
                              emptySelectionAllowed: side == null,
                              segments: [
                                for (final e in LifeEnvironment.values)
                                  ButtonSegment(
                                    value: e,
                                    label: Text(e.label),
                                    tooltip: '${e.label} money (kept apart)',
                                  ),
                              ],
                              selected: {?side},
                              onSelectionChanged: (v) {
                                if (v.isNotEmpty) {
                                  _set(_d.copyWith(environment: v.first));
                                }
                              },
                            ),
                          ),
                          if (sideMissing)
                            Padding(
                              padding: const EdgeInsets.only(top: Insets.xs),
                              child: Text(
                                _problem!,
                                key: const Key('bill-environment-missing'),
                                style: context.text.bodySmall?.copyWith(
                                  color: AppPalette.dangerText(
                                    isDark: g.isDark,
                                  ),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('bill-amount'),
                          controller: _amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textInputAction: TextInputAction.done,
                          onChanged: (_) => _typed(),
                          onSubmitted: (_) => _save(),
                          style: context.text.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            // Short, so it stays whole with large text;
                            // the preview below says how often.
                            labelText: 'Amount',
                            hintText: decimals == 0
                                ? '0'
                                : '0.${'0' * decimals}',
                            // What will be saved, before it is.
                            helperText: preview ?? ' ',
                            helperMaxLines: 2,
                            helperStyle: context.text.bodySmall?.copyWith(
                              color: g.textPrimary,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: Insets.md),
                      SizedBox(
                        // Room for three capitals and the label, also with
                        // large text.
                        width: MediaQuery.textScalerOf(context).scale(96),
                        child: Tooltip(
                          message:
                              'Three letters, such as USD or EUR. Totals '
                              'in different currencies stay apart.',
                          child: TextField(
                            key: const Key('bill-currency'),
                            controller: _currency,
                            maxLength: 3,
                            textCapitalization: TextCapitalization.characters,
                            // Shown in capitals as typed (nothing dropped).
                            inputFormatters: [
                              TextInputFormatter.withFunction(
                                (_, v) =>
                                    v.copyWith(text: v.text.toUpperCase()),
                              ),
                            ],
                            onChanged: (_) => _typed(),
                            onSubmitted: (_) => _save(),
                            style: context.text.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Currency',
                              counterText: '',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.sm),
                  Autocomplete<String>(
                    textEditingController: _category,
                    focusNode: _categoryFocus,
                    optionsBuilder: (v) => categorySuggestions(used, v.text),
                    optionsViewBuilder: (context, onSelected, options) =>
                        CategoryOptions(
                          options: options.toList(),
                          onSelected: onSelected,
                        ),
                    fieldViewBuilder: (context, controller, focus, submit) =>
                        TextField(
                          key: const Key('bill-category'),
                          controller: controller,
                          focusNode: focus,
                          maxLength: maxCategoryLength,
                          onChanged: (_) => _typed(),
                          onSubmitted: (_) => submit(),
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            hintText: 'Bills',
                            counterText: '',
                          ),
                        ),
                  ),
                  const SizedBox(height: Insets.sm),
                  FormRow(
                    label: _editing ? 'Next due' : 'First due',
                    children: [
                      ValueButton(
                        key: const Key('bill-due'),
                        tooltip: _editing
                            ? 'Pick when the next payment is due. A new date '
                                  'starts the series there.'
                            : 'Pick when the first payment is due',
                        label: billDate(d.due, today),
                        onPressed: _pickDue,
                      ),
                    ],
                  ),
                  FormRow(
                    label: 'Repeats',
                    children: [
                      // With large text the unit goes under the number
                      // rather than past the edge.
                      Wrap(
                        spacing: Insets.sm,
                        runSpacing: Insets.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Every',
                            style: context.text.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(
                            width: MediaQuery.textScalerOf(context).scale(52),
                            child: Tooltip(
                              message:
                                  'How many weeks, months or years between '
                                  'payments: 1 to $maxBillInterval',
                              child: TextField(
                                key: const Key('bill-every'),
                                controller: _every,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                maxLength: 2,
                                onChanged: (_) => _typed(),
                                onSubmitted: (_) => _save(),
                                style: context.text.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                                decoration: const InputDecoration(
                                  counterText: '',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ),
                          DropdownButton<BillRepeat>(
                            key: const Key('bill-repeat'),
                            value: d.repeat,
                            onChanged: (r) {
                              if (r != null) _set(_d.copyWith(repeat: r));
                            },
                            items: [
                              for (final r in BillRepeat.values)
                                DropdownMenuItem(
                                  value: r,
                                  child: Text(
                                    one ? r.unit : '${r.unit}s',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.xs),
                  Tooltip(
                    message:
                        'A service you subscribe to, such as software or '
                        'streaming. Subscriptions are kept apart so their '
                        'monthly cost can be added up.',
                    child: CheckboxListTile(
                      key: const Key('bill-subscription'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: d.isSubscription,
                      onChanged: (v) =>
                          _set(_d.copyWith(isSubscription: v ?? false)),
                      title: Text(
                        'This is a subscription',
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (_problem != null && !sideMissing) ...[
                    const SizedBox(height: Insets.sm),
                    Row(
                      key: const Key('bill-problem'),
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: AppPalette.dangerText(isDark: g.isDark),
                        ),
                        const SizedBox(width: Insets.sm),
                        Expanded(
                          child: Text(
                            _problem!,
                            style: context.text.bodyMedium?.copyWith(
                              color: AppPalette.dangerText(isDark: g.isDark),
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
              key: const Key('bill-cancel'),
              onPressed: _leave,
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Save (Enter in a field, or Ctrl+Enter)',
              child: FilledButton(
                key: const Key('bill-save'),
                onPressed: _saving ? null : _save,
                child: Text(_editing ? 'Save' : 'Add bill'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
