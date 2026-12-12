import '../models/ids.dart';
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

/// What the import would do with one bank line.
class PlannedBankLine {
  PlannedBankLine({
    required this.line,
    required this.rows,
    this.matched,
    this.matchedBy,
  });

  final BankLine line;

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
  BankImportPlan(this.lines);
  final List<PlannedBankLine> lines;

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

  // What the register already knows about merchants.
  final learned = <String, ({String payee, String category, String group})>{};
  for (final line in statement.lines) {
    final match = matches[line.reference];
    if (match == null || line.isPayment) continue;
    final t = match.$1;
    if (t.splitId != null ||
        t.payee.isEmpty ||
        transferTargetOf(t.payee) != null) {
      continue;
    }
    learned[_key(bankPayeeName(line.description))] = (
      payee: t.payee,
      category: t.category,
      group: t.categoryGroup,
    );
  }
  final payeeNames = <String>{
    for (final t in existing)
      if (t.payee.isNotEmpty && transferTargetOf(t.payee) == null) t.payee,
  };
  final payeeKeys = {for (final name in payeeNames) _key(name): name};

  String resolvePayee(String candidate) {
    final key = _key(candidate);
    final fromMatches = learned[key];
    if (fromMatches != null) return fromMatches.payee;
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
      final payee = resolvePayee(bankPayeeName(line.description));
      final learnedCategory = learned[_key(bankPayeeName(line.description))];
      final category = learnedCategory != null && learnedCategory.payee == payee
          ? (category: learnedCategory.category, group: learnedCategory.group)
          : categoryFor(payee);
      rows.add(
        Transaction(
          account: account,
          flag: 'Red',
          date: line.date,
          payee: payee,
          category: category.category,
          categoryGroup: category.group,
          memo: line.installment == null
              ? ''
              : 'Δόση ${line.installment}/${line.installmentCount}',
          outflowCents: line.cents,
          inflowCents: 0,
          cleared: 'Uncleared',
          bankRef: line.reference,
        ),
      );
    }
    planned.add(PlannedBankLine(line: line, rows: rows));
  }
  return BankImportPlan(planned);
}
