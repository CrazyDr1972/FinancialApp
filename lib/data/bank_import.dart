import 'dart:math' as math;

import '../models/ids.dart';
import '../models/installments.dart';
import '../models/memo_total.dart';
import '../models/money.dart';
import '../models/split_groups.dart';
import '../models/transaction.dart';
import '../models/transfer_pairs.dart';
import 'account_import.dart';

/// One line of a bank statement file.
class BankLine {
  const BankLine({
    required this.transactionDate,
    required this.valueDate,
    required this.description,
    required this.reference,
    required this.cents,
    this.installment,
    this.installmentCount,
  });

  /// The date of the purchase.
  final DateTime transactionDate;

  /// The date the bank booked it (the date of the instalment for one).
  final DateTime valueDate;

  /// The bank's text, as written (with its padding).
  final String description;

  /// The bank's reference number (unique per line).
  final String reference;

  /// Positive for a charge (outflow), negative for a payment (inflow).
  final int cents;

  /// `n` and `m` of an instalment `ΔΟΣΗ n/m`.
  final int? installment;
  final int? installmentCount;

  bool get isPayment => cents < 0;

  /// The date the line is entered under: an instalment is entered on the
  /// day it is charged, anything else on the day of the purchase.
  DateTime get date => installment == null ? transactionDate : valueDate;

  /// The same for every instalment of one purchase; null for other lines.
  String? get series => installment == null
      ? null
      : '${transactionDate.toIso8601String()}|'
            '${bankMerchantKey(description)}|$installmentCount';

  /// The total of the purchase, when every instalment is like this one.
  int get estimatedTotalCents => cents * (installmentCount ?? 1);
}

class BankStatement {
  const BankStatement({
    required this.lines,
    this.cardLast4,
    this.debit = false,
    this.business = false,
  });
  final List<BankLine> lines;

  /// A debit card's movements: the account is a bank account, so money in is
  /// a refund, not the payment of a card.
  final bool debit;

  /// The card of the business account.
  final bool business;

  /// The last four digits of the card, when the file names it.
  final String? cardLast4;
}

final _datePattern = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$');
final _installmentPattern = RegExp(r'ΔΟΣΗ\s+(\d+)\s*/\s*(\d+)');

DateTime? _parseDate(String text) {
  final match = _datePattern.firstMatch(text.trim());
  if (match == null) return null;
  return DateTime(
    int.parse(match.group(3)!),
    int.parse(match.group(2)!),
    int.parse(match.group(1)!),
  );
}

/// `1.234,56 EUR` or `-974,26 EUR` as cents (null if it is not an amount).
int? _parseAmount(String text) {
  final match = RegExp(
    r'^(-?)\s*([\d.]+),(\d{2})\s*(?:EUR)?$',
  ).firstMatch(text.trim());
  if (match == null) return null;
  final whole = int.tryParse(match.group(2)!.replaceAll('.', ''));
  if (whole == null) return null;
  final cents = whole * 100 + int.parse(match.group(3)!);
  return match.group(1) == '-' ? -cents : cents;
}

/// Reads the "Κινήσεις Πιστωτικών Καρτών" export of Piraeus Bank (tab
/// separated: category, transaction date, value date, description,
/// reference, amount). Lines that do not look like transactions are skipped.
BankStatement parsePiraeusCardStatement(String text) {
  final lines = <BankLine>[];
  String? last4;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final cells = raw.split('\t');
    if (last4 == null && raw.contains('*')) {
      last4 = RegExp(r'\*+(\d{4})\b').firstMatch(raw)?.group(1);
    }
    if (cells.length < 6) continue;
    final transactionDate = _parseDate(cells[1]);
    final valueDate = _parseDate(cells[2]);
    final cents = _parseAmount(cells[5]);
    final reference = cells[4].trim();
    if (transactionDate == null ||
        valueDate == null ||
        cents == null ||
        reference.isEmpty) {
      continue;
    }
    final installment = _installmentPattern.firstMatch(cells[3]);
    lines.add(
      BankLine(
        transactionDate: transactionDate,
        valueDate: valueDate,
        description: cells[3].trim(),
        reference: reference,
        cents: cents,
        installment: installment == null
            ? null
            : int.parse(installment.group(1)!),
        installmentCount: installment == null
            ? null
            : int.parse(installment.group(2)!),
      ),
    );
  }
  return BankStatement(lines: lines, cardLast4: last4);
}

