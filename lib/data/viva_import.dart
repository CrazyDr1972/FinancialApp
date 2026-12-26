import '../models/money.dart';
import '../models/transaction.dart';
import 'bank_import.dart';

/// Reads the monthly statement of Viva Wallet (`WalletExtrait_*.xls`, which is
/// an HTML page) and matches it with the account.
enum VivaKind { sale, fee, cashback, purchase }

class VivaLine {
  const VivaLine({
    required this.booked,
    required this.date,
    required this.description,
    required this.cents,
    required this.balance,
  });

  final DateTime booked;

  /// The value date: the day of the purchase or payment.
  final DateTime date;
  final String description;

  /// Positive for money in.
  final int cents;

  /// The wallet's balance after the line, which tells equal lines apart.
  final int balance;

  VivaKind get kind {
    if (description.startsWith('Προμήθεια') ||
        description.contains('Προμήθειας') ||
        description.startsWith('Χρέωση τιμολόγησης') ||
        // A correction of commissions, in the user's favour.
        description.startsWith('Billing Commissions')) {
      return VivaKind.fee;
    }
    if (description.contains('Cashback')) return VivaKind.cashback;
    // One kind is written with a Latin E.
    if (description.contains('κκαθάρισ')) return VivaKind.sale;
    return VivaKind.purchase;
  }

  String get reference => 'viva:${_dayKey(date)}:$cents:$balance';

  /// Without the "bought with the card" words.
  String get merchant => description.replaceFirst(
    RegExp(r'^Αγορά με Viva Wallet(?: Card)?\s*-\s*'),
    '',
  );
}

String _dayKey(DateTime date) =>
    '${date.year}${'${date.month}'.padLeft(2, '0')}'
    '${'${date.day}'.padLeft(2, '0')}';

/// Whether [text] is a Viva Wallet statement.
bool isVivaStatement(String text) =>
    text.contains('<table') && text.contains('Ημ/νία Αξίας');

/// The lines of a statement; rows that are not transactions are skipped.
List<VivaLine> parseVivaStatement(String html) {
  final row = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true);
  final cell = RegExp(r'<td[^>]*>(.*?)</td>', dotAll: true);
  String plain(String value) => value
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  DateTime? day(String value) {
    final match = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(value);
    return match == null
        ? null
        : DateTime(
            int.parse(match.group(3)!),
            int.parse(match.group(2)!),
            int.parse(match.group(1)!),
          );
  }

  int? amount(String value) {
    final number = double.tryParse(
      value.replaceAll('.', '').replaceAll(',', '.'),
    );
    return number == null ? null : toCents(number);
  }

  return [
    for (final match in row.allMatches(html))
      if ([for (final c in cell.allMatches(match.group(1)!)) plain(c.group(1)!)]
          case [final booked, final value, final text, final sum, final rest])
        if ((day(booked), day(value), amount(sum), amount(rest)) case (
          final bookedDay?,
          final valueDay?,
          final cents?,
          final balance?,
        ))
          VivaLine(
            booked: bookedDay,
            date: valueDay,
            description: text,
            cents: cents,
            balance: balance,
          ),
  ];
}

const _feeCategory = 'Viva Payments Κρατήσεις';
const _feeName = 'Προμήθειες και χρεώσεις Viva';

final _noise = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String _key(String text) => text.toLowerCase().replaceAll(_noise, '');

