import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/form_row.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import '../application/finance.dart';
import '../application/finance_actions.dart';

/// Opens the editor for a new transaction, or to change [transaction]. A
/// new one is on the side being viewed (when both are shown, the editor
/// asks), in the default currency, on [day] or today.
Future<void> showTransactionEditor(
  BuildContext context, {
  MoneyTransaction? transaction,
  DateTime? day,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final draft = transaction != null
      ? TransactionDraft.of(transaction)
      : TransactionDraft.fresh(
          environment: container.read(environmentFilterProvider).environment,
          currency: container.read(settingsProvider).currency,
          today: day ?? container.read(todayProvider),
        );
  // The page's actions report through the app's messenger, which outlives
  // the dialog.
  final actions = FinanceActions.of(context);
  return showDialog<void>(
    context: context,
    builder: (_) => TransactionEditor(
      initial: draft,
      transaction: transaction,
      actions: actions,
    ),
  );
}

class TransactionEditor extends ConsumerStatefulWidget {
  const TransactionEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.transaction,
  });

  final TransactionDraft initial;
  final FinanceActions actions;

  /// The transaction being changed; null for a new one.
  final MoneyTransaction? transaction;

  @override
  ConsumerState<TransactionEditor> createState() => _TransactionEditorState();
}

class _TransactionEditorState extends ConsumerState<TransactionEditor> {
  late TransactionDraft _d = widget.initial;
  late final _amount = TextEditingController(text: widget.initial.amount);
  late final _currency = TextEditingController(text: widget.initial.currency);
  late final _category = TextEditingController(text: widget.initial.category);
  late final _note = TextEditingController(text: widget.initial.note);
  final _categoryFocus = FocusNode();
  final _amountFocus = FocusNode();
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.transaction != null;

  TransactionDraft get _current => _d.copyWith(
    amount: _amount.text,
    currency: _currency.text,
    category: _category.text,
    note: _note.text,
  );

  bool get _dirty => _current.differsFrom(widget.initial);

