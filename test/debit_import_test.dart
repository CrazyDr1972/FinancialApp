import 'package:financial_app/data/bank_import.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only.
String line(String text, String date, String reference, String amount) =>
    'Χωρίς Κατηγορία\tΑγορά -$text PO26000000000001\t$date\t$date\t'
    '1234\t$reference \t$amount EUR\t\t';

Transaction row(int day, String payee, int cents) => Transaction(
  account: 'Τράπεζα',
  flag: '',
  date: DateTime(2026, 3, day),
  payee: payee,
  category: 'Σούπερ',
  categoryGroup: 'Σπίτι',
  memo: '',
  outflowCents: cents,
  inflowCents: 0,
  cleared: 'Uncleared',
);

void main() {
  final text = [
    'Κινήσεις Χρεωστικών Καρτών',
    'Business Debit: \t123456******7890\t',
    line('SHOP ONE +35800000000', '03/03/2026', '111', '-20,00'),
    line('DELIVERY CO', '05/03/2026', '222', '-32,00'),
    line('NEW PLACE', '20/03/2026', '333', '-7,00'),
    line('SHOP ONE', '21/03/2026', '444', '5,00'),
  ].join('\r\n');

  test('reads a debit card export', () {
    expect(isPiraeusDebitStatement(text), isTrue);
    final statement = parsePiraeusDebitStatement(text);
    expect(statement.cardLast4, '7890');
    expect(statement.business, isTrue);
    expect(statement.lines.map((l) => l.cents), [2000, 3200, 700, -500]);
    expect(statement.lines.first.description, 'SHOP ONE');
    expect(statement.lines.first.reference, '111');
  });

  test('matches, hints at a near entry and takes a refund as money in', () {
    final plan = planBankImport(
      statement: parsePiraeusDebitStatement(text),
      account: 'Τράπεζα',
      existing: [row(3, 'Shop One', 2000), row(5, 'Market', 3000)],
    );
    expect(plan.known.single.line.reference, '111');
    final fresh = {for (final l in plan.fresh) l.line.reference: l};
    expect(fresh['222']!.optional, isTrue);
    expect(fresh['222']!.note, contains('Market'));
    expect(fresh['333']!.optional, isFalse);
    final refund = fresh['444']!.rows.single;
    expect(refund.inflowCents, 500);
    expect(refund.payee, 'Shop One');
  });
}