/// Matches [lines] with the rows of [account] and plans what to add and what
/// to correct. Rows entered by hand or by KYZ_Patients count as the same
/// money; a card purchase entered with another amount takes the bank's.
BankImportPlan planVivaImport({
  required List<VivaLine> lines,
  required String account,
  required List<Transaction> existing,
  Map<String, String> aliases = const {},
}) {
  // A file chosen twice counts once.
  final all = {for (final line in lines) line.reference: line}.values.toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  final inAccount = [
    for (final t in existing)
      if (t.account == account) t,
  ];
  final used = <String>{};
  final matches = <String, Transaction>{};
  // Matched rows that get the line's reference.
  final stamp = <String, String>{};
  final updates = <Transaction>[];
  final notes = <String>[];

  // Rows a statement can still claim; KYZ's keep their own reference.
  bool free(Transaction t) =>
      !used.contains(t.id) &&
      t.splitId == null &&
      (t.bankRef == null || t.bankRef!.startsWith('kyz:'));
  int gap(VivaLine line, Transaction t) =>
      (t.date.difference(line.date).inHours / 24).round();
  void claim(VivaLine line, Transaction t, {bool keep = true}) {
    used.add(t.id);
    matches[line.reference] = t;
    if (keep && t.bankRef == null) stamp[t.id] = line.reference;
  }

  // 1. Lines imported before.
  final byRef = {
    for (final t in inAccount)
      if (t.bankRef != null) t.bankRef!: t,
  };
  for (final line in all) {
    final found = byRef[line.reference];
    if (found != null && used.add(found.id)) matches[line.reference] = found;
  }

  // 2. The same amount near the same day, the closest days first.
  for (final (before, after) in const [(1, 1), (4, 4), (10, 6)]) {
    for (final line in all) {
      if (line.kind == VivaKind.fee ||
          line.kind == VivaKind.cashback ||
          matches.containsKey(line.reference)) {
        continue;
      }
      // A patient may be entered days before the money arrives.
      if (before > 4 && line.kind != VivaKind.sale) continue;
      Transaction? best;
      for (final t in inAccount) {
        if (!free(t) || t.netCents != line.cents) continue;
        final days = gap(line, t);
        if (days < -before || days > after) continue;
        if (best == null || days.abs() < gap(line, best).abs()) best = t;
      }
      if (best != null) claim(line, best);
    }
  }

  // 3. One payment for two patients.
  for (final line in all) {
    if (line.kind != VivaKind.sale || matches.containsKey(line.reference)) {
      continue;
    }
    final near = [
      for (final t in inAccount)
        if (free(t) &&
            t.netCents > 0 &&
            gap(line, t) >= -4 &&
            gap(line, t) <= 1)
          t,
    ];
    pair:
    for (var i = 0; i < near.length; i++) {
      for (var j = i + 1; j < near.length; j++) {
        if (near[i].netCents + near[j].netCents != line.cents) continue;
        claim(line, near[i], keep: false);
        used.add(near[j].id);
        break pair;
      }
    }
  }

  // 4. A purchase entered with another amount (dollars taken as euros): the
  // same merchant, near the same day.
  for (final line in all) {
    if (line.kind != VivaKind.purchase ||
        line.cents >= 0 ||
        matches.containsKey(line.reference)) {
      continue;
    }
    final merchant = bankMerchantKey(line.merchant);
    bool sameMerchant(Transaction t) {
      final payee = _key(t.payee);
      return payee.length >= 4 &&
          (merchant.contains(payee) ||
              payee.contains(merchant) ||
              aliases[merchant] == t.payee);
    }

    final limit = [200, line.cents.abs() ~/ 6].reduce((a, b) => a > b ? a : b);
    for (final t in inAccount) {
      if (!free(t) ||
          t.transferLinkId != null ||
          t.outflowCents == 0 ||
          (t.netCents - line.cents).abs() > limit ||
          gap(line, t).abs() > 5 ||
          !sameMerchant(t)) {
        continue;
      }
      claim(line, t, keep: false);
      updates.add(
        t.copyWith(outflowCents: -line.cents, bankRef: line.reference),
      );
      notes.add(
        '${t.payee} ${_date(t.date)}: ${_euros(t.outflowCents)} → '
        '${_euros(-line.cents)}'
        '${t.cleared.toLowerCase() == 'reconciled' ? ' (reconciled)' : ''}',
      );
      break;
    }
  }

  // Card purchases go through the bank import's logic, which knows the
  // payees and categories: the matched rows carry the line's reference there.
  final refs = {for (final entry in matches.entries) entry.value.id: entry.key};
  final purchases = BankStatement(
    lines: [
      for (final line in all)
        if (line.kind == VivaKind.purchase && line.cents < 0)
          BankLine(
            transactionDate: line.date,
            valueDate: line.booked,
            description: line.merchant,
            reference: line.reference,
            cents: -line.cents,
          ),
    ],
  );
  final base = planBankImport(
    statement: purchases,
    account: account,
    existing: [
      for (final t in existing)
        refs.containsKey(t.id) ? t.copyWith(bankRef: refs[t.id]) : t,
    ],
    aliases: aliases,
  );

  final planned = <PlannedBankLine>[...base.lines];

  Transaction? latest(bool Function(Transaction) test) {
    Transaction? found;
    for (final t in inAccount) {
      if (test(t) && (found == null || t.date.isAfter(found.date))) found = t;
    }
    return found;
  }

  for (final line in all) {
    if (line.kind != VivaKind.sale &&
        !(line.kind == VivaKind.purchase && line.cents >= 0)) {
      continue;
    }
    final bankLine = BankLine(
      transactionDate: line.date,
      valueDate: line.booked,
      description: line.description,
      reference: line.reference,
      cents: -line.cents,
    );
    final match = matches[line.reference];
    if (match != null) {
      planned.add(
        PlannedBankLine(
          line: bankLine,
          rows: const [],
          matched: match,
          matchedBy: 'reference',
        ),
      );
      continue;
    }
    final sale = line.kind == VivaKind.sale;
    planned.add(
      PlannedBankLine(
        line: bankLine,
        optional: sale,
        note: sale
            ? 'Οι πληρωμές ασθενών έρχονται από το KYZ_Patients: επιλέξτε '
                  'τη μόνο αν λείπει από εκεί.'
            : null,
        rows: [
          Transaction(
            account: account,
            flag: 'Red',
            date: line.date,
            payee: sale ? 'Ασθενείς' : line.description,
            category: sale ? 'Ready to Assign' : '',
            categoryGroup: sale ? 'Inflow' : '',
            memo: sale ? 'Viva: πληρωμή κάρτας' : '',
            outflowCents: line.cents < 0 ? -line.cents : 0,
            inflowCents: line.cents > 0 ? line.cents : 0,
            cleared: 'Uncleared',
            bankRef: line.reference,
          ),
        ],
      ),
    );
  }

  // Cashback, and fees and charges: one row a month each, as large as the
  // statement's lines of the month. It takes the place of the entries made
  // one by one (or in a lump) in that month.
  Map<String, List<VivaLine>> byMonth(VivaKind kind) {
    final months = <String, List<VivaLine>>{};
    for (final line in all) {
      if (line.kind != kind) continue;
      final month = _dayKey(line.booked).substring(0, 6);
      months.putIfAbsent(month, () => []).add(line);
    }
    return months;
  }

  final statementEnd = all.fold<DateTime?>(
    null,
    (end, line) => end == null || line.booked.isAfter(end) ? line.booked : end,
  );
  List<Transaction> byHand(String month, bool Function(Transaction) test) => [
    for (final t in inAccount)
      if (test(t) &&
          (t.bankRef == null || t.bankRef!.startsWith('viva:')) &&
          t.splitId == null &&
          t.transferLinkId == null &&
          _dayKey(t.date).startsWith(month) &&
          !t.date.isAfter(statementEnd!))
        t,
  ];
  bool isCashback(Transaction t) =>
      t.memo.startsWith('Viva Cashback') && t.inflowCents > 0;
  bool isFee(Transaction t) => t.category == _feeCategory && t.outflowCents > 0;

  final statementFees = byMonth(VivaKind.fee);

  void monthly({
    required VivaKind kind,
    required String prefix,
    required String name,
    required String label,
    required bool Function(Transaction) test,
    required String fallbackCategory,
    required String fallbackGroup,
  }) {
    final earlier = latest((t) => test(t) && t.category.isNotEmpty);
    for (final MapEntry(key: month, value: lines) in byMonth(kind).entries) {
      final total = lines.fold<int>(0, (sum, line) => sum + line.cents);
      final date = lines
          .map((line) => line.booked)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      final reference = '$prefix:$month';
      final bankLine = BankLine(
        transactionDate: date,
        valueDate: date,
        description: name,
        reference: reference,
        cents: -total,
      );
      final row = byRef[reference];
      if (row != null) {
        // A later export of the same month has more lines.
        if (row.netCents.abs() < total.abs()) {
          updates.add(
            row.copyWith(
              date: date,
              outflowCents: total < 0 ? -total : 0,
              inflowCents: total > 0 ? total : 0,
            ),
          );
          notes.add(
            '$label ${_month(month)}: ${_euros(row.netCents.abs())} → '
            '${_euros(total.abs())}',
          );
        }
        planned.add(
          PlannedBankLine(
            line: bankLine,
            rows: const [],
            matched: row,
            matchedBy: 'reference',
          ),
        );
        continue;
      }
      final replaced = byHand(month, test);
      // The new row is as settled as the entries it stands for.
      final reconciled =
          replaced.isNotEmpty &&
          replaced.every((t) => t.cleared.toLowerCase() == 'reconciled');
      Transaction entry(String of, int cents, DateTime on, String ref) =>
          Transaction(
            account: account,
            flag: 'Red',
            date: on,
            payee: earlier?.payee ?? 'Viva Payments',
            category: earlier?.category ?? fallbackCategory,
            categoryGroup: earlier?.categoryGroup ?? fallbackGroup,
            memo: kind == VivaKind.cashback
                ? 'Viva Cashback ${_month(of)}'
                : 'Κρατήσεις ${_month(of)}',
            outflowCents: cents < 0 ? -cents : 0,
            inflowCents: cents > 0 ? cents : 0,
            cleared: reconciled ? 'Reconciled' : 'Uncleared',
            bankRef: ref,
          );
      final notesHere = [
        if (replaced.isNotEmpty)
          'Αντικαθιστά ${replaced.length == 1 ? 'τη δική σας εγγραφή' : '${replaced.length} δικές σας εγγραφές'}: '
              '${replaced.map((t) => '${_date(t.date)} ${_euros(t.netCents.abs())}').join(', ')}',
      ];
      // A lump entered by hand may also hold the month before, which the
      // chosen files do not cover: that part stays, as its own row.
      final extra = <Transaction>[];
      if (kind == VivaKind.fee && replaced.isNotEmpty) {
        final last = replaced
            .map((t) => t.date)
            .reduce((a, b) => a.isAfter(b) ? a : b);
        final covered = lines
            .where((line) => !line.booked.isAfter(last))
            .fold<int>(0, (sum, line) => sum - line.cents);
        final rest =
            replaced.fold<int>(0, (sum, t) => sum + t.outflowCents) - covered;
        final end = DateTime(
          int.parse(month.substring(0, 4)),
          int.parse(month.substring(4)),
          0,
        );
        final before = _dayKey(end).substring(0, 6);
        if (rest > 0 &&
            !statementFees.containsKey(before) &&
            byRef['$prefix:$before'] == null) {
          extra.add(entry(before, -rest, end, '$prefix:$before'));
          notesHere.add(
            'Το υπόλοιπο ${_euros(rest)} γράφεται ως Κρατήσεις '
            '${_month(before)}.',
          );
        }
      }
      final made = entry(month, total, date, reference);
      planned.add(
        PlannedBankLine(
          line: bankLine,
          rows: [made],
          parts: total < 0
              ? [
                  BankPart(
                    payee: made.payee,
                    category: made.category,
                    categoryGroup: made.categoryGroup,
                    memo: made.memo,
                    cents: -total,
                  ),
                ]
              : const [],
          replaces: replaced,
          extra: extra,
          note: notesHere.isEmpty ? null : notesHere.join(' '),
        ),
      );
    }
  }

  monthly(
    kind: VivaKind.cashback,
    prefix: 'viva-cashback',
    name: 'Viva Cashback',
    label: 'Cashback',
    test: isCashback,
    fallbackCategory: 'Ready to Assign',
    fallbackGroup: 'Inflow',
  );
  monthly(
    kind: VivaKind.fee,
    prefix: 'viva-fees',
    name: _feeName,
    label: 'Προμήθειες',
    test: isFee,
    fallbackCategory: _feeCategory,
    fallbackGroup: 'Τράπεζες & Εφορία',
  );

  planned.sort((a, b) => a.line.date.compareTo(b.line.date));

  // What the statement confirms is locked.
  final confirmed = {
    ...used,
    for (final line in planned)
      if (line.matched != null) line.matched!.id,
  };
  final replacedIds = {
    for (final line in planned)
      for (final t in line.replaces) t.id,
  };
  Transaction locked(Transaction t) => t.copyWith(cleared: 'Reconciled');
  final changed = [for (final t in updates) locked(t)];
  final updated = {for (final t in updates) t.id};
  final marked = [
    for (final t in inAccount)
      if (confirmed.contains(t.id) &&
          !updated.contains(t.id) &&
          !replacedIds.contains(t.id) &&
          (stamp.containsKey(t.id) || t.cleared.toLowerCase() != 'reconciled'))
        locked(t.copyWith(bankRef: stamp[t.id])),
  ];
  final first = all.isEmpty ? null : all.first.date;
  final unmatched = [
    for (final t in inAccount)
      if (first != null &&
          !confirmed.contains(t.id) &&
          !replacedIds.contains(t.id) &&
          t.netCents != 0 &&
          !t.date.isBefore(first) &&
          !t.date.isAfter(statementEnd!))
        '${_date(t.date)} ${t.payee} ${t.netCents < 0 ? '-' : ''}'
            '${_euros(t.netCents.abs())}',
  ];
  return BankImportPlan(
    planned,
    base.suggest,
    base.referencePayees,
    installmentUpdates: changed,
    references: marked,
    notes: notes,
    settles: true,
    unmatched: unmatched,
  );
}

String _month(String key) => '${key.substring(4)}/${key.substring(0, 4)}';

String _date(DateTime date) => '${date.day}/${date.month}/${date.year}';

String _euros(int cents) =>
    '${(cents / 100).toStringAsFixed(2).replaceAll('.', ',')} €';