/// Whether [text] is Piraeus Bank's export of a debit card.
bool isPiraeusDebitStatement(String text) =>
    text.contains('Κινήσεις Χρεωστικών Καρτών');

/// Reads the "Κινήσεις Χρεωστικών Καρτών" export (tab separated: category,
/// description, transaction date, value date, account, reference, amount).
BankStatement parsePiraeusDebitStatement(String text) {
  final lines = <BankLine>[];
  String? last4;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final cells = raw.split('\t');
    last4 ??= RegExp(r'\*+(\d{4})\b').firstMatch(raw)?.group(1);
    if (cells.length < 7) continue;
    final transactionDate = _parseDate(cells[2]);
    final valueDate = _parseDate(cells[3]);
    final reference = cells[5].trim();
    final amount = _parseAmount(cells[6]);
    if (transactionDate == null ||
        valueDate == null ||
        amount == null ||
        reference.isEmpty) {
      continue;
    }
    lines.add(
      BankLine(
        transactionDate: transactionDate,
        valueDate: valueDate,
        // Without "Αγορά -", the order's number and phone numbers.
        description: cells[1]
            .replaceFirst(RegExp(r'^\s*Αγορά\s*-\s*'), '')
            .replaceAll(RegExp(r'\bPO\d{8,}|\+?\d{8,}'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim(),
        reference: reference,
        // Written from the account's side: a purchase is negative.
        cents: -amount,
      ),
    );
  }
  return BankStatement(
    lines: lines,
    cardLast4: last4,
    debit: true,
    business: text.contains('Business Debit'),
  );
}

/// The merchant of a bank description: without the `ΑΓΟΡΑ -` prefix, the
/// instalment note, and the town and country that follow the padding.
String bankPayeeName(String description) {
  var text = description
      .replaceFirst(RegExp(r'^ΑΓΟΡΑ(?:\s+ΜΕ\s+ΔΟΣΕΙΣ)?\s*-\s*'), '')
      .replaceAll(_installmentPattern, ' ');
  text = text.trim();
  final first = text.split(RegExp(r'\s{2,}')).first.trim();
  return first.isEmpty ? description.trim() : first;
}

final _noise = RegExp(r'[^\p{L}\p{N}]', unicode: true);

/// A comparison key: lower case letters and digits only.
String _key(String text) => text.toLowerCase().replaceAll(_noise, '');

/// One part of the transaction to be made for a charge: the only one of a
/// plain transaction, or one of a split's.
class BankPart {
  const BankPart({
    required this.payee,
    required this.cents,
    this.category = '',
    this.categoryGroup = '',
    this.memo = '',
  });

  final String payee;

  /// Positive for an outflow (a split may also have inflow parts).
  final int cents;
  final String category;
  final String categoryGroup;
  final String memo;
}

const _noCategory = 'Category not needed';

/// The rows for the charge [line] on [account], made of [parts]: a plain
/// transaction for one part, a split for more. A part paid to another of
/// [accounts] (`Transfer : X`) also gets the other side of the transfer.
///
/// For an instalment, [following] are the numbers of the later ones to make
/// too, and [totalCents] the total of the purchase: what the earlier ones
/// leave of it is shared among the later ones.
List<Transaction> buildBankRows({
  required BankLine line,
  required String account,
  required List<BankPart> parts,
  required Set<String> accounts,
  int? totalCents,
  List<int> following = const [],
}) {
  final splitId = parts.length > 1 ? newId() : null;
  final rows = [
    for (final part in parts)
      Transaction(
        account: account,
        flag: 'Red',
        date: line.date,
        payee: part.payee,
        category: part.category.isEmpty && transferTargetOf(part.payee) != null
            ? _noCategory
            : part.category,
        categoryGroup: part.categoryGroup,
        memo: bankMemo(line, parts, part, totalCents: totalCents),
        outflowCents: part.cents > 0 ? part.cents : 0,
        inflowCents: part.cents < 0 ? -part.cents : 0,
        cleared: 'Uncleared',
        splitId: splitId,
        bankRef: line.reference,
      ),
  ];
  final result = withOtherSides(rows, accounts);
  if (following.isEmpty) return result;

  final number = line.installment!;
  final count = line.installmentCount!;
  final left = (totalCents ?? line.estimatedTotalCents) - line.cents * number;
  final amounts = left >= count - number
      ? evenCents(left, count - number)
      : [for (var n = number; n < count; n++) line.cents];
  return [
    ...result,
    for (final n in following)
      ...withOtherSides(
        installmentRows(
          template: rows,
          number: n,
          count: count,
          date: installmentDate(line.date, n - number),
          cents: amounts[n - number - 1],
        ),
        accounts,
      ),
  ];
}

final _installmentNote = RegExp(r'\s*-?\s*Δόση \d+/\d+');

/// An earlier transaction's [memo] as the memo for [line]: without the split
/// prefix and with this line's instalment note instead of an old one.
String _memoFor(String memo, BankLine line) {
  final text = withoutSplitPrefix(memo)
      .replaceAll(_installmentNote, '')
      .replaceFirst(RegExp(r'^\s*-\s*'), '')
      .trim();
  if (line.installment == null) return text;
  final note = 'Δόση ${line.installment}/${line.installmentCount}';
  return text.isEmpty ? note : '$note - $text';
}

/// The key under which the payee chosen for a bank description is remembered.
String bankMerchantKey(String description) => _key(bankPayeeName(description));

/// Marketplaces: what was bought differs every time, so the memos of earlier
/// purchases are not copied (the merchant and total are enough), a split is
/// shared out equally, and the categories are those used last.
const _marketplaces = ['skroutz', 'wolt', 'efood'];

bool isMarketplace(String payee) => _marketplaces.any(_key(payee).contains);

/// The parts for [line] categorised like [template] (an earlier transaction,
/// or another line of this import), the memos left to the default. The amount
/// is shared out equally for a marketplace, else in the template's
/// proportions.
List<BankPart> reshapeBankParts(BankLine line, List<BankPart> template) {
  final amounts = template.any((part) => isMarketplace(part.payee))
      ? allocateCents(line.cents, [for (final _ in template) 1])
      : rescaleSignedCents([for (final p in template) p.cents], line.cents);
  return [
    for (var i = 0; i < template.length; i++)
      BankPart(
        payee: template[i].payee,
        category: template[i].category,
        categoryGroup: template[i].categoryGroup,
        memo: _memoFor('', line),
        cents: amounts[i],
      ),
  ];
}

/// The memo [part] (one of [parts]) is entered with. A marketplace's memo
/// with nothing but the instalment note gets the merchant and the total; the
/// parts of any split carry the total. An instalment says which it is and the
/// total of the purchase ([totalCents], else estimated).
String bankMemo(
  BankLine line,
  List<BankPart> parts,
  BankPart part, {
  int? totalCents,
}) {
  final merchant = parts
      .map((p) => p.payee)
      .where((payee) => transferTargetOf(payee) == null)
      .firstOrNull;
  final bare =
      merchant != null &&
      isMarketplace(merchant) &&
      part.memo.replaceAll(_installmentNote, '').trim().isEmpty;
  var memo = part.memo;
  if (bare) memo = memo.isEmpty ? merchant : '$memo - $merchant';
  final installment = line.installment;
  if (installment != null) {
    memo = withInstallmentNote(memo, installment, line.installmentCount!);
  }
  if (!bare && installment == null && parts.length == 1) return memo;
  final total = installment == null
      ? line.cents
      : totalCents ?? line.estimatedTotalCents;
  return memoWithTotal(memo, fromCents(total));
}

/// What the import would do with one bank line.
class PlannedBankLine {
  PlannedBankLine({
    required this.line,
    required this.rows,
    this.matched,
    this.matchedBy,
    this.parts = const [],
    this.following = const [],
    this.fullCharge,
    this.optional = false,
    this.note,
    this.replaces = const [],
    this.extra = const [],
  });

  /// Rows that go when this line is added (entries it sums up).
  final List<Transaction> replaces;

  /// Further rows added with it.
  final List<Transaction> extra;

  /// Left unticked until the user picks it.
  final bool optional;

  /// Shown under the line.
  final String? note;

  /// For a new instalment, the numbers of the later ones that are neither in
  /// the file nor in the register.
  final List<int> following;

  /// A transaction with the whole amount of a new instalment's purchase, if
  /// one is already entered.
  final Transaction? fullCharge;

  final BankLine line;

  /// The suggested parts of a new charge (empty for a payment).
  final List<BankPart> parts;

  /// New rows to add (the line's row, and the other side of a payment's
  /// transfer); empty for a line that is already in the register.
  final List<Transaction> rows;

  /// The existing row this line is the same as, if any.
  final Transaction? matched;

  /// `reference` when found by its bank reference, `installment` when it is
  /// an instalment made ahead, `amount` when by amount and date.
  final String? matchedBy;

  bool get isNew => matched == null;
}

class BankImportPlan {
  BankImportPlan(
    this.lines,
    this.suggest,
    this.referencePayees, {
    this.installmentUpdates = const [],
    this.references,
    this.notes = const [],
    this.settles = false,
    this.unmatched = const [],
    this.check,
  });

  /// For a bank account's statement: its differences and balance.
  final AccountCheck? check;

  /// The file is the account's statement: what matches it, or is added from
  /// it, is locked (reconciled).
  final bool settles;

  /// Rows of the file's period that the file does not have.
  final List<String> unmatched;

  /// The matched rows to mark with the bank's reference, when the planner
  /// chose them itself (else those matched by amount).
  final List<Transaction>? references;

  /// Changes to existing rows, to show before importing.
  final List<String> notes;

  /// Rows made ahead for instalments that the file now has, with the bank's
  /// amount, date and reference.
  final List<Transaction> installmentUpdates;

  /// The payee the register has now for merchants whose earlier lines are
  /// found by their bank reference (so it includes later corrections), by
  /// [bankMerchantKey].
  final Map<String, String> referencePayees;
  final List<PlannedBankLine> lines;

  /// The parts suggested for a charge paid to a payee: shaped like the latest
  /// transaction of that payee (split or not).
  final List<BankPart> Function(BankLine line, String payee) suggest;

  Iterable<PlannedBankLine> get fresh => lines.where((l) => l.isNew);
  Iterable<PlannedBankLine> get known => lines.where((l) => !l.isNew);

  /// Existing rows to change: those that matched by amount and date get the
  /// bank's reference, so later imports find them exactly, and instalments
  /// made ahead get what the bank charged.
  List<Transaction> get stamped => [
    ...installmentUpdates,
    ...references ??
        [
          for (final l in known)
            if (l.matchedBy == 'amount')
              l.matched!.copyWith(bankRef: l.line.reference),
        ],
  ];
}

/// Matches the lines of [statement] with the rows of [account] already in
/// [existing] and builds the rows for those that are new.
BankImportPlan planBankImport({
  required BankStatement statement,
  required String account,
  required List<Transaction> existing,
  Map<String, String> aliases = const {},
  int dayTolerance = 4,
}) {
  final inAccount = [
    for (final t in existing)
      if (t.account == account) t,
  ];
  final used = <String>{};
  final matches = <String, (Transaction, String)>{};

  // A split counts as one transaction with the total of its parts, since
  // the bank charges the total.
  String unitOf(Transaction t) => t.splitId ?? t.id;
  final units = <String, List<Transaction>>{};
  for (final t in inAccount) {
    units.putIfAbsent(unitOf(t), () => []).add(t);
  }

  // The reference of the account's statement does not stand for a card line.
  bool stampedByCard(Transaction t) =>
      t.bankRef != null && !t.bankRef!.startsWith('acct:');

  // 1. Lines already imported before (same bank reference).
  final byRef = {
    for (final t in inAccount)
      if (t.bankRef != null) t.bankRef!: t,
  };
  for (final line in statement.lines) {
    final found = byRef[line.reference];
    if (found != null && used.add(unitOf(found))) {
      matches[line.reference] = (found, 'reference');
    }
  }

  int gap(DateTime a, DateTime b) => a.difference(b).inDays.abs();
  int netOf(List<Transaction> parts) =>
      parts.fold<int>(0, (sum, t) => sum + t.netCents);
  bool near(int a, int b) => (a - b).abs() <= math.max(100, b.abs() ~/ 20);
  ({int number, int count})? noteOf(List<Transaction> parts) =>
      parts.map((t) => installmentOf(t.memo)).nonNulls.firstOrNull;

  // 2. Instalments made ahead: the same number, around the same date and
  // amount. They take the bank's amount and date.
  final updates = <Transaction>[];
  for (final line in statement.lines) {
    if (line.installment == null || matches.containsKey(line.reference)) {
      continue;
    }
    final note = (number: line.installment!, count: line.installmentCount!);
    List<Transaction>? best;
    for (final entry in units.entries) {
      final parts = entry.value;
      if (used.contains(entry.key) ||
          parts.any(stampedByCard) ||
          noteOf(parts) != note ||
          gap(parts.first.date, line.date) > 20 ||
          !near(-netOf(parts), line.cents)) {
        continue;
      }
      if (best == null ||
          (netOf(parts) + line.cents).abs() <
              (netOf(best) + line.cents).abs()) {
        best = parts;
      }
    }
    if (best == null) continue;
    used.add(unitOf(best.first));
    matches[line.reference] = (best.first, 'installment');
    for (final part in withTotalCents(best, line.cents)) {
      updates.add(part.copyWith(date: line.date, bankRef: line.reference));
      for (final other in existing) {
        if (part.transferLinkId == null ||
            other.transferLinkId != part.transferLinkId ||
            other.id == part.id) {
          continue;
        }
        updates.add(
          other.copyWith(
            date: line.date,
            outflowCents: part.inflowCents,
            inflowCents: part.outflowCents,
          ),
        );
      }
    }
  }

  // 3. Rows from before (e.g. YNAB): same amount, near the same date.
  final ordered = [...statement.lines]
    ..sort((a, b) => a.date.compareTo(b.date));
  for (final line in ordered) {
    if (matches.containsKey(line.reference)) continue;
    List<Transaction>? best;
    var bestGap = dayTolerance + 1;
    for (final entry in units.entries) {
      final parts = entry.value;
      if (used.contains(entry.key) || parts.any(stampedByCard)) {
        continue;
      }
      // Never a different instalment.
      final note = noteOf(parts);
      if (line.installment != null &&
          note != null &&
          note.number != line.installment) {
        continue;
      }
      final net = parts.fold<int>(0, (sum, t) => sum + t.netCents);
      if (net != -line.cents) continue;
      final date = parts
          .map((t) => t.date)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      final distance = [
        gap(date, line.transactionDate),
        gap(date, line.valueDate),
      ].reduce((a, b) => a < b ? a : b);
      if (distance < bestGap) {
        best = parts;
        bestGap = distance;
      }
    }
    if (best != null) {
      used.add(unitOf(best.first));
      matches[line.reference] = (best.first, 'amount');
    }
  }

  // What the register already knows about merchants. A line found by its
  // reference says more than one matched by amount; then a payee other than
  // the bank's own text (renamed by the user), then the latest.
  final learned =
      <
        String,
        ({
          String payee,
          String category,
          String group,
          bool byReference,
          int rank,
          DateTime date,
        })
      >{};
  for (final line in statement.lines) {
    final match = matches[line.reference];
    if (match == null || line.isPayment) continue;
    final parts = units[unitOf(match.$1)]!;
    final t = parts
        .where((t) => t.payee.isNotEmpty && transferTargetOf(t.payee) == null)
        .firstOrNull;
    if (t == null) continue;
    final key = bankMerchantKey(line.description);
    final byReference = match.$2 == 'reference';
    final rank = (byReference ? 2 : 0) + (_key(t.payee) == key ? 0 : 1);
    final seen = learned[key];
    if (seen != null &&
        (seen.rank > rank ||
            (seen.rank == rank && seen.date.isAfter(t.date)))) {
      continue;
    }
    final plain = parts.length == 1;
    learned[key] = (
      payee: t.payee,
      category: plain ? t.category : '',
      group: plain ? t.categoryGroup : '',
      byReference: byReference,
      rank: rank,
      date: t.date,
    );
  }
  final payeeNames = <String>{
    for (final t in existing)
      if (t.payee.isNotEmpty && transferTargetOf(t.payee) == null) t.payee,
  };
  final payeeKeys = {for (final name in payeeNames) _key(name): name};

  String resolvePayee(String candidate) {
    final key = _key(candidate);
    final seen = learned[key];
    if (seen != null && seen.byReference) return seen.payee;
    // The payee the user chose for this merchant before.
    final chosen = aliases[key];
    if (chosen != null && payeeNames.contains(chosen)) return chosen;
    if (seen != null) return seen.payee;
    final exact = payeeKeys[key];
    if (exact != null) return exact;
    String? best;
    for (final entry in payeeKeys.entries) {
      final other = entry.key;
      if (other.length < 4 || key.length < 4) continue;
      if ((key.startsWith(other) || other.startsWith(key)) &&
          (best == null || other.length > _key(best).length)) {
        best = entry.value;
      }
    }
    return best ?? candidate;
  }

  ({String category, String group}) categoryFor(String payee) {
    Transaction? latest;
    for (final t in existing) {
      if (t.payee != payee || t.category.isEmpty || t.splitId != null) {
        continue;
      }
      final sameAccount = t.account == account;
      final latestSameAccount = latest?.account == account;
      if (latest == null ||
          (sameAccount && !latestSameAccount) ||
          (sameAccount == latestSameAccount && t.date.isAfter(latest.date))) {
        latest = t;
      }
    }
    return (
      category: latest?.category ?? '',
      group: latest?.categoryGroup ?? '',
    );
  }

  // Every transaction (a split as one) of any account, for the shape.
  final allUnits = <String, List<Transaction>>{};
  for (final t in existing) {
    allUnits.putIfAbsent(unitOf(t), () => []).add(t);
  }
  final accounts = {for (final t in existing) t.account};

  /// The latest charge paid (wholly or partly) to [payee].
  List<Transaction>? latestCharge(
    String payee, {
    String? only,
    bool categorised = false,
  }) {
    List<Transaction>? latest;
    for (final parts in allUnits.values) {
      if (only != null && parts.first.account != only) continue;
      if (categorised && parts.every((t) => t.category.isEmpty)) continue;
      if (!parts.any((t) => t.payee == payee)) continue;
      if (parts.fold<int>(0, (sum, t) => sum + t.netCents) >= 0) continue;
      if (latest == null ||
          parts.first.date.isAfter(latest.first.date) ||
          (parts.first.date == latest.first.date &&
              parts.first.account == account)) {
        latest = parts;
      }
    }
    return latest;
  }

  List<BankPart> suggest(BankLine line, String payee) {
    if (isMarketplace(payee)) {
      // One that was categorised, if there is any.
      final last =
          latestCharge(payee, only: account, categorised: true) ??
          latestCharge(payee, categorised: true) ??
          latestCharge(payee, only: account) ??
          latestCharge(payee);
      if (last != null) {
        return reshapeBankParts(line, [
          for (final t in last)
            BankPart(
              payee: t.payee,
              category: t.category,
              categoryGroup: t.categoryGroup,
              cents: 0,
            ),
        ]);
      }
    }
    final last = latestCharge(payee);
    if (last != null && last.length > 1) {
      // The same split, shared out in the same proportions.
      final amounts = rescaleSignedCents([
        for (final t in last) -t.netCents,
      ], line.cents);
      return [
        for (var i = 0; i < last.length; i++)
          BankPart(
            payee: last[i].payee,
            category: last[i].category,
            categoryGroup: last[i].categoryGroup,
            memo: _memoFor(last[i].memo, line),
            cents: amounts[i],
          ),
      ];
    }
    final seen = learned[_key(bankPayeeName(line.description))];
    final category =
        seen != null && seen.payee == payee && seen.category.isNotEmpty
        ? (category: seen.category, group: seen.group)
        : categoryFor(payee);
    return [
      BankPart(
        payee: payee,
        category: category.category,
        categoryGroup: category.group,
        memo: _memoFor('', line),
        cents: line.cents,
      ),
    ];
  }

  // Where payments come from: the account most often paying this one.
  final sources = <String, int>{};
  for (final t in inAccount) {
    final target = t.inflowCents > 0 ? transferTargetOf(t.payee) : null;
    if (target != null) sources[target] = (sources[target] ?? 0) + 1;
  }
  String? paymentSource;
  var most = 0;
  sources.forEach((name, count) {
    if (count > most) {
      paymentSource = name;
      most = count;
    }
  });

  // The last instalment the file has of each purchase makes the later ones.
  final lastOfSeries = <String, BankLine>{};
  for (final line in statement.lines) {
    final series = line.series;
    if (series == null) continue;
    final seen = lastOfSeries[series];
    if (seen == null || line.installment! > seen.installment!) {
      lastOfSeries[series] = line;
    }
  }
  List<int> followingOf(BankLine line) {
    if (lastOfSeries[line.series] != line) return const [];
    final count = line.installmentCount!;
    return [
      for (var n = line.installment! + 1; n <= count; n++)
        if (!units.values.any(
          (parts) =>
              noteOf(parts) == (number: n, count: count) &&
              gap(
                    parts.first.date,
                    installmentDate(line.date, n - line.installment!),
                  ) <=
                  20 &&
              near(-netOf(parts), line.cents),
        ))
          n,
    ];
  }

  Transaction? fullChargeOf(BankLine line) {
    if (line.installment == null) return null;
    final total = line.estimatedTotalCents;
    for (final entry in units.entries) {
      final parts = entry.value;
      if (!used.contains(entry.key) &&
          noteOf(parts) == null &&
          (-netOf(parts) - total).abs() <=
              math.max(100, line.installmentCount! * 5) &&
          gap(parts.first.date, line.transactionDate) <= 5) {
        return parts.first;
      }
    }
    return null;
  }

  // What an unmatched debit purchase may already be: an entry of about the
  // same amount and day, or two that add up to it. The user decides.
  String? similar(BankLine line) {
    final near = [
      for (final entry in units.entries)
        if (!used.contains(entry.key) &&
            !entry.value.any(stampedByCard) &&
            netOf(entry.value) < 0 &&
            gap(entry.value.first.date, line.transactionDate) <= 2)
          entry.value,
    ];
    String entry(List<Transaction> parts) {
      final date = parts.first.date;
      final cents = -netOf(parts);
      return '«${parts.first.payee}» '
          '${(cents / 100).toStringAsFixed(2).replaceAll('.', ',')} € '
          '${date.day}/${date.month}';
    }

    for (var i = 0; i < near.length; i++) {
      for (var j = i + 1; j < near.length; j++) {
        if (netOf(near[i]) + netOf(near[j]) == -line.cents) {
          return 'Ίσως υπάρχει ήδη σε δύο εγγραφές: ${entry(near[i])} και '
              '${entry(near[j])}. Επιλέξτε τη μόνο αν λείπει.';
        }
      }
    }
    final limit = math.max(500, line.cents ~/ 5);
    List<Transaction>? best;
    for (final parts in near) {
      final off = (netOf(parts) + line.cents).abs();
      if (off <= limit &&
          (best == null || off < (netOf(best) + line.cents).abs())) {
        best = parts;
      }
    }
    return best == null
        ? null
        : 'Ίσως υπάρχει ήδη με άλλο ποσό: ${entry(best)}. Επιλέξτε τη μόνο '
              'αν είναι άλλη αγορά.';
  }

  final planned = <PlannedBankLine>[];
  final usedOther = <String>{};
  for (final line in statement.lines) {
    final match = matches[line.reference];
    if (match != null) {
      planned.add(
        PlannedBankLine(
          line: line,
          rows: const [],
          matched: match.$1,
          matchedBy: match.$2,
        ),
      );
      continue;
    }
    final rows = <Transaction>[];
    if (line.isPayment) {
      final amount = -line.cents;
      final source = statement.debit ? null : paymentSource;
      String? link;
      var otherExists = false;
      if (source != null) {
        for (final t in existing) {
          if (t.account == source &&
              t.outflowCents == amount &&
              t.inflowCents == 0 &&
              transferTargetOf(t.payee) == account &&
              !usedOther.contains(t.id) &&
              gap(t.date, line.date) <= dayTolerance) {
            usedOther.add(t.id);
            otherExists = true;
            break;
          }
        }
        if (!otherExists) link = newId();
      }
      rows.add(
        Transaction(
          account: account,
          flag: 'Red',
          date: line.date,
          payee: source != null
              ? 'Transfer: $source'
              : statement.debit
              ? resolvePayee(bankPayeeName(line.description))
              : 'Πληρωμή κάρτας',
          category: source == null ? '' : 'Category not needed',
          categoryGroup: '',
          memo: '',
          outflowCents: 0,
          inflowCents: amount,
          cleared: 'Uncleared',
          transferLinkId: link,
          bankRef: line.reference,
        ),
      );
      if (source != null && link != null) {
        rows.add(
          Transaction(
            account: source,
            flag: 'Red',
            date: line.date,
            payee: 'Transfer: $account',
            category: 'Category not needed',
            categoryGroup: '',
            memo: '',
            outflowCents: amount,
            inflowCents: 0,
            cleared: 'Uncleared',
            transferLinkId: link,
          ),
        );
      }
    } else {
      final parts = suggest(
        line,
        resolvePayee(bankPayeeName(line.description)),
      );
      final hint = statement.debit ? similar(line) : null;
      planned.add(
        PlannedBankLine(
          line: line,
          optional: hint != null,
          note: hint,
          parts: parts,
          following: followingOf(line),
          fullCharge: fullChargeOf(line),
          rows: buildBankRows(
            line: line,
            account: account,
            parts: parts,
            accounts: accounts,
          ),
        ),
      );
      continue;
    }
    planned.add(PlannedBankLine(line: line, rows: rows));
  }
  return BankImportPlan(planned, suggest, {
    for (final entry in learned.entries)
      if (entry.value.byReference) entry.key: entry.value.payee,
  }, installmentUpdates: updates);
}