  @override
  void dispose() {
    _amount.dispose();
    _currency.dispose();
    _category.dispose();
    _note.dispose();
    _categoryFocus.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  void _set(TransactionDraft d) => setState(() {
    _d = d;
    // Once a problem is showing, keep it current as they fix it.
    if (_problem != null) _problem = _current.problem;
  });

  /// After each keystroke: a problem on show follows what's typed.
  void _typed() {
    if (_problem != null) _set(_d);
  }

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
      saved = await widget.actions.save(draft, editing: widget.transaction);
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
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('finance-discard'),
          title: Text(
            _editing ? 'Discard your changes?' : 'Discard this transaction?',
          ),
          content: const Text('What you typed hasn’t been saved.'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              key: const Key('finance-discard-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDay() async {
    final p = await showDatePicker(
      context: context,
      initialDate: _d.day,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (p != null) _set(_d.copyWith(day: p));
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final used =
        ref.watch(financeCategoriesProvider(d.environment)).value ?? const [];
    final income = d.direction == MoneyDirection.income;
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
          key: const Key('finance-editor'),
          title: Text(_editing ? 'Edit transaction' : 'New transaction'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: Insets.md,
                    runSpacing: Insets.sm,
                    children: [
                      // Segmented buttons: each choice is a tab stop,
                      // picked with Space or Enter.
                      SegmentedButton<MoneyDirection>(
                        key: const Key('finance-direction'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: MoneyDirection.expense,
                            icon: Icon(Icons.south_east_rounded, size: 16),
                            label: Text('Expense'),
                            tooltip: 'Money that went out',
                          ),
                          ButtonSegment(
                            value: MoneyDirection.income,
                            icon: Icon(Icons.north_east_rounded, size: 16),
                            label: Text('Income'),
                            tooltip: 'Money that came in',
                          ),
                        ],
                        selected: {d.direction},
                        onSelectionChanged: (v) =>
                            _set(_d.copyWith(direction: v.first)),
                      ),
                      // Viewing both sides, a new one starts on neither:
                      // saving asks for one.
                      SegmentedButton<LifeEnvironment>(
                        key: const Key('finance-environment'),
                        showSelectedIcon: false,
                        emptySelectionAllowed: d.environment == null,
                        segments: [
                          for (final e in LifeEnvironment.values)
                            ButtonSegment(
                              value: e,
                              label: Text(e.label),
                              tooltip: '${e.label} money (kept apart)',
                            ),
                        ],
                        selected: {?d.environment},
                        onSelectionChanged: (v) {
                          if (v.isNotEmpty) {
                            _set(_d.copyWith(environment: v.first));
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('finance-amount'),
                          controller: _amount,
                          focusNode: _amountFocus,
                          autofocus: true,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp('[0-9.,]'),
                            ),
                            LengthLimitingTextInputFormatter(24),
                          ],
                          textInputAction: TextInputAction.done,
                          onChanged: (_) => _typed(),
                          onSubmitted: (_) => _save(),
                          style: context.text.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            labelText: income ? 'Amount in' : 'Amount out',
                            hintText: '0.00',
                          ),
                        ),
                      ),
                      const SizedBox(width: Insets.md),
                      SizedBox(
                        width: 96,
                        child: Tooltip(
                          message:
                              'Three letters, such as USD or EUR. Totals '
                              'in different currencies stay apart.',
                          child: TextField(
                            key: const Key('finance-currency'),
                            controller: _currency,
                            maxLength: 3,
                            textCapitalization: TextCapitalization.characters,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp('[A-Za-z]'),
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
                  const SizedBox(height: Insets.md),
                  Autocomplete<String>(
                    textEditingController: _category,
                    focusNode: _categoryFocus,
                    optionsBuilder: (v) => categorySuggestions(used, v.text),
                    optionsViewBuilder: (context, onSelected, options) =>
                        _CategoryOptions(
                          options: options.toList(),
                          onSelected: onSelected,
                        ),
                    fieldViewBuilder: (context, controller, focus, submit) =>
                        TextField(
                          key: const Key('finance-category'),
                          controller: controller,
                          focusNode: focus,
                          maxLength: maxCategoryLength,
                          onChanged: (_) => _typed(),
                          onSubmitted: (_) => submit(),
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            hintText: 'General',
                            counterText: '',
                          ),
                        ),
                  ),
                  const SizedBox(height: Insets.sm),
                  FormRow(
                    label: 'Day',
                    children: [
                      ValueButton(
                        key: const Key('finance-day'),
                        tooltip: 'Pick the day it happened',
                        label: DateFormat('EEE d MMM yyyy').format(d.day),
                        onPressed: _pickDay,
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.sm),
                  TextField(
                    key: const Key('finance-note'),
                    controller: _note,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: maxNoteLength,
                    decoration: const InputDecoration(
                      hintText: 'Note',
                      counterText: '',
                    ),
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: Insets.md),
                    Row(
                      key: const Key('finance-problem'),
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
              key: const Key('finance-cancel'),
              onPressed: _leave,
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Save (Ctrl+Enter)',
              child: FilledButton(
                key: const Key('finance-save'),
                onPressed: _saving ? null : _save,
                child: Text(_editing ? 'Save' : 'Add'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The category suggestions under the field, styled like the app's menus.
/// The one the arrow keys are on is filled in; Enter picks it.
class _CategoryOptions extends StatelessWidget {
  const _CategoryOptions({required this.options, required this.onSelected});

  final List<String> options;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final menu = Theme.of(context).popupMenuTheme;
    final highlighted = AutocompleteHighlightedOption.of(context);
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: Insets.xs),
        // The app's soft card shadow (a Material elevation draws a hard
        // dark band here).
        child: OuterShadow(
          borderRadius: BorderRadius.circular(Radii.md),
          shadows: [
            BoxShadow(
              color: g.shadow,
              blurRadius: 18,
              spreadRadius: -6,
              offset: const Offset(0, 8),
            ),
          ],
          child: Material(
            key: const Key('finance-category-options'),
            color: menu.color,
            shape: menu.shape,
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: Insets.xs),
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, i) {
                  final option = options[i];
                  return InkWell(
                    onTap: () => onSelected(option),
                    child: Container(
                      color: i == highlighted
                          ? g.accent.withValues(alpha: 0.16)
                          : null,
                      padding: const EdgeInsets.symmetric(
                        horizontal: Insets.lg,
                        vertical: Insets.sm + 2,
                      ),
                      child: Text(
                        option,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: g.textPrimary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
