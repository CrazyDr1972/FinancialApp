import 'package:financial_app/models/transaction.dart';
import 'package:financial_app/models/value_adjustment.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction _row(String account, int cents, DateTime date, {String? id}) =>
    Transaction(
      id: id,
      account: account,
      flag: '',
      date: date,
      payee: 'x',
      category: '',
      categoryGroup: '',
      memo: '',
      outflowCents: cents < 0 ? -cents : 0,
      inflowCents: cents > 0 ? cents : 0,
      cleared: 'Cleared',
    );

void main() {
  final day = DateTime(2027, 3, 10, 15, 30);
  final earlier = DateTime(2027, 3, 1);

  test('adds the difference as an inflow or an outflow', () {
    final list = [_row('Degiro', 100000, earlier), _row('Bank', 5000, earlier)];
    final up = planValueAdjustment(
      transactions: list,
      account: 'Degiro',
      targetCents: 105000,
      day: day,
    );
    expect(up.adjustment!.inflowCents, 5000);
    expect(up.adjustment!.date, DateTime(2027, 3, 10));
    expect(up.adjustment!.payee, valueAdjustmentPayee);
    expect(up.needsConfirmation, isFalse);
    final down = planValueAdjustment(
      transactions: list,
      account: 'Degiro',
      targetCents: 98000,
      day: day,
    );
    expect(down.adjustment!.outflowCents, 2000);
  });

  test('the same day replaces its adjustment instead of adding another', () {
    final first = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier)],
      account: 'Degiro',
      targetCents: 105000,
      day: day,
    ).adjustment!;
    final again = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier), first],
      account: 'Degiro',
      targetCents: 106000,
      day: day,
    );
    expect(again.adjustment!.id, first.id);
    expect(again.adjustment!.inflowCents, 6000);
  });

  test('nothing to do when the value is already there', () {
    final first = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier)],
      account: 'Degiro',
      targetCents: 105000,
      day: day,
    ).adjustment!;
    final plan = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier), first],
      account: 'Degiro',
      targetCents: 105000,
      day: day,
    );
    expect(plan.adjustment, isNull);
    expect(plan.remove, isNull);
  });

  test('drops the day\'s adjustment when it is no longer needed', () {
    final first = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier)],
      account: 'Degiro',
      targetCents: 105000,
      day: day,
    ).adjustment!;
    final plan = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier), first],
      account: 'Degiro',
      targetCents: 100000,
      day: day,
    );
    expect(plan.adjustment, isNull);
    expect(plan.remove!.id, first.id);
  });

  test('a large change needs confirmation', () {
    final plan = planValueAdjustment(
      transactions: [_row('Degiro', 100000, earlier)],
      account: 'Degiro',
      targetCents: 70000,
      day: day,
    );
    expect(plan.needsConfirmation, isTrue);
    expect(plan.differenceCents, -30000);
  });

  test('the id is stable per account and day', () {
    expect(
      valueAdjustmentId('Degiro', DateTime(2027, 3, 10, 9)),
      valueAdjustmentId('Degiro', DateTime(2027, 3, 10, 23)),
    );
    expect(
      valueAdjustmentId('Degiro', DateTime(2027, 3, 10)),
      isNot(valueAdjustmentId('Degiro', DateTime(2027, 3, 11))),
    );
  });
}
