import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import '../../../services/logger.dart';
import 'finance.dart';

/// User-facing finance operations: each reports what happened (with Undo
/// where something is removed) or an actionable error. Like the other
/// actions, they hold the app's container and messenger so messages
/// survive the dialog or row going away.
class FinanceActions {
  FinanceActions._(this._container, this._messenger);

  factory FinanceActions.of(BuildContext context) => FinanceActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  FinanceRepository get _repo => _container.read(financeRepositoryProvider);

  void _error(String message) {
    if (_messenger.mounted) Toast.errorOn(_messenger, message);
  }

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on FinanceException catch (e) {
      _error(e.message);
      return null;
    } on Object catch (e, st) {
      log.error('finance action failed: $what', e, st);
      _error(
        "Couldn't $what: $e. Nothing was changed. Try again; if it keeps "
        'failing, restart Personal OS and check Settings → Data.',
      );
      return null;
    }
  }

  void _say(String message, {Future<void> Function()? undo}) {
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      message,
      undo: undo != null,
      action: undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () => _guard('undo that', () async {
                await undo();
                return true;
              }),
            ),
    );
  }

  /// "12.50 USD, Groceries": what a message calls [t].
  static String describe(MoneyTransaction t) =>
      '${formatAmount(t.amountMinor, t.currency)}, ${t.category}';

  /// Saves [draft] (already checked: its `problem` is null): a new
  /// transaction, or the changes to [editing]. False when it wasn't saved;
  /// the reason has been shown.
  Future<bool> save(TransactionDraft draft, {MoneyTransaction? editing}) async {
    final env = draft.environment!;
    final code = draft.currencyCode!;
    final minor = draft.amountMinor!;
    final day = dayKey(draft.day);
    final saved = await _guard('save it', () async {
      if (editing == null) {
        await _repo.create(
          environment: env,
          direction: draft.direction,
          amountMinor: minor,
          currency: code,
          day: day,
          category: draft.category,
          note: draft.note,
        );
        return true;
      }
      return _repo.update(
        editing.id,
        environment: env,
        direction: draft.direction,
        amountMinor: minor,
        currency: code,
        day: day,
        category: draft.category,
        note: draft.note,
      );
    });
    if (saved == null) return false;
    if (!saved) {
      _error(
        'That transaction no longer exists, so it wasn’t saved. Close this '
        'and add it again if you still need it.',
      );
      return false;
    }
    final what = formatAmount(minor, code);
    final category = draft.category.trim().isEmpty
        ? 'General'
        : draft.category.trim();
    // Saved in a month that isn't on screen: say where it went.
    final shown = _container.read(financeMonthProvider);
    final elsewhere = isSameMonth(draft.day, shown)
        ? ''
        : ' It’s in ${DateFormat('MMMM yyyy').format(draft.day)}.';
    // Saved on the side that isn't on screen: say so, or it just vanishes.
    final viewed = _container.read(environmentFilterProvider).environment;
    final otherSide = viewed == null || viewed == env
        ? ''
        : ' It’s under ${env.label}.';
    final kind = draft.direction == MoneyDirection.income
        ? 'income'
        : 'expense';
    _say(
      editing == null
          ? 'Added $kind: $what, $category.$elsewhere$otherSide'
          : 'Saved: $what, $category.$elsewhere$otherSide',
    );
    return true;
  }

  /// Deletes [t], with Undo.
  Future<void> delete(MoneyTransaction t) async {
    final ok = await _guard('delete it', () => _repo.softDelete(t.id));
    if (ok == null) return;
    if (!ok) {
      _error('That transaction was already deleted, so nothing was changed.');
      return;
    }
    _say(
      'Deleted ${describe(t)}.',
      undo: () async {
        if (await _repo.restore(t.id)) return;
        // Not deleted any more: already back (restored from the Archive
        // meanwhile), so there's nothing to undo; else it's gone for good.
        final now = await _repo.getTransaction(t.id);
        if (now == null || now.deletedAt != null) {
          _error(
            'Couldn’t bring back ${describe(t)}: it has been removed for '
            'good. Add it again with N if you still need it.',
          );
        }
      },
    );
  }
}
