import '../models/ids.dart';
import '../models/memo_total.dart';
import '../models/money.dart';
import '../models/split_groups.dart';
import '../models/transaction.dart';
import '../models/transfer_pairs.dart';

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
}

class BankStatement {
  const BankStatement({required this.lines, this.cardLast4});
  final List<BankLine> lines;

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
List<Transaction> buildBankRows({
  required BankLine line,
  required String account,
  required List<BankPart> parts,
  required Set<String> accounts,
}) {
  final splitId = parts.length > 1 ? newId() : null;
  final rows = <Transaction>[];
  final otherSides = <Transaction>[];
  for (final part in parts) {
    final target = transferTargetOf(part.payee);
    final isTransfer =
        target != null &&
        target != account &&
        accounts.contains(target) &&
        part.cents != 0;
    final link = isTransfer ? newId() : null;
    final row = Transaction(
      account: account,
      flag: 'Red',
      date: line.date,
      payee: part.payee,
      category: isTransfer && part.category.isEmpty
          ? _noCategory
          : part.category,
      categoryGroup: part.categoryGroup,
      memo: bankMemo(line, parts, part),
      outflowCents: part.cents > 0 ? part.cents : 0,
      inflowCents: part.cents < 0 ? -part.cents : 0,
      cleared: 'Uncleared',
      splitId: splitId,
      transferLinkId: link,
      bankRef: line.reference,
    );
    rows.add(row);
    if (isTransfer) {
      otherSides.add(
        Transaction(
          account: target,
          flag: 'Red',
          date: line.date,
          payee: 'Transfer: $account',
          category: _noCategory,
          categoryGroup: '',
          memo: row.memo,
          outflowCents: row.inflowCents,
          inflowCents: row.outflowCents,
          cleared: 'Uncleared',
          transferLinkId: link,
        ),
      );
    }
  }
  return [...rows, ...otherSides];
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
/// parts of any split carry the split's total.
String bankMemo(BankLine line, List<BankPart> parts, BankPart part) {
  final merchant = parts
      .map((p) => p.payee)
      .where((payee) => transferTargetOf(payee) == null)
      .firstOrNull;
  final total = fromCents(line.cents);
  if (merchant != null &&
      isMarketplace(merchant) &&
      part.memo.replaceAll(_installmentNote, '').trim().isEmpty) {
    return memoWithTotal(
      part.memo.isEmpty ? merchant : '${part.memo} - $merchant',
      total,
    );
  }
  return parts.length > 1 ? memoWithTotal(part.memo, total) : part.memo;
}

/// What the import would do with one bank line.
class PlannedBankLine {
  PlannedBankLine({
    required this.line,
    required this.rows,
    this.matched,
    this.matchedBy,
    this.parts = const [],
  });

  final BankLine line;

  /// The suggested parts of a new charge (empty for a payment).
  final List<BankPart> parts;

  /// New rows to add (the line's row, and the other side of a payment's
  /// transfer); empty for a line that is already in the register.
  final List<Transaction> rows;

  /// The existing row this line is the same as, if any.
  final Transaction? matched;

  /// `reference` when found by its bank reference, `amount` when by amount
  /// and date.
  final String? matchedBy;

  bool get isNew => matched == null;
}

class BankImportPlan {
  BankImportPlan(this.lines, this.suggest, this.referencePayees);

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

  /// Existing rows that matched by amount and date and now get the bank's
  /// reference, so later imports find them exactly.
  List<Transaction> get stamped => [
    for (final l in known)
      if (l.matchedBy == 'amount')
        l.matched!.copyWith(bankRef: l.line.reference),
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

  // 2. Rows from before (e.g. YNAB): same amount, near the same date.
  int gap(DateTime a, DateTime b) => a.difference(b).inDays.abs();
  final ordered = [...statement.lines]
    ..sort((a, b) => a.date.compareTo(b.date));
  for (final line in ordered) {
    if (matches.containsKey(line.reference)) continue;
    List<Transaction>? best;
    var bestGap = dayTolerance + 1;
    for (final entry in units.entries) {
      final parts = entry.value;
      if (used.contains(entry.key) || parts.any((t) => t.bankRef != null)) {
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
      final source = paymentSource;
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
          payee: source == null ? 'Πληρωμή κάρτας' : 'Transfer: $source',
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
      planned.add(
        PlannedBankLine(
          line: line,
          parts: parts,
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
  });
}
