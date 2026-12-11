import 'package:financial_app/models/ids.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction sample({
  String? id,
  int outflowCents = 1250,
  int inflowCents = 0,
}) => Transaction(
  id: id,
  account: 'Πορτοφόλι',
  flag: '',
  date: DateTime(2026, 9, 1),
  payee: 'Σούπερ Μάρκετ',
  category: 'Τρόφιμα',
  categoryGroup: 'Καθημερινά',
  memo: '',
  outflowCents: outflowCents,
  inflowCents: inflowCents,
  cleared: 'Uncleared',
);

void main() {
  test('newId produces distinct version 4 UUIDs', () {
    final pattern = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    final ids = List.generate(1000, (_) => newId());
    expect(ids.every(pattern.hasMatch), isTrue);
    expect(ids.toSet(), hasLength(1000));
  });

  test('each new transaction gets its own id', () {
    expect(sample().id, isNot(sample().id));
  });

  test('copyWith keeps identity, so edits stay the same transaction', () {
    final original = sample();
    final edited = original.copyWith(memo: 'edited', outflowCents: 999);
    expect(edited.id, original.id);
    expect(edited, original);
    expect({original}.contains(edited), isTrue);
  });

  test('copyWith can drop the transfer link', () {
    final linked = sample().copyWith(transferLinkId: 'link');
    expect(linked.copyWith().transferLinkId, 'link');
    expect(linked.copyWith(clearTransferLink: true).transferLinkId, isNull);
  });

  test('copyWith with a new id is a different transaction', () {
    final original = sample();
    final duplicate = original.copyWith(id: newId());
    expect(duplicate, isNot(original));
    final list = [original, duplicate]..removeWhere([duplicate].contains);
    expect(list, [original]);
  });

  test('hasSameValues detects real changes and reverted edits', () {
    final original = sample();
    expect(original.hasSameValues(original.copyWith()), isTrue);
    final edited = original.copyWith(memo: 'x');
    expect(original.hasSameValues(edited), isFalse);
    expect(original.hasSameValues(edited.copyWith(memo: '')), isTrue);
    expect(original.hasSameValues(original.copyWith(outflowCents: 1)), isFalse);
  });

  test('amount getters derive from cents', () {
    final transaction = sample(outflowCents: 1250, inflowCents: 300);
    expect(transaction.netCents, -950);
    expect(transaction.outflow, 12.5);
    expect(transaction.inflow, 3.0);
    expect(transaction.net, -9.5);
  });
}
