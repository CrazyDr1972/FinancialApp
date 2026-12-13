import 'ids.dart';
import 'memo_total.dart';
import 'money.dart';
import 'scheduled_transaction.dart';
import 'transaction.dart';
import 'transfer_pairs.dart';

/// Purchases paid in monthly instalments. Each instalment is a transaction of
/// its own (dated the month it is charged), with `Δόση n/m` in its memo and
/// the total of the purchase after it.
final installmentNotePattern = RegExp(r'Δόση\s+(\d+)\s*/\s*(\d+)');

/// The `Δόση n/m` of a memo, or null.
({int number, int count})? installmentOf(String memo) {
  final match = installmentNotePattern.firstMatch(memo);
  if (match == null) return null;
  return (
    number: int.parse(match.group(1)!),
    count: int.parse(match.group(2)!),
  );
}

/// [memo] saying it is instalment [number] of [count]: a note already there is
/// replaced, else one is put in front.
String withInstallmentNote(String memo, int number, int count) {
  final note = 'Δόση $number/$count';
  if (installmentNotePattern.hasMatch(memo)) {
    return memo.replaceFirst(installmentNotePattern, note);
  }
  final text = memo.trim();
  return text.isEmpty ? note : '$note - $text';
}

/// [total] cents in [count] amounts that differ by at most a cent.
List<int> evenCents(int total, int count) => [
  for (var i = 0; i < count; i++)
    total ~/ count + (i < total.remainder(count) ? 1 : 0),
];

/// The date [months] after [first], on the same day of the month (or its
/// last day, for a shorter month).
DateTime installmentDate(DateTime first, int months) {
  var date = first;
  for (var i = 0; i < months; i++) {
    date = nextOccurrence(date, Frequency.monthly, first.day)!;
  }
  return date;
}

/// [rows] plus the other side of every transfer among them to one of
/// [accounts]; the two sides of each are linked.
List<Transaction> withOtherSides(List<Transaction> rows, Set<String> accounts) {
  final result = <Transaction>[];
  final otherSides = <Transaction>[];
  for (final row in rows) {
    final target = transferTargetOf(row.payee);
    if (target == null ||
        target == row.account ||
        !accounts.contains(target) ||
        row.netCents == 0) {
      result.add(row);
      continue;
    }
    final link = newId();
    result.add(row.copyWith(transferLinkId: link));
    otherSides.add(
      Transaction(
        account: target,
        flag: row.flag,
        date: row.date,
        payee: 'Transfer: ${row.account}',
        category: 'Category not needed',
        categoryGroup: '',
        memo: row.memo,
        outflowCents: row.inflowCents,
        inflowCents: row.outflowCents,
        cleared: 'Uncleared',
        transferLinkId: link,
      ),
    );
  }
  return [...result, ...otherSides];
}

/// [parts] (a plain transaction, or the parts of a split) with [cents] as the
/// total, shared out as before.
List<Transaction> withTotalCents(List<Transaction> parts, int cents) {
  final amounts = rescaleSignedCents([
    for (final part in parts) -part.netCents,
  ], cents);
  return [
    for (var i = 0; i < parts.length; i++)
      parts[i].copyWith(
        outflowCents: amounts[i] > 0 ? amounts[i] : 0,
        inflowCents: amounts[i] < 0 ? -amounts[i] : 0,
      ),
  ];
}

/// New, uncleared transactions for instalment [number] of [count], shaped
/// like [template] (the parts of another instalment), without transfer sides.
List<Transaction> installmentRows({
  required List<Transaction> template,
  required int number,
  required int count,
  required DateTime date,
  required int cents,
}) {
  final splitId = template.length > 1 ? newId() : null;
  return [
    for (final part in withTotalCents(template, cents))
      Transaction(
        account: part.account,
        flag: part.flag,
        date: date,
        payee: part.payee,
        category: part.category,
        categoryGroup: part.categoryGroup,
        memo: withInstallmentNote(part.memo, number, count),
        outflowCents: part.outflowCents,
        inflowCents: part.inflowCents,
        cleared: 'Uncleared',
        splitId: splitId,
      ),
  ];
}

/// Turns the purchase [parts] into instalment [number] of [count] (on [date])
/// and makes the ones after it, a month apart. The purchase's own rows are
/// changed, so they keep their ids (and receipts); [otherSides] are the other
/// sides of its transfers, by the part's id.
({List<Transaction> changed, List<Transaction> added}) convertToInstallments({
  required List<Transaction> parts,
  required Map<String, Transaction> otherSides,
  required int totalCents,
  required int count,
  required DateTime date,
  required Set<String> accounts,
  int number = 1,
}) {
  final amounts = evenCents(totalCents, count);
  final first = [
    for (final part in withTotalCents(parts, amounts[number - 1]))
      part.copyWith(
        date: date,
        memo: memoWithTotal(
          withInstallmentNote(part.memo, number, count),
          fromCents(totalCents),
        ),
      ),
  ];
  final changed = [...first];
  for (final part in first) {
    final other = otherSides[part.id];
    if (other == null) continue;
    changed.add(
      other.copyWith(
        date: date,
        memo: part.memo,
        outflowCents: part.inflowCents,
        inflowCents: part.outflowCents,
      ),
    );
  }
  return (
    changed: changed,
    added: [
      for (var n = number + 1; n <= count; n++)
        ...withOtherSides(
          installmentRows(
            template: first,
            number: n,
            count: count,
            date: installmentDate(date, n - number),
            cents: amounts[n - 1],
          ),
          accounts,
        ),
    ],
  );
}
