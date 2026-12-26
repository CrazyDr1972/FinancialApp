import 'package:financial_app/data/viva_import.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only.
String page(List<List<String>> rows) =>
    '<table><tr><th>Hμ/νία Κίνησης</th><th>Ημ/νία Αξίας</th></tr>'
    '<tr><td colspan="4">Υπόλοιπο Από Μεταφορά</td><td>100,00</td></tr>'
    '${rows.map((r) => '<tr>${r.map((c) => '<td>\n $c </td>').join()}</tr>').join()}'
    '</table>';

Transaction row(
  int day,
  String payee,
  int cents, {
  String? bankRef,
  String memo = '',
}) => Transaction(
  account: 'Viva Wallet',
  flag: '',
  date: DateTime(2026, 3, day),
  payee: payee,
  category: cents > 0 ? 'Ready to Assign' : 'Τεχνολογία',
  categoryGroup: cents > 0 ? 'Inflow' : 'Προσωπικά',
  memo: memo,
  outflowCents: cents < 0 ? -cents : 0,
  inflowCents: cents > 0 ? cents : 0,
  cleared: 'Uncleared',
  bankRef: bankRef,
);

void main() {
  final html = page([
    ['3/3/2026', '3/3/2026', 'Εκκαθάριση Πωλήσεων Καρτών', '30,00', '130,00'],
    [
      '3/3/2026',
      '3/3/2026',
      'Προμήθεια Εκκαθάρισης Πωλήσεων Καρτών',
      '-0,45',
      '129,55',
    ],
    [
      '6/3/2026',
      '5/3/2026',
      'Αγορά με Viva Wallet Card - ACME CLOUD',
      '-18,29',
      '111,26',
    ],
    ['9/3/2026', '9/3/2026', 'Εκκαθάριση Πωλήσεων Καρτών', '60,00', '171,26'],
    ['20/3/2026', '20/3/2026', 'Εκκαθάριση Πωλήσεων Καρτών', '40,00', '211,26'],
    ['21/3/2026', '21/3/2026', 'Viva Cashback', '0,30', '211,56'],
    [
      '31/3/2026',
      '31/3/2026',
      'Χρέωση τιμολόγησης - In-Person Default',
      '-4,99',
      '206,57',
    ],
  ]);

  test('reads the lines of a statement', () {
    final lines = parseVivaStatement(html);
    expect(lines, hasLength(7));
    expect(lines[2].kind, VivaKind.purchase);
    expect(lines[2].merchant, 'ACME CLOUD');
    expect(lines[2].date, DateTime(2026, 3, 5));
    expect(lines[2].cents, -1829);
  });

  test('matches what is entered, sums the fees and corrects an amount', () {
    final kyz = row(2, 'Ασθενείς', 3000, bankRef: 'kyz:1:3000:x');
    final dollars = row(5, 'Acme', -2000);
    final first = row(8, 'Ασθενείς', 3000);
    final second = row(9, 'Ασθενείς', 3000);
    final plan = planVivaImport(
      lines: parseVivaStatement(html),
      account: 'Viva Wallet',
      existing: [kyz, dollars, first, second],
    );
    final fresh = plan.fresh.toList();
    // The unknown sale (unticked), the cashback and the month's fees.
    expect(fresh.map((l) => l.line.cents).toSet(), {-4000, -30, 544});
    expect(fresh.singleWhere((l) => l.optional).line.cents, -4000);
    final fees = fresh.singleWhere((l) => l.line.cents == 544);
    expect(fees.rows.single.outflowCents, 544);
    expect(fees.rows.single.category, 'Viva Payments Κρατήσεις');
    // The dollar amount takes the bank's; KYZ's row is left alone.
    final changed = {for (final t in plan.stamped) t.id: t};
    expect(changed[dollars.id]!.outflowCents, 1829);
    // KYZ's row keeps its reference; what the statement confirms is locked.
    expect(changed[kyz.id]!.bankRef, kyz.bankRef);
    expect(changed.values.map((t) => t.cleared).toSet(), {'Reconciled'});
    expect(changed.keys, containsAll([first.id, second.id]));
    expect(plan.unmatched, isEmpty);
    expect(plan.notes.single, contains('20,00 € → 18,29 €'));
  });

  test('entries made by hand give way to one row a month', () {
    Transaction fee(int day, int cents) =>
        row(day, 'Viva Payments', -cents).copyWith(
          category: 'Viva Payments Κρατήσεις',
          categoryGroup: 'Τράπεζες & Εφορία',
          cleared: 'Reconciled',
        );
    final lump = fee(4, 545);
    final back = row(2, 'Viva Payments', 10, memo: 'Viva Cashback');
    final plan = planVivaImport(
      lines: parseVivaStatement(html),
      account: 'Viva Wallet',
      existing: [lump, back],
    );
    final cashback = plan.fresh.singleWhere((l) => l.line.cents == -30);
    expect(cashback.replaces, [back]);
    final fees = plan.fresh.singleWhere(
      (l) => l.line.reference == 'viva-fees:202603',
    );
    expect(fees.replaces, [lump]);
    expect(fees.rows.single.outflowCents, 544);
    // The lump held 0,45 of this month; the rest was February's.
    expect(fees.extra.single.outflowCents, 500);
    expect(fees.extra.single.date, DateTime(2026, 2, 28));
  });

  test('a second import adds nothing again', () {
    final lines = parseVivaStatement(html);
    final before = [row(5, 'Acme', -2000), row(2, 'Ασθενείς', 3000)];
    final plan = planVivaImport(
      lines: lines,
      account: 'Viva Wallet',
      existing: before,
    );
    final changed = {for (final t in plan.stamped) t.id: t};
    final after = [
      for (final t in before) changed[t.id] ?? t,
      for (final line in plan.fresh)
        if (!line.optional) ...line.rows,
    ];
    final again = planVivaImport(
      lines: lines,
      account: 'Viva Wallet',
      existing: after,
    );
    expect(again.fresh.where((l) => !l.optional), isEmpty);
    expect(again.notes, isEmpty);
  });
}
