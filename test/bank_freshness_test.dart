import 'package:financial_app/models/bank_freshness.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction tx(String account, DateTime date, {String? ref}) => Transaction(
  account: account,
  flag: '',
  date: date,
  payee: 'P',
  category: '',
  categoryGroup: '',
  memo: '',
  outflowCents: 100,
  inflowCents: 0,
  cleared: 'Uncleared',
  bankRef: ref,
);

void main() {
  final today = DateTime(2026, 12, 26);

  test('an account is stale after 40 days without bank data', () {
    final stale = staleBankAccounts(
      [
        tx('Old', DateTime(2026, 11, 15), ref: 'a'),
        tx('Edge', DateTime(2026, 11, 16), ref: 'b'),
        // Later rows that the bank did not send do not count.
        tx('Old', DateTime(2026, 12, 20)),
        tx('Old', DateTime(2026, 12, 20), ref: 'kyz:1'),
        tx('Old', DateTime(2027, 1, 20), ref: 'c'),
        tx('Cash', DateTime(2026, 1, 1)),
        // A bank account with no bank data at all, and an inactive one.
        tx('5. AlphaBank', DateTime(2026, 12, 1)),
        tx('Alphabank Diners', DateTime(2019, 1, 1)),
        tx('Imported', DateTime(2026, 1, 1), ref: 'd'),
      ],
      {'${bankDateKeyPrefix}Imported': '2026-12-01'},
      today,
    );
    expect(stale, {'Old': DateTime(2026, 11, 15), '5. AlphaBank': null});
  });

  test('a file goes as far as the period it names', () {
    const text = 'Επιλεγμένη Περίοδος:\t27/06/2026 - 26/12/2026';
    expect(bankFileDate(text, DateTime(2026, 12, 1), today), today);
    expect(bankFileDate('', DateTime(2026, 12, 1), today), DateTime(2026, 12));
    expect(bankFileDate('', DateTime(2026, 12, 28), today), today);
  });
}
