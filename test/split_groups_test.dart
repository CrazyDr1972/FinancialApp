import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/ynab_import.dart';
import 'package:financial_app/models/split_groups.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction part(
  String memo, {
  String account = 'A',
  int day = 1,
  String? splitId,
  String payee = 'P',
}) => Transaction(
  account: account,
  flag: '',
  date: DateTime(2026, 12, day),
  payee: payee,
  category: 'c',
  categoryGroup: 'g',
  memo: memo,
  outflowCents: 100,
  inflowCents: 0,
  cleared: 'Uncleared',
  splitId: splitId,
);

void main() {
  test('older parts get one id per legacy group, the same on every device', () {
    final list = [
      part('Split (1/2) x'),
      part('Split (2/2) x'),
      part('Split (1/2) y'),
      part('plain'),
    ];
    final fixed = assignMissingSplitIds(list);
    expect(fixed[0].splitId, isNotNull);
    expect(fixed[0].splitId, fixed[1].splitId);
    expect(fixed[2].splitId, isNot(fixed[0].splitId));
    expect(fixed[3].splitId, isNull);
    expect(assignMissingSplitIds(list)[0].splitId, fixed[0].splitId);
    expect(identical(assignMissingSplitIds(fixed), fixed), isTrue);
  });

  test('a part without an id joins the id of its legacy group', () {
    final fixed = assignMissingSplitIds([
      part('Split (1/2) x', splitId: 'S1'),
      part('Split (2/2) x'),
    ]);
    expect(fixed.map((t) => t.splitId), ['S1', 'S1']);
  });

  test('imported parts group by number, not by memo', () {
    final rows = [
      part('Split (1/3) one'),
      part('plain', day: 2),
      part('Split (2/3) two'),
      part('Split (3/3) three'),
      part('Split (1/2) a', day: 5),
      part('Split (2/2) b', day: 5),
      part('Split (1/2) c', day: 5),
      part('Split (2/2) d', day: 5),
    ];
    final ids = stripSplitPrefixes(importIds(groupImportedSplits(rows)));
    expect(ids[0].memo, 'one');
    expect(ids[1].memo, 'plain');
    expect({ids[0].splitId, ids[2].splitId, ids[3].splitId}.length, 1);
    expect(ids[1].splitId, isNull);
    expect(ids[4].splitId, ids[5].splitId);
    expect(ids[6].splitId, ids[7].splitId);
    expect(ids[4].splitId, isNot(ids[6].splitId));
    expect(ids[0].splitId, isNot(ids[4].splitId));
    // The same rows in another order give the same ids.
    final again = importIds(groupImportedSplits(rows));
    expect(again.map((t) => t.splitId), ids.map((t) => t.splitId));
  });

  test('the repository stores split ids for older rows', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = FinanceRepository(db);
    await repository.replaceAll([part('Split (1/2) x'), part('Split (2/2) x')]);
    final first = await repository.loadTransactions();
    expect(first[0].splitId, isNotNull);
    expect(first[0].splitId, first[1].splitId);
    expect(first.map((t) => t.memo), ['x', 'x']);
    final second = await repository.loadTransactions();
    expect(second.map((t) => t.splitId), first.map((t) => t.splitId));
  });

  test('numbered parts with different memos form one older split', () {
    final fixed = assignMissingSplitIds([
      part('Split (1/3) one'),
      part('Split (2/3) two'),
      part('Split (3/3) three'),
      part('Split (1/2) other', day: 4),
    ]);
    expect({fixed[0].splitId, fixed[1].splitId, fixed[2].splitId}.length, 1);
    expect(fixed[3].splitId, isNot(fixed[0].splitId));
  });

  test('parts keep distinct memos in one group', () {
    final a = part('Split (1/2) one', splitId: 'S');
    final b = part('Split (2/2) other', splitId: 'S');
    expect(splitGroupKey(a), splitGroupKey(b));
  });
}
