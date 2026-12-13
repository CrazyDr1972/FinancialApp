import 'package:financial_app/data/bank_import.dart';
import 'package:financial_app/models/installments.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

BankLine _line(int number, String reference, DateTime date, int cents) =>
    BankLine(
      transactionDate: DateTime(2026, 10, 22),
      valueDate: date,
      description: 'ΑΓΟΡΑ ΜΕ ΔΟΣΕΙΣ -Skroutz   ΔΟΣΗ $number/6   GR',
      reference: reference,
      cents: cents,
      installment: number,
      installmentCount: 6,
    );

Transaction _purchase({String payee = 'Skroutz', int cents = 72273}) =>
    Transaction(
      account: 'Card',
      flag: '',
      date: DateTime(2026, 10, 22),
      payee: payee,
      category: 'Home',
      categoryGroup: '',
      memo: '',
      outflowCents: cents,
      inflowCents: 0,
      cleared: 'Uncleared',
    );

void main() {
  test('shares a total in amounts a cent apart', () {
    expect(evenCents(72273, 6), [12046, 12046, 12046, 12045, 12045, 12045]);
    expect(installmentDate(DateTime(2026, 12, 31), 2), DateTime(2027, 2, 28));
    expect(installmentDate(DateTime(2026, 12, 31), 3), DateTime(2027, 3, 31));
    expect(withInstallmentNote('gift', 2, 6), 'Δόση 2/6 - gift');
    expect(withInstallmentNote('Δόση 1/6 - gift', 2, 6), 'Δόση 2/6 - gift');
  });

  test('converts a split with a transfer, keeping its rows', () {
    Transaction part(String payee, int cents) =>
        _purchase(payee: payee, cents: cents).copyWith(splitId: 's');
    final own = part('Skroutz', 36137);
    final owed = part(
      'Transfer : Loans',
      36136,
    ).copyWith(transferLinkId: 'link');
    final other = Transaction(
      account: 'Loans',
      flag: '',
      date: DateTime(2026, 10, 22),
      payee: 'Transfer: Card',
      category: '',
      categoryGroup: '',
      memo: '',
      outflowCents: 0,
      inflowCents: 36136,
      cleared: 'Uncleared',
      transferLinkId: 'link',
    );
    final result = convertToInstallments(
      parts: [own, owed],
      otherSides: {owed.id: other},
      totalCents: 72273,
      count: 6,
      date: DateTime(2026, 11, 9),
      accounts: {'Card', 'Loans'},
    );
    expect(result.changed.map((t) => t.id), [own.id, owed.id, other.id]);
    expect(
      result.changed[0].outflowCents + result.changed[1].outflowCents,
      12046,
    );
    expect(result.changed[2].inflowCents, result.changed[1].outflowCents);
    expect(result.changed[0].memo, 'Δόση 1/6 - ΣΥΝΟΛΟ: 722,73');
    // Five more months of two parts and the other side.
    expect(result.added, hasLength(15));
    final card = result.added.where((t) => t.account == 'Card');
    expect(card.fold<int>(0, (sum, t) => sum + t.outflowCents), 72273 - 12046);
    expect(result.added.last.date, DateTime(2027, 4, 9));
    expect(card.last.memo, 'Δόση 6/6 - ΣΥΝΟΛΟ: 722,73');
    expect(card.map((t) => t.splitId).toSet(), hasLength(5));
  });

  test('a bank line makes the later instalments, then updates them', () {
    final first = BankStatement(
      lines: [_line(1, 'a', DateTime(2026, 11, 9), 12045)],
    );
    final plan = planBankImport(
      statement: first,
      account: 'Card',
      existing: const [],
    );
    final item = plan.fresh.single;
    expect(item.following, [2, 3, 4, 5, 6]);
    final rows = buildBankRows(
      line: item.line,
      account: 'Card',
      parts: item.parts,
      accounts: {'Card'},
      totalCents: 72273,
      following: item.following,
    );
    expect(rows.map((r) => r.outflowCents), [
      12045,
      12046,
      12046,
      12046,
      12045,
      12045,
    ]);
    expect(rows.last.date, DateTime(2027, 4, 9));
    expect(rows[1].memo, 'Δόση 2/6 - Skroutz - ΣΥΝΟΛΟ: 722,73');
    expect(rows[1].bankRef, isNull);

    final next = BankStatement(
      lines: [...first.lines, _line(2, 'b', DateTime(2026, 12, 11), 12048)],
    );
    final second = planBankImport(
      statement: next,
      account: 'Card',
      existing: rows,
    );
    expect(second.fresh, isEmpty);
    final updated = second.stamped.single;
    expect(updated.id, rows[1].id);
    expect(updated.outflowCents, 12048);
    expect(updated.date, DateTime(2026, 12, 11));
    expect(updated.bankRef, 'b');
  });

  test('two instalments in one file make only the later ones', () {
    final plan = planBankImport(
      statement: BankStatement(
        lines: [
          _line(1, 'a', DateTime(2026, 11, 9), 12045),
          _line(2, 'b', DateTime(2026, 12, 9), 12045),
        ],
      ),
      account: 'Card',
      existing: const [],
    );
    expect(plan.fresh.first.following, isEmpty);
    expect(plan.fresh.last.following, [3, 4, 5, 6]);
  });

  test('notices a purchase already entered whole', () {
    final whole = _purchase();
    final plan = planBankImport(
      statement: BankStatement(
        lines: [_line(1, 'a', DateTime(2026, 11, 9), 12045)],
      ),
      account: 'Card',
      existing: [whole],
    );
    expect(plan.fresh.single.fullCharge?.id, whole.id);
  });
}
