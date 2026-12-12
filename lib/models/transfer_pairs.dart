import 'transaction.dart';

final _transferName = RegExp(r'^Transfer\s*:\s*(.+)$', caseSensitive: false);

/// The account named by a `Transfer : Account` payee, or null.
String? transferTargetOf(String payee) {
  final name = _transferName.firstMatch(payee.trim())?.group(1)?.trim();
  return name == null || name.isEmpty ? null : name;
}

/// Pairs each transfer's outflow row with its inflow row in the other account
/// (same date and amount, each naming the other account, or the same
/// `transferLinkId`). Returns the inflow row by the outflow row's id.
///
/// Only rows [canHide] accepts are used as the inflow side, since that row
/// disappears from the list.
Map<String, Transaction> pairTransfers(
  List<Transaction> transactions, {
  bool Function(Transaction)? canHide,
}) {
  bool hideable(Transaction t) => canHide?.call(t) ?? true;
  bool isOutflow(Transaction t) => t.outflowCents > 0 && t.inflowCents == 0;
  bool isInflow(Transaction t) => t.inflowCents > 0 && t.outflowCents == 0;
  String day(Transaction t) => '${t.date.year}-${t.date.month}-${t.date.day}';

  final pairs = <String, Transaction>{};
  final used = <String>{};

  final linked = <String, Transaction>{};
  for (final t in transactions) {
    final link = t.transferLinkId;
    if (link != null && isInflow(t) && hideable(t)) linked[link] = t;
  }
  for (final t in transactions) {
    final link = t.transferLinkId;
    if (link == null || !isOutflow(t)) continue;
    final other = linked[link];
    if (other == null || other.account == t.account) continue;
    if (other.inflowCents != t.outflowCents) continue;
    pairs[t.id] = other;
    used.add(other.id);
  }

  final candidates = <String, List<Transaction>>{};
  for (final t in transactions) {
    if (!isInflow(t) || used.contains(t.id) || !hideable(t)) continue;
    final from = transferTargetOf(t.payee);
    if (from == null) continue;
    candidates
        .putIfAbsent('${day(t)}|$from|${t.account}|${t.inflowCents}', () => [])
        .add(t);
  }
  for (final t in transactions) {
    if (!isOutflow(t) || pairs.containsKey(t.id)) continue;
    final to = transferTargetOf(t.payee);
    if (to == null) continue;
    final list = candidates['${day(t)}|${t.account}|$to|${t.outflowCents}'];
    if (list == null || list.isEmpty) continue;
    pairs[t.id] = list.removeAt(0);
  }
  return pairs;
}
