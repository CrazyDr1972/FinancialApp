import 'dart:math' as math;

import 'budget.dart';
import 'ids.dart';
import 'transaction.dart';

/// Payee of the daily transaction that brings an investment account to the
/// value the investments page computes.
const valueAdjustmentPayee = 'Αναπροσαρμογή αξίας';

/// A day's change larger than this share of the target needs a confirmation
/// (a wrong quote would otherwise be entered silently).
const valueAdjustmentLimit = 0.15;

/// The id of [account]'s adjustment of [day]: devices that enter it on the
/// same day agree on it.
String valueAdjustmentId(String account, DateTime day) => stableId(
  'value-adjustment\u0000$account\u0000'
  '${day.year}-${day.month}-${day.day}',
);

/// What to do so that [account] is worth [targetCents]: [adjustment] is the
/// transaction to add or replace (null when none is needed), [remove] the
/// one of the day that is no longer needed. [needsConfirmation] is set when
/// the change is a large one.
typedef ValueAdjustmentPlan = ({
  Transaction? adjustment,
  Transaction? remove,
  bool needsConfirmation,
  int differenceCents,
});

/// Plans the adjustment of [day] for [account]. The balance counts the
/// transactions up to [day]; the day's own adjustment is left out of it, so
/// running again the same day replaces it instead of adding another.
ValueAdjustmentPlan planValueAdjustment({
  required List<Transaction> transactions,
  required String account,
  required int targetCents,
  required DateTime day,
}) {
  final today = DateTime(day.year, day.month, day.day);
  final id = valueAdjustmentId(account, today);
  Transaction? existing;
  var balance = 0;
  for (final item in transactions) {
    if (item.account != account || item.date.isAfter(day)) continue;
    if (item.id == id) {
      existing = item;
    } else {
      balance += item.netCents;
    }
  }
  final difference = targetCents - balance;
  if (difference == 0) {
    return (
      adjustment: null,
      remove: existing,
      needsConfirmation: false,
      differenceCents: 0,
    );
  }
  final adjustment = Transaction(
    id: id,
    account: account,
    flag: existing?.flag ?? '',
    date: today,
    payee: valueAdjustmentPayee,
    category: noCategoryName,
    categoryGroup: '',
    memo: existing?.memo ?? '',
    outflowCents: difference < 0 ? -difference : 0,
    inflowCents: difference > 0 ? difference : 0,
    cleared: existing?.cleared ?? 'Cleared',
  );
  final unchanged = existing != null && existing.hasSameValues(adjustment);
  final base = math.max(targetCents.abs(), balance.abs());
  return (
    adjustment: unchanged ? null : adjustment,
    remove: null,
    needsConfirmation:
        !unchanged &&
        base != 0 &&
        difference.abs() > base * valueAdjustmentLimit,
    differenceCents: difference,
  );
}
