import 'ids.dart';
import 'money.dart';

/// A single register line. Identity is the [id]: two instances with the same
/// id are the same transaction (possibly in different edit states).
class Transaction {
  Transaction({
    String? id,
    required this.account,
    required this.flag,
    required this.date,
    required this.payee,
    required this.category,
    required this.categoryGroup,
    required this.memo,
    required this.outflowCents,
    required this.inflowCents,
    required this.cleared,
    this.transferLinkId,
    this.splitId,
    this.bankRef,
  }) : id = id ?? newId();

  final String id;
  final String account;
  final String flag;
  final DateTime date;
  final String payee;
  final String category;
  final String categoryGroup;
  final String memo;
  final int outflowCents;
  final int inflowCents;
  final String cleared;
  final String? transferLinkId;

  /// Shared by every part of a split; null for a plain transaction. Parts
  /// are grouped by this, never by their memo (which may differ per part).
  final String? splitId;

  /// The bank's reference number of an imported line (not shown); lets a
  /// later import recognise the line again.
  final String? bankRef;

  int get netCents => inflowCents - outflowCents;

  /// Display helpers; do arithmetic on the `*Cents` fields instead.
  double get outflow => fromCents(outflowCents);
  double get inflow => fromCents(inflowCents);
  double get net => fromCents(netCents);

  /// Returns a modified copy that keeps the same [id] unless one is given.
  /// Pass `id: newId()` when the copy is a new transaction (e.g. duplicate).
  /// [clearTransferLink] drops the link to a transfer's other side.
  Transaction copyWith({
    String? id,
    String? account,
    String? cleared,
    String? flag,
    DateTime? date,
    String? memo,
    String? payee,
    String? category,
    String? categoryGroup,
    int? outflowCents,
    int? inflowCents,
    String? transferLinkId,
    bool clearTransferLink = false,
    String? splitId,
    bool clearSplitId = false,
    String? bankRef,
  }) => Transaction(
    id: id ?? this.id,
    account: account ?? this.account,
    date: date ?? this.date,
    payee: payee ?? this.payee,
    category: category ?? this.category,
    categoryGroup: categoryGroup ?? this.categoryGroup,
    memo: memo ?? this.memo,
    outflowCents: outflowCents ?? this.outflowCents,
    inflowCents: inflowCents ?? this.inflowCents,
    cleared: cleared ?? this.cleared,
    flag: flag ?? this.flag,
    transferLinkId: clearTransferLink
        ? null
        : transferLinkId ?? this.transferLinkId,
    splitId: clearSplitId ? null : splitId ?? this.splitId,
    bankRef: bankRef ?? this.bankRef,
  );

  /// True when every field except [id] matches, i.e. an edit changed nothing.
  bool hasSameValues(Transaction other) =>
      account == other.account &&
      flag == other.flag &&
      date == other.date &&
      payee == other.payee &&
      category == other.category &&
      categoryGroup == other.categoryGroup &&
      memo == other.memo &&
      outflowCents == other.outflowCents &&
      inflowCents == other.inflowCents &&
      cleared == other.cleared &&
      transferLinkId == other.transferLinkId &&
      splitId == other.splitId &&
      bankRef == other.bankRef;

  @override
  bool operator ==(Object other) => other is Transaction && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Transaction($id, $account, ${date.toIso8601String()}, $payee, '
      'out=$outflowCents, in=$inflowCents)';
}
