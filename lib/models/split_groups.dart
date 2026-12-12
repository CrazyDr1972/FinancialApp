import 'ids.dart';
import 'transaction.dart';

final _splitPrefix = RegExp(r'^Split \((\d+)/(\d+)\)\s*(.*)$');

/// The `Split (i/n)` prefix YNAB puts on the memo of each part of a split.
bool hasSplitPrefix(String memo) => _splitPrefix.hasMatch(memo);

/// The memo without its `Split (i/n)` prefix.
String withoutSplitPrefix(String memo) =>
    memo.replaceFirst(RegExp(r'^Split \(\d+/\d+\)\s*'), '').trim();

/// [transactions] with the `Split (i/n)` prefix removed from the memo of
/// every part that has a split id. YNAB numbers the parts that way; here the
/// id groups them, so the prefix is dropped.
List<Transaction> stripSplitPrefixes(List<Transaction> transactions) {
  var changed = false;
  final result = [
    for (final t in transactions)
      if (t.splitId != null && hasSplitPrefix(t.memo))
        () {
          changed = true;
          return t.copyWith(memo: withoutSplitPrefix(t.memo));
        }()
      else
        t,
  ];
  return changed ? result : transactions;
}

/// How splits were grouped before [Transaction.splitId] existed: by date,
/// account and the memo after the prefix. Only used to give older rows an id.
String? legacySplitKey(Transaction transaction) {
  final match = _splitPrefix.firstMatch(transaction.memo);
  if (match == null) return null;
  final date = transaction.date;
  return '${date.year}-${date.month}-${date.day}|${transaction.account}|'
      '${match.group(3)!.trim()}';
}

/// The group key of a part: its [Transaction.splitId], or for an older row
/// without one the legacy key. Null for a transaction that is not a part.
String? splitGroupKey(Transaction transaction) =>
    transaction.splitId ?? legacySplitKey(transaction);

/// Rows of one account and date that are numbered 1..n of an n-part split,
/// each number once, are taken to be one split (whatever their memos).
/// Returns their group key per row index; other rows are not included.
Map<int, String> _completeBuckets(List<Transaction> transactions) {
  final buckets = <String, List<int>>{};
  for (var i = 0; i < transactions.length; i++) {
    final t = transactions[i];
    final match = _splitPrefix.firstMatch(t.memo);
    if (match == null || t.splitId != null) continue;
    final date = t.date;
    final key =
        '${date.year}-${date.month}-${date.day}|${t.account}|${match.group(2)}';
    buckets.putIfAbsent(key, () => []).add(i);
  }
  final result = <int, String>{};
  for (final entry in buckets.entries) {
    final count = int.parse(entry.key.split('|').last);
    final numbers = [
      for (final i in entry.value)
        int.parse(_splitPrefix.firstMatch(transactions[i].memo)!.group(1)!),
    ]..sort();
    final complete =
        numbers.length == count &&
        [for (var n = 1; n <= count; n++) n].every((n) => numbers[n - 1] == n);
    if (!complete) continue;
    for (final i in entry.value) {
      result[i] = entry.key;
    }
  }
  return result;
}

/// Gives the parts of splits that were made before split ids existed (or
/// edited by an older app) an id. Numbered parts that form one complete
/// split get a shared id; for the rest the legacy key groups them, joining
/// an existing id in the group. Ids are derived from the grouping, so every
/// device assigns the same. Returns [transactions] itself when nothing
/// changes.
List<Transaction> assignMissingSplitIds(List<Transaction> transactions) {
  final idByKey = <String, String>{};
  for (final transaction in transactions) {
    final key = legacySplitKey(transaction);
    final id = transaction.splitId;
    if (key != null && id != null) idByKey.putIfAbsent(key, () => id);
  }
  final complete = _completeBuckets(transactions);
  var changed = false;
  final result = [
    for (var i = 0; i < transactions.length; i++)
      () {
        final transaction = transactions[i];
        final key = legacySplitKey(transaction);
        if (key == null || transaction.splitId != null) return transaction;
        changed = true;
        final bucket = complete[i];
        if (bucket != null) {
          return transaction.copyWith(
            splitId: stableId('split-bucket\u0000$bucket'),
          );
        }
        return transaction.copyWith(
          splitId: idByKey.putIfAbsent(key, () => stableId('split\u0000$key')),
        );
      }(),
  ];
  return changed ? result : transactions;
}
