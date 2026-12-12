import 'package:financial_app/models/transaction.dart';
import 'package:financial_app/models/transfer_pairs.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only.
Transaction row(
  String account,
  String payee, {
  int out = 0,
  int inn = 0,
  int day = 11,
}) => Transaction(
  account: account,
  flag: '',
  date: DateTime(2026, 12, day),
  payee: payee,
  category: '',
  categoryGroup: '',
  memo: '',
  outflowCents: out,
  inflowCents: inn,
  cleared: 'Uncleared',
);

void main() {
  test('names the target of a transfer payee', () {
    expect(transferTargetOf('Transfer : Δανεικά'), 'Δανεικά');
    expect(transferTargetOf('Transfer: Δανεικά'), 'Δανεικά');
    expect(transferTargetOf('Wolt'), isNull);
  });

  test('pairs the outflow and inflow rows of a transfer', () {
    final out = row('Α', 'Transfer : Β', out: 971);
    final inn = row('Β', 'Transfer : Α', inn: 971);
    final other = row('Β', 'Transfer : Α', inn: 500);
    final pairs = pairTransfers([inn, other, out]);
    expect(pairs, {out.id: inn});
  });

  test('needs the same date and skips rows that cannot be hidden', () {
    final out = row('Α', 'Transfer : Β', out: 971);
    final later = row('Β', 'Transfer : Α', inn: 971, day: 12);
    expect(pairTransfers([out, later]), isEmpty);
    final inn = row('Β', 'Transfer : Α', inn: 971);
    expect(pairTransfers([out, inn], canHide: (_) => false), isEmpty);
  });

  test('pairs identical transfers one to one', () {
    final out1 = row('Α', 'Transfer : Β', out: 100);
    final out2 = row('Α', 'Transfer : Β', out: 100);
    final in1 = row('Β', 'Transfer : Α', inn: 100);
    final in2 = row('Β', 'Transfer : Α', inn: 100);
    final pairs = pairTransfers([out1, out2, in1, in2]);
    expect(pairs.length, 2);
    expect(pairs.values.toSet().length, 2);
  });
}
