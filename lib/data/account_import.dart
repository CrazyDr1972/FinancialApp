import 'dart:math' as math;

import '../models/account_type.dart';
import '../models/installments.dart';
import '../models/money.dart';
import '../models/reconciliation.dart';
import '../models/transaction.dart';
import '../models/transfer_pairs.dart';
import 'bank_import.dart';

/// A bank account's statement of Piraeus Bank ("Κινήσεις Λογαριασμών").
class AccountStatement {
  const AccountStatement({
    required this.statement,
    required this.types,
    required this.texts,
    required this.closingCents,
    required this.key,
    required this.business,
  });

  /// The lines, newest first as in the file. The description is the other
  /// side's name (merchant, sender, receiver).
  final BankStatement statement;

  /// The bank's kind of movement and its whole comment, by line reference.
  final Map<String, String> types;
  final Map<String, String> texts;

  /// The balance after the newest line.
  final int closingCents;

  /// Identifies the account (the end of its IBAN).
  final String key;
  final bool business;
}

bool isPiraeusAccountStatement(String text) =>
    text.contains('Κινήσεις Λογαριασμών');

int? _amount(String text) {
  final match = RegExp(
    r'^(-?)\s*([\d.]+),(\d{2})\s*(?:EUR)?$',
  ).firstMatch(text.trim());
  if (match == null) return null;
  final cents =
      int.parse(match.group(2)!.replaceAll('.', '')) * 100 +
      int.parse(match.group(3)!);
  return match.group(1) == '-' ? -cents : cents;
}

