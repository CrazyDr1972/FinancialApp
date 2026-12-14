/// Degiro's `Transactions.csv` (Activity → Transactions → Export). The column
/// names follow the account's language, so columns are read by position.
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
