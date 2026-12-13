// ignore_for_file: prefer_interpolation_to_compose_strings
import 'package:financial_app/data/bank_import.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

const _header =
    'Τράπεζα\nΚινήσεις\n\nVisa Classic: \t123456******0001\t\n\n'
    'Κατηγορία\tΗμ/νία Συναλλαγής\tΗμ/νία Αξίας\tΠεριγραφή\tΑριθμός\tΠοσό\t\n';

String _row(
  String date,
  String value,
  String description,
  String ref,
  String amount,
) => 'Cat\t$date\t$value\t$description\t$ref\t$amount\t\t\n';

Transaction _t(
  String account,
  DateTime date,
  String payee, {
  int out = 0,
  int inn = 0,
  String category = '',
  String group = '',
  String? bankRef,
}) => Transaction(
  account: account,
  flag: '',
  date: date,
  payee: payee,
  category: category,
  categoryGroup: group,
  memo: '',
  outflowCents: out,
  inflowCents: inn,
  cleared: 'Uncleared',
  bankRef: bankRef,
);

void main() {
  final text =
      _header +
      _row(
        '30/11/2026',
        '01/12/2026',
        'ΑΓΟΡΑ -WOLT        ATHENS    GR',
        '1',
        '8,30 EUR',
      ) +
      _row(
        '25/11/2026',
        '25/11/2026',
        'ΑΥΤΟΜΑΤΗ ΠΛΗΡΩΜΗ - ΕΥΧΑΡΙΣΤΟΥΜΕ',
        '2',
        '-974,26 EUR',
      ) +
      _row(
        '23/10/2026',
        '23/11/2026',
        'ΑΓΟΡΑ ΜΕ ΔΟΣΕΙΣ -BIKERS WORLD   ΔΟΣΗ 02/03     GR',
        '3',
        '1.175,20 EUR',
      ) +
      'Ημερομηνία Ενημέρωσης: 12/12/2026\n';

  test('parses lines, amounts, instalments and the card', () {
    final statement = parsePiraeusCardStatement(text);
    expect(statement.cardLast4, '0001');
    expect(statement.lines, hasLength(3));
    final wolt = statement.lines[0];
    expect(wolt.cents, 830);
    expect(wolt.date, DateTime(2026, 11, 30));
    expect(statement.lines[1].isPayment, isTrue);
    expect(statement.lines[1].cents, -97426);
    final installment = statement.lines[2];
    expect(installment.cents, 117520);
    expect(installment.installment, 2);
    expect(installment.installmentCount, 3);
    expect(installment.date, DateTime(2026, 11, 23));
  });

  test('cleans the merchant name', () {
    expect(bankPayeeName('ΑΓΟΡΑ -WOLT        ATHENS    GR'), 'WOLT');
    expect(
      bankPayeeName('ΑΓΟΡΑ ΜΕ ΔΟΣΕΙΣ -BIKERS WORLD M A E   ΔΟΣΗ 02/03   GR'),
      'BIKERS WORLD M A E',
    );
    expect(
      bankPayeeName('ΑΥΤΟΜΑΤΗ ΠΛΗΡΩΜΗ - ΕΥΧΑΡΙΣΤΟΥΜΕ'),
      'ΑΥΤΟΜΑΤΗ ΠΛΗΡΩΜΗ - ΕΥΧΑΡΙΣΤΟΥΜΕ',
    );
  });

  test('matches existing rows by amount and date, adds the rest', () {
    final statement = parsePiraeusCardStatement(text);
    final existing = [
      _t(
        'Card',
        DateTime(2026, 12, 1),
        'Wolt',
        out: 830,
        category: 'Εστιατόρια',
        group: 'Ψυχαγωγία',
      ),
      _t(
        'Card',
        DateTime(2026, 6, 1),
        'Bikers',
        out: 117520,
        category: 'Αυτοκίνητο',
      ),
      _t('Card', DateTime(2026, 10, 25), 'Transfer : Bank', inn: 5000),
    ];
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: existing,
    );
    // Wolt matched (1 day from the value date); the payment is new.
    expect(plan.known.map((l) => l.line.reference), ['1']);
    expect(plan.stamped.single.bankRef, '1');
    expect(plan.fresh, hasLength(2));
    final payment = plan.fresh.firstWhere((l) => l.line.reference == '2');
    expect(payment.rows, hasLength(2));
    expect(payment.rows[0].payee, 'Transfer: Bank');
    expect(payment.rows[0].inflowCents, 97426);
    expect(payment.rows[1].account, 'Bank');
    expect(payment.rows[1].outflowCents, 97426);
    expect(payment.rows[0].transferLinkId, payment.rows[1].transferLinkId);
    // The instalment is far from the old row: new, with its own memo.
    final installment = plan.fresh.firstWhere((l) => l.line.reference == '3');
    expect(installment.rows.single.memo, 'Δόση 2/3 - ΣΥΝΟΛΟ: 3525,60');
    expect(installment.following, [3]);
    expect(installment.rows.single.flag, 'Red');
    expect(payment.rows.every((r) => r.flag == 'Red'), isTrue);
    expect(installment.rows.single.date, DateTime(2026, 11, 23));
  });

  test('a second import finds everything by reference', () {
    final statement = parsePiraeusCardStatement(text);
    final first = planBankImport(
      statement: statement,
      account: 'Card',
      existing: const [],
    );
    final added = [for (final l in first.fresh) ...l.rows];
    final second = planBankImport(
      statement: statement,
      account: 'Card',
      existing: added,
    );
    expect(second.fresh, isEmpty);
    expect(second.known, hasLength(3));
  });

  test('reuses an existing payee and its category', () {
    final statement = parsePiraeusCardStatement(text);
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        _t(
          'Other',
          DateTime(2026, 1, 1),
          'Wolt',
          out: 100,
          category: 'Εστιατόρια',
          group: 'Ψυχαγωγία',
        ),
      ],
    );
    final row = plan.fresh
        .firstWhere((l) => l.line.reference == '1')
        .rows
        .single;
    expect(row.payee, 'Wolt');
    expect(row.category, 'Εστιατόρια');
    expect(row.categoryGroup, 'Ψυχαγωγία');
  });

  test('a split matches by the total of its parts', () {
    final statement = parsePiraeusCardStatement(text);
    Transaction part(int cents, String category) => _t(
      'Card',
      DateTime(2026, 11, 30),
      'Wolt',
      out: cents,
      category: category,
    ).copyWith(splitId: 'split-1');
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [part(500, 'A'), part(330, 'B')],
    );
    expect(plan.known.map((l) => l.line.reference), ['1']);
    expect(plan.stamped, hasLength(1));
    expect(plan.stamped.single.splitId, 'split-1');
  });

  test('copies the latest split of the payee, in proportion', () {
    final statement = parsePiraeusCardStatement(text);
    Transaction part(String payee, String category, String memo) => _t(
      'Card',
      DateTime(2026, 5, 1),
      payee,
      out: 1000,
      category: category,
    ).copyWith(splitId: 'old', memo: memo);
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      aliases: {'wolt': 'Bakery'},
      existing: [
        _t('Card', DateTime(2026, 1, 1), 'Bakery', out: 100, category: 'Old'),
        part('Bakery', 'Food', 'lunch - ΣΥΝΟΛΟ: 20,00'),
        part('Transfer : Loans', 'Owed', 'half'),
        _t('Loans', DateTime(2026, 1, 1), 'x', inn: 1),
      ],
    );
    final line = plan.fresh.firstWhere((l) => l.line.reference == '1');
    expect(line.parts.map((p) => p.cents), [415, 415]);
    final rows = line.rows;
    expect(rows, hasLength(3));
    expect(rows[0].splitId, isNotNull);
    expect(rows[1].splitId, rows[0].splitId);
    expect(rows[0].memo, 'lunch - ΣΥΝΟΛΟ: 8,30');
    expect(rows[1].memo, 'half - ΣΥΝΟΛΟ: 8,30');
    expect(rows[2].account, 'Loans');
    expect(rows[2].inflowCents, 415);
    expect(rows[2].splitId, isNull);
    expect(rows[2].transferLinkId, rows[1].transferLinkId);
  });

  test('a plain latest transaction gives a plain suggestion', () {
    final statement = parsePiraeusCardStatement(text);
    Transaction part(String category) => _t(
      'Card',
      DateTime(2026, 1, 1),
      'Wolt',
      out: 100,
      category: category,
    ).copyWith(splitId: 'old');
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        part('A'),
        part('B'),
        _t('Card', DateTime(2026, 5, 1), 'Wolt', out: 700, category: 'New'),
      ],
    );
    final line = plan.fresh.firstWhere((l) => l.line.reference == '1');
    expect(line.parts.single.category, 'New');
    expect(line.rows.single.splitId, isNull);
  });

  test('remembers the chosen payee; a later correction wins', () {
    final statement = parsePiraeusCardStatement(text);
    final known = _t('Card', DateTime(2020, 1, 1), 'Coffee', out: 100);
    BankImportPlan plan(List<Transaction> existing) => planBankImport(
      statement: statement,
      account: 'Card',
      existing: existing,
      aliases: {bankMerchantKey('ΑΓΟΡΑ -WOLT   ATHENS'): 'Coffee'},
    );
    String payeeOf(BankImportPlan p) =>
        p.fresh.firstWhere((l) => l.line.reference == '1').rows.first.payee;
    expect(payeeOf(plan([known])), 'Coffee');
    // A row of this merchant, found by its reference and renamed since.
    final corrected = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        _t('Card', DateTime(2026, 11, 30), 'Food', out: 830, bankRef: '1'),
      ],
    );
    expect(corrected.referencePayees, {'wolt': 'Food'});
  });

  test('a marketplace copies the latest categories, equal amounts', () {
    final statement = parsePiraeusCardStatement(text);
    Transaction part(int cents, String category) => _t(
      'Card',
      DateTime(2026, 5, 1),
      'Wolt',
      out: cents,
      category: category,
    ).copyWith(splitId: 'old', memo: 'pizza');
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        part(900, 'A'),
        part(100, 'B'),
        // Newer, but on another account.
        _t('Other', DateTime(2026, 6, 1), 'Wolt', out: 100, category: 'C'),
      ],
    );
    final line = plan.fresh.firstWhere((l) => l.line.reference == '1');
    expect(line.parts.map((p) => p.category), ['A', 'B']);
    expect(line.parts.map((p) => p.cents), [415, 415]);
  });

  test('a plain marketplace line names the merchant and total', () {
    final statement = parsePiraeusCardStatement(text);
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        _t('Card', DateTime(2026, 5, 1), 'Wolt', out: 100, category: 'A'),
      ],
    );
    final row = plan.fresh
        .firstWhere((l) => l.line.reference == '1')
        .rows
        .single;
    expect(row.category, 'A');
    expect(row.memo, 'Wolt - ΣΥΝΟΛΟ: 8,30');
  });

  test('a marketplace split does not copy the old memos', () {
    final statement = parsePiraeusCardStatement(text);
    Transaction part(String payee, String memo) => _t(
      'Card',
      DateTime(2026, 5, 1),
      payee,
      out: 1000,
    ).copyWith(splitId: 'old', memo: memo);
    final plan = planBankImport(
      statement: statement,
      account: 'Card',
      existing: [
        part('Wolt', 'pizza - ΣΥΝΟΛΟ: 20,00'),
        part('Transfer : Loans', 'burger'),
      ],
    );
    final rows = plan.fresh.firstWhere((l) => l.line.reference == '1').rows;
    expect(rows.map((r) => r.memo).toSet(), {'Wolt - ΣΥΝΟΛΟ: 8,30'});
  });
}
