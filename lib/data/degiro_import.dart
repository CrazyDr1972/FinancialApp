/// Degiro's `Transactions.csv` (Activity → Transactions → Export) and
/// `Account.csv` (Activity → Account statement → Export). The column names and
/// descriptions follow the account's language (Greek or English here), so
/// columns are read by position.
library;

import '../models/ids.dart';
import '../models/portfolio.dart';

typedef DegiroImport = ({List<Trade> trades, List<Security> securities});

const _columns = 17;

List<String> _fields(String line) {
  final fields = <String>[];
  final field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (quoted && i + 1 < line.length && line[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (c == ',' && !quoted) {
      fields.add(field.toString());
      field.clear();
    } else {
      field.write(c);
    }
  }
  fields.add(field.toString());
  return fields;
}

double? _number(String text) {
  var value = text.trim();
  if (value.contains(',')) {
    value = value.replaceAll('.', '').replaceAll(',', '.');
  }
  return double.tryParse(value);
}

const _accountColumns = 12;

/// Whether [text] is the account statement rather than the transactions.
bool isDegiroAccount(String text) {
  final first = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n')).first;
  return _fields(first).length == _accountColumns;
}

/// What a description of the statement is, or null for what the trades
/// already hold or what only moves money around.
CashKind? _kindOf(String description) {
  final text = description.toLowerCase();
  bool has(List<String> words) => words.any(text.contains);
  // Exchanges of currency and of money market units.
  if (has(['συναλλ', 'ξένο νόμισμα', 'fx ', 'αμοιβαίου', 'money market'])) {
    return null;
  }
  if (has(['φόρο', 'φόρου', 'dividend tax', 'withholding'])) {
    return CashKind.tax;
  }
  if (has([
    'μέρισμα',
    'dividend',
    'interest income distribution',
    'κεφαλαιακά κέρδη',
    'capital gain',
    'capital return',
    'return of capital',
    'κόστος μετοχής',
  ])) {
    return CashKind.dividend;
  }
  if (has(['connection fee', 'τέλη σύνδεσης', 'flatex interest'])) {
    return CashKind.fee;
  }
  if (has(['deposit', 'κατάθεση', 'withdrawal']) || text.trim() == 'ανάληψη') {
    return CashKind.deposit;
  }
  return null;
}

/// The deposits, distributions, taxes and account fees of an `Account.csv`,
/// in euros, and its latest cash balance.
List<CashEntry> parseDegiroAccount(String text) {
  final lines = text
      .replaceFirst('\uFEFF', '')
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .toList();
  if (lines.isEmpty || !isDegiroAccount(lines.first)) {
    throw const FormatException('Not a Degiro Account.csv');
  }
  final rows = [for (final line in lines.skip(1)) _fields(line)];
  DateTime dateOf(List<String> row) {
    final match = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(row[0]);
    if (match == null || row.length != _accountColumns) {
      throw FormatException('Unexpected row', row.join(','));
    }
    return DateTime(
      int.parse(match.group(3)!),
      int.parse(match.group(2)!),
      int.parse(match.group(1)!),
    );
  }

  // Oldest first; the file is newest first.
  final ordered = rows.reversed.toList();
  // Foreign money is exchanged soon after it arrives: the next rate of its
  // currency is the one it got (else the last one known).
  final rates = List<double?>.filled(ordered.length, null);
  final next = <String, double>{};
  for (var i = ordered.length - 1; i >= 0; i--) {
    final row = ordered[i];
    final rate = _number(row[6]);
    if (rate != null && rate > 0) next[row[7]] = rate;
    rates[i] = next[row[7]];
  }
  final last = <String, double>{};
  for (var i = 0; i < ordered.length; i++) {
    final rate = _number(ordered[i][6]);
    if (rate != null && rate > 0) last[ordered[i][7]] = rate;
    rates[i] ??= last[ordered[i][7]];
  }

  final entries = <CashEntry>[];
  final seen = <String, int>{};
  CashEntry? balance;
  for (var i = 0; i < ordered.length; i++) {
    final row = ordered[i];
    final date = dateOf(row);
    final left = _number(row[10]);
    if (row[9] == 'EUR' && left != null) {
      balance = CashEntry(
        id: stableId('degiro-cash'),
        kind: CashKind.balance,
        date: date,
        cents: (left * 100).round(),
      );
    }
    final kind = _kindOf(row[5]);
    final amount = _number(row[8]);
    if (kind == null || amount == null || amount == 0) continue;
    final currency = row[7].trim();
    final rate = currency == 'EUR' ? 1.0 : rates[i];
    // Not exchanged within this file: a later statement brings it with a rate.
    if (rate == null) continue;
    final content = [
      row[0],
      row[1],
      row[4],
      row[5],
      currency,
      row[8],
      row[10],
    ].join('\u0000');
    final occurrence = seen[content] = (seen[content] ?? 0) + 1;
    entries.add(
      CashEntry(
        id: stableId('degiro-account\u0000$content\u0000$occurrence'),
        kind: kind,
        date: date,
        isin: row[4].trim(),
        cents: (amount / rate * 100).round(),
      ),
    );
  }
  return [...entries, ?balance];
}

/// Throws [FormatException] when the file is not a Degiro transactions export.
DegiroImport parseDegiroTransactions(String text) {
  final lines = text
      .replaceFirst('﻿', '')
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .toList();
  final header = lines.isEmpty ? const <String>[] : _fields(lines.first);
  if (header.length != _columns || !header[3].contains('ISIN')) {
    throw const FormatException('Not a Degiro Transactions.csv');
  }
  final trades = <Trade>[];
  // By ISIN; the file is newest first, so the latest name wins.
  final securities = <String, Security>{};
  final seen = <String, int>{};
  for (final line in lines.skip(1)) {
    final row = _fields(line);
    if (row.length != _columns) {
      throw FormatException('Unexpected row', line);
    }
    final date = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(row[0]);
    final quantity = _number(row[6]);
    final price = _number(row[7]);
    final total = _number(row[15]);
    final isin = row[3].trim();
    if (date == null || quantity == null || price == null || total == null) {
      throw FormatException('Unexpected row', line);
    }
    if (isin.isEmpty || quantity == 0) continue;
    final content = [
      row[0],
      row[1],
      isin,
      row[6],
      row[7],
      row[15],
      row[16],
    ].join('\u0000');
    // Two equal fills of an order are two trades.
    final occurrence = seen[content] = (seen[content] ?? 0) + 1;
    final currency = row[8].trim();
    trades.add(
      Trade(
        id: stableId('degiro\u0000$content\u0000$occurrence'),
        isin: isin,
        date: DateTime(
          int.parse(date.group(3)!),
          int.parse(date.group(2)!),
          int.parse(date.group(1)!),
        ),
        quantityMicro: (quantity * microUnit).round(),
        priceMicro: (price * microUnit).round(),
        currency: currency,
        totalCents: (total * 100).round(),
        feeCents: ((_number(row[14]) ?? 0) * 100).round(),
      ),
    );
    securities.putIfAbsent(
      isin,
      () => Security(isin: isin, name: row[2].trim(), currency: currency),
    );
  }
  return (trades: trades, securities: securities.values.toList());
}