/// The other side's name in a line of the kind [type].
String _nameOf(String type, String comment) {
  var text = comment;
  final card = RegExp(r'\s+[\d.]+,\d{2}\s+EUR\b').firstMatch(text);
  if (card != null) text = text.substring(0, card.start);
  text = text
      .replaceFirst(RegExp(r'^\s*(B/O|ΥΠΕΡ)\s+'), '')
      .split(' / ')
      .first
      .replaceAll(RegExp(r'\b[A-Z]{3,}\d{5,}\b'), ' ')
      .replaceAll(RegExp(r'\s*\b\d{6,}.*$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text.isEmpty ? type : text;
}

/// Reads the export (tab separated: category, kind, date, comment, amount,
/// balance after it). Other lines are skipped.
AccountStatement parsePiraeusAccountStatement(String text) {
  final iban = RegExp(r'GR\d{2}[\d ]{15,}').firstMatch(text)?.group(0) ?? '';
  final digits = iban.replaceAll(' ', '');
  final key = digits.length >= 4 ? digits.substring(digits.length - 4) : '';
  final lines = <BankLine>[];
  final types = <String, String>{};
  final texts = <String, String>{};
  int? closing;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final cells = raw.split('\t');
    if (cells.length < 6) continue;
    final day = RegExp(
      r'^(\d{2})/(\d{2})/(\d{4})$',
    ).firstMatch(cells[2].trim());
    final amount = _amount(cells[4]);
    final balance = _amount(cells[5]);
    if (day == null || amount == null || balance == null) continue;
    final date = DateTime(
      int.parse(day.group(3)!),
      int.parse(day.group(2)!),
      int.parse(day.group(1)!),
    );
    final type = cells[1].replaceAll(RegExp(r'\s+'), ' ').trim();
    final comment = cells[3].replaceAll(RegExp(r'\s+'), ' ').trim();
    final stem =
        'acct:$key:${date.year}${date.month.toString().padLeft(2, '0')}'
        '${date.day.toString().padLeft(2, '0')}:$amount:$balance';
    // A transfer tried again the same day leaves the same balance.
    var reference = stem;
    for (var n = 2; types.containsKey(reference); n++) {
      reference = '$stem:$n';
    }
    closing ??= balance;
    types[reference] = type;
    texts[reference] = comment;
    lines.add(
      BankLine(
        transactionDate: date,
        valueDate: date,
        description: _nameOf(type, comment),
        reference: reference,
        // Written from the account's side: money out is negative.
        cents: -amount,
      ),
    );
  }
  return AccountStatement(
    statement: BankStatement(lines: lines, debit: true),
    types: types,
    texts: texts,
    closingCents: closing ?? 0,
    key: key,
    business: text.contains('ΕΜΠΟΡΙΚ'),
  );
}

/// A change the statement asks of rows that are there.
class AccountFix {
  const AccountFix({required this.id, required this.text, required this.rows});

  final String id;
  final String text;

  /// The rows as they become.
  final List<Transaction> rows;
}

/// An entry of the statement's period that the bank does not have.
class AccountAbsent {
  const AccountAbsent({
    required this.id,
    required this.text,
    required this.rows,
  });

  final String id;
  final String text;

  /// What goes if the user removes it (with the other side of a transfer).
  final List<Transaction> rows;
}

/// How the account's balance compares with the bank's.
class AccountCheck {
  const AccountCheck({
    required this.account,
    required this.bankCents,
    required this.start,
    required this.end,
    required this.pending,
    required this.fixes,
    required this.absent,
    required this.dropped,
  });

  final String account;
  final int bankCents;
  final DateTime start;
  final DateTime end;

  /// Ids of rows the bank may not have booked yet.
  final Set<String> pending;
  final List<AccountFix> fixes;
  final List<AccountAbsent> absent;

  /// Lines left out because another line cancels them.
  final int dropped;

  /// The balance adjustment that makes [rows] (the register as it would be
  /// after the import) agree with the bank: the rows to add, change and
  /// remove, and the adjustment before and after.
  ({
    List<Transaction> add,
    List<Transaction> change,
    List<Transaction> remove,
    int before,
    int after,
  })
  adjust(List<Transaction> rows, {required DateTime today}) {
    final mine = [
      for (final t in rows)
        if (t.account == account) t,
    ];
    final last = DateTime(end.year, end.month, end.day, 23, 59);
    var total = 0;
    for (final t in mine) {
      if (!t.date.isAfter(last) && !pending.contains(t.id)) total += t.netCents;
    }
    final old = [
      for (final t in mine)
        if (t.payee == reconcileAdjustmentPayee &&
            !t.date.isBefore(start) &&
            !t.date.isAfter(last))
          t,
    ]..sort((a, b) => b.date.compareTo(a.date));
    final before = old.fold<int>(0, (sum, t) => sum + t.netCents);
    final after = before + bankCents - total;
    Transaction amounted(Transaction t) => t.copyWith(
      outflowCents: after < 0 ? -after : 0,
      inflowCents: after > 0 ? after : 0,
    );
    final add = <Transaction>[];
    final change = <Transaction>[];
    final remove = <Transaction>[];
    if (after != before) {
      if (old.isEmpty) {
        final date = end.isAfter(today) ? today : end;
        add.add(
          amounted(
            Transaction(
              account: account,
              flag: '',
              date: DateTime(date.year, date.month, date.day),
              payee: reconcileAdjustmentPayee,
              category: 'Ready to Assign',
              categoryGroup: 'Inflow',
              memo: '',
              outflowCents: 0,
              inflowCents: 0,
              cleared: 'Reconciled',
            ),
          ),
        );
      } else {
        if (after == 0) {
          remove.addAll(old);
        } else {
          change.add(amounted(old.first));
          remove.addAll(old.skip(1));
        }
      }
    }
    return (
      add: add,
      change: change,
      remove: remove,
      before: before,
      after: after,
    );
  }
}

String _key(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

String _money(int cents) =>
    '${fromCents(cents).toStringAsFixed(2).replaceAll('.', ',')} €';

String _day(DateTime date) => '${date.day}/${date.month}';

/// Matches the lines of [file] with the rows of [account] and says what is
/// missing, what differs and what the bank does not have.
BankImportPlan planAccountImport({
  required AccountStatement file,
  required String account,
  required List<Transaction> existing,
  Map<String, String> aliases = const {},
}) {
  final lines = file.statement.lines;
  final start = lines
      .map((l) => l.date)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  final end = lines.map((l) => l.date).reduce((a, b) => a.isAfter(b) ? a : b);

  // Rows as the bank sees them: a split is one payment.
  String unitOf(Transaction t) => t.splitId ?? t.id;
  final units = <String, List<Transaction>>{};
  final others = <String, List<Transaction>>{};
  for (final t in existing) {
    (t.account == account ? units : others)
        .putIfAbsent(unitOf(t), () => [])
        .add(t);
  }
  int netOf(List<Transaction> parts) =>
      parts.fold<int>(0, (sum, t) => sum + t.netCents);
  bool isAdjustment(List<Transaction> parts) =>
      parts.first.payee == reconcileAdjustmentPayee;

  /// How long the entry is before the bank's date (negative: after it). The
  /// bank books a purchase days later.
  int lag(List<Transaction> parts, BankLine line) {
    final date = parts.first.date;
    return line.date
            .difference(DateTime(date.year, date.month, date.day))
            .inHours
            .abs()
            .toInt() ~/
        24 *
        (date.isAfter(line.date) ? -1 : 1);
  }

  bool near(List<Transaction> parts, BankLine line) {
    final days = lag(parts, line);
    return days <= 12 && days >= -4;
  }

  final used = <String>{};
  final matches = <String, List<List<Transaction>>>{};
  bool open(String unit) => !used.contains(unit);
  void take(BankLine line, List<List<Transaction>> found) {
    matches[line.reference] = found;
    used.addAll([for (final parts in found) unitOf(parts.first)]);
  }

  // Lines that another line cancels are both left out.
  final dropped = <String>{};
  void cancel(
    bool Function(String type) isBack, [
    bool Function(String type)? isFirst,
  ]) {
    for (final back in lines) {
      if (matches.containsKey(back.reference) ||
          dropped.contains(back.reference) ||
          !isBack(file.types[back.reference]!)) {
        continue;
      }
      for (final line in lines) {
        final gap = back.date.difference(line.date).inDays;
        if (line.cents == -back.cents &&
            gap >= 0 &&
            gap <= 3 &&
            (isFirst?.call(file.types[line.reference]!) ?? true) &&
            !matches.containsKey(line.reference) &&
            !dropped.contains(line.reference)) {
          dropped.addAll([line.reference, back.reference]);
          break;
        }
      }
    }
  }

  // A returned transfer and its fee: before matching, so that they do not
  // take the entries of others with the same amount.
  cancel(
    (type) =>
        type.startsWith('ΑΝΤΙΛΟΓΙΣΜΟΣ') || type.startsWith('ΕΠΙΣΤΡΟΦΗ ΕΜΒΑΣΜ'),
    (type) =>
        type.startsWith('ΕΞΕΡΧΟΜΕΝΟ') || type.startsWith('ΠΡΟΜΗΘΕΙΑ ΕΜΒΑΣΜ'),
  );

  // Imported from this file before.
  for (final line in lines) {
    for (final entry in units.entries) {
      if (open(entry.key) &&
          !dropped.contains(line.reference) &&
          entry.value.any((t) => t.bankRef == line.reference)) {
        take(line, [entry.value]);
        break;
      }
    }
  }

  // Same amount, the closest dates first.
  for (final window in const [0, 2, 6, 12]) {
    final pairs = <(int, BankLine, String)>[];
    for (final line in lines) {
      if (matches.containsKey(line.reference) ||
          dropped.contains(line.reference)) {
        continue;
      }
      for (final entry in units.entries) {
        if (!open(entry.key) ||
            isAdjustment(entry.value) ||
            netOf(entry.value) != -line.cents ||
            !near(entry.value, line) ||
            lag(entry.value, line).abs() > window) {
          continue;
        }
        pairs.add((lag(entry.value, line).abs(), line, entry.key));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, line, unit) in pairs) {
      if (!matches.containsKey(line.reference) && open(unit)) {
        take(line, [units[unit]!]);
      }
    }
  }

  // Two entries paid as one.
  for (final line in lines) {
    if (matches.containsKey(line.reference) ||
        dropped.contains(line.reference)) {
      continue;
    }
    final found = [
      for (final entry in units.entries)
        if (open(entry.key) &&
            !isAdjustment(entry.value) &&
            near(entry.value, line) &&
            netOf(entry.value).sign == -line.cents.sign)
          entry.value,
    ];
    search:
    for (var i = 0; i < found.length; i++) {
      for (var j = i + 1; j < found.length; j++) {
        if (netOf(found[i]) + netOf(found[j]) == -line.cents) {
          take(line, [found[i], found[j]]);
          break search;
        }
      }
    }
  }

  // A refunded card purchase that is not entered either way.
  cancel((type) => type.startsWith('ΑΝΤΙΛ'));

  final fixes = <AccountFix>[];
  final fixed = <String>{};

  /// Whether the line's text names the entry's payee.
  bool names(List<Transaction> parts, BankLine line) {
    final payee = _key(parts.first.payee);
    return payee.length >= 4 &&
        _key(file.texts[line.reference]!).contains(payee);
  }

  bool plain(List<Transaction> parts) =>
      parts.length == 1 && transferTargetOf(parts.first.payee) == null;

  // A debit card's file has the amount authorised, often more than the one
  // debited: such an entry takes the bank's amount, whatever the difference.
  bool fromCard(Transaction t) =>
      t.bankRef != null &&
      !t.bankRef!.startsWith('acct:') &&
      !t.bankRef!.startsWith('viva') &&
      !t.bankRef!.startsWith('kyz');

  /// The merchant of the entry is the line's: by name, by what the user chose
  /// for it, or by how its other lines were entered.
  bool sameMerchant(List<Transaction> parts, BankLine line) {
    final key = bankMerchantKey(line.description);
    final payees = {
      for (final t in parts)
        if (transferTargetOf(t.payee) == null) t.payee,
    };
    return payees.any((payee) {
      final name = _key(payee);
      return (name.length >= 4 &&
              _key(file.texts[line.reference]!).contains(name)) ||
          aliases[key] == payee ||
          lines.any(
            (l) =>
                bankMerchantKey(l.description) == key &&
                (matches[l.reference]?.any((p) => p.first.payee == payee) ??
                    false),
          );
    });
  }

  final authorised = <(int, BankLine, String)>[];
  for (final line in lines) {
    if (matches.containsKey(line.reference) ||
        dropped.contains(line.reference) ||
        line.cents <= 0 ||
        !file.types[line.reference]!.startsWith('ΑΓΟΡΑ')) {
      continue;
    }
    for (final entry in units.entries) {
      final parts = entry.value;
      final off = (netOf(parts) + line.cents).abs();
      if (open(entry.key) &&
          parts.any(fromCard) &&
          netOf(parts) < 0 &&
          near(parts, line) &&
          off <= math.max(500, line.cents * 3 ~/ 10) &&
          sameMerchant(parts, line)) {
        authorised.add((off + lag(parts, line).abs() * 50, line, entry.key));
      }
    }
  }
  authorised.sort((a, b) => a.$1.compareTo(b.$1));
  for (final (_, line, unit) in authorised) {
    if (fixed.contains(line.reference) || !open(unit)) continue;
    final parts = units[unit]!;
    final rows = [
      for (final t in withTotalCents(parts, line.cents))
        t.copyWith(cleared: 'Reconciled'),
    ];
    // The other side of a part that is a transfer follows it.
    for (final row in [...rows]) {
      final link = row.transferLinkId;
      if (link == null) continue;
      for (final t in existing) {
        if (t.transferLinkId == link && t.id != row.id) {
          rows.add(
            t.copyWith(
              outflowCents: row.inflowCents,
              inflowCents: row.outflowCents,
            ),
          );
        }
      }
    }
    used.add(unit);
    fixed.add(line.reference);
    final shop = parts
        .firstWhere(
          (t) => transferTargetOf(t.payee) == null,
          orElse: () => parts.first,
        )
        .payee;
    fixes.add(
      AccountFix(
        id: parts.first.id,
        text:
            '«$shop» ${_day(parts.first.date)}: ποσό '
            '${_money(netOf(parts))} → ${_money(-line.cents)} '
            '(η κάρτα είχε το δεσμευμένο)',
        rows: rows,
      ),
    );
  }

  for (final line in lines) {
    if (matches.containsKey(line.reference) ||
        dropped.contains(line.reference) ||
        fixed.contains(line.reference)) {
      continue;
    }
    // The same payee with a slightly different amount.
    for (final entry in units.entries) {
      final parts = entry.value;
      if (!open(entry.key) ||
          !plain(parts) ||
          !near(parts, line) ||
          !names(parts, line) ||
          netOf(parts).sign != -line.cents.sign ||
          (netOf(parts) + line.cents).abs() >
              math.max(100, line.cents.abs() ~/ 10)) {
        continue;
      }
      final row = parts.single;
      used.add(entry.key);
      fixed.add(line.reference);
      fixes.add(
        AccountFix(
          id: row.id,
          text:
              '«${row.payee}» ${_day(row.date)}: ποσό '
              '${_money(netOf(parts))} → ${_money(-line.cents)}',
          rows: [
            row.copyWith(
              outflowCents: line.cents > 0 ? line.cents : 0,
              inflowCents: line.cents < 0 ? -line.cents : 0,
              cleared: 'Reconciled',
              bankRef: row.bankRef ?? line.reference,
            ),
          ],
        ),
      );
      break;
    }
    if (fixed.contains(line.reference)) continue;
    // Entered on another account.
    for (final entry in others.entries) {
      final parts = entry.value;
      if (!plain(parts) ||
          classifyAccount(parts.first.account) == AccountType.creditCard ||
          netOf(parts) != -line.cents ||
          lag(parts, line).abs() > 2 ||
          !names(parts, line)) {
        continue;
      }
      final row = parts.single;
      fixed.add(line.reference);
      fixes.add(
        AccountFix(
          id: row.id,
          text:
              '«${row.payee}» ${_money(netOf(parts))} ${_day(row.date)}: '
              'από «${row.account}» στον «$account»',
          rows: [
            row.copyWith(
              account: account,
              cleared: 'Reconciled',
              bankRef: line.reference,
            ),
          ],
        ),
      );
      break;
    }
  }

  // Someone paid back for a purchase was entered under the shop: money that
  // comes in is not from a payee the user mostly pays.
  final spending = <String, int>{};
  for (final t in existing) {
    if (transferTargetOf(t.payee) != null || t.netCents == 0) continue;
    spending[t.payee] = (spending[t.payee] ?? 0) - t.netCents.sign;
  }
  bool isShop(String payee) => (spending[payee] ?? 0) > 0;

  // Payees: what the matched lines were entered as.
  final learned = <String, String>{};
  for (final line in lines) {
    final found = matches[line.reference];
    if (found == null || found.length != 1) continue;
    final payee = found.single.first.payee;
    if (payee.isNotEmpty && !(line.cents < 0 && isShop(payee))) {
      learned.putIfAbsent(bankMerchantKey(line.description), () => payee);
    }
  }
  final payees = <String>{
    for (final t in existing)
      if (t.payee.isNotEmpty && transferTargetOf(t.payee) == null) t.payee,
  };
  final accounts = {for (final t in existing) t.account};

  String? otherAccount(bool Function(String name) test) =>
      accounts.where((a) => a != account && test(a.toLowerCase())).firstOrNull;

  String payeeFor(BankLine line) {
    final key = bankMerchantKey(line.description);
    final type = file.types[line.reference]!;
    final transfer = type.startsWith('ΕΙΣΕΡΧΟΜΕΝΟ') || type.contains('ΤΡΙΤΟΥ');
    final known = aliases[key] ?? learned[key];
    if (known != null && !(line.cents < 0 && transfer && isShop(known))) {
      return known;
    }
    // Who it was, for the user to choose: a shop's refund to this name is
    // not the rule.
    if (line.cents < 0 &&
        transfer &&
        lines.any(
          (l) =>
              bankMerchantKey(l.description) == key &&
              (matches[l.reference]?.any((p) => isShop(p.first.payee)) ??
                  false),
        )) {
      return line.description;
    }
    if (type.startsWith('ΠΛΗΡΩΜΗ ΠΙΣΤΩΤΙΚΗΣ')) {
      final card = otherAccount(
        (name) => name.contains('visa') && name.contains('πειραι'),
      );
      if (card != null) return 'Transfer : $card';
    }
    if (type.startsWith('ΜΕΤΑΦΟΡΑ') && !type.contains('ΤΡΙΤΟΥ')) {
      final other = otherAccount(
        (name) =>
            name.contains('πειραι') &&
            !name.contains('visa') &&
            name.contains('business') != file.business,
      );
      if (other != null) return 'Transfer : $other';
    }
    if (type.startsWith('ΠΡΟΜΗΘΕΙΑ') && payees.contains('Πειραιώς')) {
      return 'Πειραιώς';
    }
    if (line.cents < 0 &&
        (type.startsWith('ΕΙΣΕΡΧΟΜΕΝΟ') || type.contains('ΤΡΙΤΟΥ')) &&
        payees.contains('Ασθενείς')) {
      return 'Ασθενείς';
    }
    final name = _key(line.description);
    String? best;
    for (final payee in payees) {
      final other = _key(payee);
      if (other.length >= 4 &&
          name.startsWith(other) &&
          (best == null || other.length > _key(best).length)) {
        best = payee;
      }
    }
    return best ?? line.description;
  }

  Transaction? latestOf(String payee) {
    Transaction? latest;
    for (final t in existing) {
      if (t.payee != payee || t.category.isEmpty || t.splitId != null) continue;
      if (latest == null ||
          (t.account == account && latest.account != account) ||
          ((t.account == account) == (latest.account == account) &&
              t.date.isAfter(latest.date))) {
        latest = t;
      }
    }
    return latest;
  }

  List<BankPart> suggest(BankLine line, String payee) {
    final last = transferTargetOf(payee) == null ? latestOf(payee) : null;
    final incoming =
        line.cents < 0 &&
        _key(file.types[line.reference]!).contains(_key('ΕΙΣΕΡΧΟΜΕΝΟ'));
    return [
      BankPart(
        payee: payee,
        category: last?.category ?? '',
        categoryGroup: last?.categoryGroup ?? '',
        // Who paid, or was paid.
        memo: incoming || _key(payee) == _key('Ασθενείς')
            ? line.description
            : '',
        cents: line.cents,
      ),
    ];
  }

  final planned = <PlannedBankLine>[];
  for (final line in lines) {
    final found = matches[line.reference];
    if (found != null) {
      planned.add(
        PlannedBankLine(
          line: line,
          rows: const [],
          matched: found.first.first,
          matchedBy: 'amount',
        ),
      );
      continue;
    }
    if (dropped.contains(line.reference) || fixed.contains(line.reference)) {
      continue;
    }
    final parts = suggest(line, payeeFor(line));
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
  }

  // What the bank confirms is locked.
  final locked = <Transaction>[
    for (final line in lines)
      for (final parts in matches[line.reference] ?? <List<Transaction>>[])
        for (final t in parts)
          t.copyWith(
            cleared: 'Reconciled',
            bankRef: t.bankRef ?? line.reference,
          ),
  ];

  // Uncleared entries of the last days may not be booked yet.
  final pending = <String>{};
  final absent = <AccountAbsent>[];
  final recent = end.subtract(const Duration(days: 10));
  final last = DateTime(end.year, end.month, end.day, 23, 59);
  for (final entry in units.entries) {
    final parts = entry.value;
    final date = parts.first.date;
    if (used.contains(entry.key) ||
        isAdjustment(parts) ||
        netOf(parts) == 0 ||
        date.isBefore(start) ||
        date.isAfter(last)) {
      continue;
    }
    if (parts.every((t) => t.cleared == 'Uncleared') &&
        !date.isBefore(recent)) {
      pending.addAll([for (final t in parts) t.id]);
      continue;
    }
    final links = {for (final t in parts) ?t.transferLinkId};
    absent.add(
      AccountAbsent(
        id: entry.key,
        text: '${_day(date)} «${parts.first.payee}» ${_money(netOf(parts))}',
        rows: [
          ...parts,
          for (final t in existing)
            if (t.account != account && links.contains(t.transferLinkId)) t,
        ],
      ),
    );
  }
  absent.sort((a, b) => a.rows.first.date.compareTo(b.rows.first.date));

  return BankImportPlan(
    planned,
    suggest,
    const {},
    references: locked,
    settles: true,
    check: AccountCheck(
      account: account,
      bankCents: file.closingCents,
      start: start,
      end: end,
      pending: pending,
      fixes: fixes,
      absent: absent,
      dropped: dropped.length,
    ),
  );
}
