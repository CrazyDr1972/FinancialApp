import 'package:financial_app/models/reconciliation.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction tx(String account, int inflow, int outflow, String cleared) =>
    Transaction(
      account: account,
      flag: '',
      date: DateTime(2026, 12, 1),
      payee: 'p',
      category: 'c',
      categoryGroup: 'g',
      memo: '',
      outflowCents: outflow,
      inflowCents: inflow,
      cleared: cleared,
    );

void main() {
  final list = [
    tx('A', 10000, 0, 'Reconciled'),
    tx('A', 0, 2500, 'Cleared'),
    tx('A', 0, 900, 'Uncleared'),
    tx('B', 500, 0, 'Cleared'),
  ];

  test('cleared balance counts cleared and reconciled of one account', () {
    expect(clearedBalanceCents(list, 'A'), 7500);
  });

  test('matching balance reconciles without an adjustment', () {
    final result = reconcileAccount(list, 'A', 7500, DateTime(2026, 12, 12));
    expect(result.length, list.length);
    expect(result[1].cleared, 'Reconciled');
    expect(result[2].cleared, 'Uncleared');
    expect(result[3].cleared, 'Cleared');
  });

  test('a difference adds a reconciled adjustment', () {
    final result = reconcileAccount(list, 'A', 7000, DateTime(2026, 12, 12));
    expect(result.length, list.length + 1);
    final adjustment = result.last;
    expect(adjustment.payee, reconcileAdjustmentPayee);
    expect(adjustment.outflowCents, 500);
    expect(adjustment.cleared, 'Reconciled');
    expect(clearedBalanceCents(result, 'A'), 7000);
  });
}
