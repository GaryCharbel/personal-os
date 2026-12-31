import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/finance_repository.dart';
import '../../../data/repositories/recurring_repository.dart';
import '../../../services/logger.dart';
import 'bills.dart';

/// A due date as messages and rows say it: "Sun 1 Mar", with the year
/// when it isn't [today]'s ("Fri 1 Jan 2027"). Pure.
String billDate(DateTime d, DateTime today) =>
    DateFormat(d.year == today.year ? 'EEE d MMM' : 'EEE d MMM yyyy').format(d);

/// User-facing bill operations: each reports what happened (with Undo
/// where something is recorded or removed) or an actionable error. Like
/// the other actions, they hold the app's container and messenger so
/// messages survive the dialog or row going away.
class BillActions {
  BillActions._(this._container, this._messenger);

  factory BillActions.of(BuildContext context) => BillActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  RecurringRepository get _repo => _container.read(recurringRepositoryProvider);
  DateTime get _today => _container.read(todayProvider);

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
      log.error('bill action failed: $what', e, st);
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
      long: true,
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

  /// Saves [draft] (already checked: its `problem` is null): a new bill,
  /// or the changes to [editing]. False when it wasn't saved; the reason
  /// has been shown.
  Future<bool> save(BillDraft draft, {RecurringItem? editing}) async {
    final env = draft.environment!;
    final code = draft.currencyCode!;
    final minor = draft.amountMinor!;
    final name = draft.name.trim();
    final saved = await _guard('save the bill', () async {
      if (editing == null) {
        await _repo.create(
          environment: env,
          direction: draft.direction,
          name: name,
          amountMinor: minor,
          currency: code,
          category: draft.category,
          rule: draft.rule,
          firstDue: draft.due,
          isSubscription: draft.isSubscription,
        );
        return true;
      }
      return _repo.update(
        editing.id,
        environment: env,
        direction: draft.direction,
        name: name,
        amountMinor: minor,
        currency: code,
        category: draft.category,
        rule: draft.rule,
        nextDue: draft.due,
        isSubscription: draft.isSubscription,
      );
    });
    if (saved == null) return false;
    if (!saved) {
      _error(
        'That bill no longer exists, so it wasn’t saved. Close this and add '
        'it again with New bill if you still need it.',
      );
      return false;
    }
    // Saved on the side that isn't on screen: say so, or it just vanishes.
    final viewed = _container.read(environmentFilterProvider).environment;
    final otherSide = viewed == null || viewed == env
        ? ''
        : ' It’s under ${env.label}.';
    final how = draft.rule.describe().toLowerCase();
    final when = billDate(draft.due, _today);
    _say(
      editing == null
          ? 'Added $name: ${formatAmount(minor, code)}, $how, first due '
                '$when.$otherSide'
          : 'Saved $name: ${formatAmount(minor, code)}, $how, next due '
                '$when.$otherSide',
    );
    return true;
  }

  /// Records one payment of [bill] on its due day and moves it to its next
  /// date, with Undo. Returns whether it was recorded.
  Future<bool> markPaid(RecurringItem bill) async {
    final paid = await _guard(
      'record the payment',
      () => _repo.markPaid(bill.id),
    );
    if (paid == null) {
      // (null from the guard: the reason was shown)
      if (await _isGone(bill.id)) {
        _error(
          'That bill no longer exists, so nothing was recorded. Add the '
          'payment in the Month view if you still need it.',
        );
      }
      return false;
    }
    final t = paid.transaction;
    final today = _today;
    final next = paid.bill.nextDue;
    final stillBehind = daysBetween(today, next) < 0
        ? ' Still overdue: mark it paid again for the payment due '
              '${billDate(next, today)}.'
        : ' Next due ${billDate(next, today)}.';
    _say(
      'Recorded ${bill.name}: ${formatAmount(t.amountMinor, t.currency)} on '
      '${billDate(paid.paidDue, today)}.$stillBehind',
      undo: () async {
        if (await _repo.undoMarkPaid(paid)) return;
        _error(
          'Couldn’t undo paying ${bill.name}: the payment or the bill was '
          'changed since, so both were left as they are. To take it back, '
          'delete the payment in the Month view and edit the bill’s next '
          'due date.',
        );
      },
    );
    return true;
  }

  Future<bool> _isGone(String id) async {
    try {
      final b = await _repo.getBill(id);
      return b == null || b.deletedAt != null;
    } on Object {
      return false;
    }
  }

  /// Pauses [bill] (it stops being due) or resumes it.
  Future<void> setActive(RecurringItem bill, bool active) async {
    final ok = await _guard(
      active ? 'resume the bill' : 'pause the bill',
      () => _repo.setActive(bill.id, active, today: _today),
    );
    if (ok == null) return;
    if (!ok) {
      _error('That bill no longer exists, so nothing was changed.');
      return;
    }
    if (!active) {
      _say(
        'Paused ${bill.name}: it isn’t due and isn’t counted until you '
        'resume it.',
      );
      return;
    }
    final now = await _guard('read the bill', () => _repo.getBill(bill.id));
    _say(
      now == null
          ? 'Resumed ${bill.name}.'
          : 'Resumed ${bill.name}: next due ${billDate(now.nextDue, _today)}. '
                'Resuming moves it to its next date from today; anything due '
                'before that is not counted.',
    );
  }

  /// Deletes [bill], with Undo. Its past payments stay.
  Future<void> delete(RecurringItem bill) async {
    final ok = await _guard('delete the bill', () => _repo.softDelete(bill.id));
    if (ok == null) return;
    if (!ok) {
      _error('That bill was already deleted, so nothing was changed.');
      return;
    }
    _say(
      'Deleted ${bill.name}. Its past payments stay in the Month view.',
      undo: () async {
        if (await _repo.restore(bill.id)) return;
        if (await _isGone(bill.id)) {
          _error(
            'Couldn’t bring back ${bill.name}: it has been removed for '
            'good. Add it again with New bill if you still need it.',
          );
        }
      },
    );
  }
}
