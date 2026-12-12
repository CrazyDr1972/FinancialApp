import 'transaction.dart';

/// Payee and category of the transaction that absorbs a reconciliation
/// difference (the same names YNAB uses).
const reconcileAdjustmentPayee = 'Reconciliation Balance Adjustment';

bool _isClearedStatus(String status) {
  final value = status.toLowerCase();
  return value == 'cleared' || value == 'reconciled';
}

/// The balance of [account]'s cleared and reconciled transactions, in cents.
int clearedBalanceCents(Iterable<Transaction> transactions, String account) =>
    transactions
        .where(
          (item) => item.account == account && _isClearedStatus(item.cleared),
        )
        .fold<int>(0, (sum, item) => sum + item.netCents);

/// Marks every cleared transaction of [account] as reconciled. When the
/// cleared balance differs from [statementCents], a reconciled adjustment
/// dated [date] makes up the difference first. Other accounts are untouched,
/// including the other side of a transfer.
List<Transaction> reconcileAccount(
  List<Transaction> transactions,
  String account,
  int statementCents,
  DateTime date,
) {
  final difference =
      statementCents - clearedBalanceCents(transactions, account);
  final result = [
    for (final item in transactions)
      if (item.account == account && item.cleared.toLowerCase() == 'cleared')
        item.copyWith(cleared: 'Reconciled')
      else
        item,
  ];
  if (difference != 0) {
    result.add(
      Transaction(
        account: account,
        flag: '',
        date: DateTime(date.year, date.month, date.day),
        payee: reconcileAdjustmentPayee,
        category: 'Ready to Assign',
        categoryGroup: 'Inflow',
        memo: '',
        outflowCents: difference < 0 ? -difference : 0,
        inflowCents: difference > 0 ? difference : 0,
        cleared: 'Reconciled',
      ),
    );
  }
  return result;
}
