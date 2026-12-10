import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:intl/intl.dart';

import '../models/money.dart';
import '../models/transaction.dart';

/// Columns that must be present in a YNAB `Register.csv` export.
const ynabRequiredColumns = [
  'Account',
  'Date',
  'Payee',
  'Category Group',
  'Category',
  'Memo',
  'Outflow',
  'Inflow',
  'Cleared',
];

final _exportDateFormat = DateFormat('yyyy-MM-dd HH:mm');

/// Extracts the text of `Register.csv` from a YNAB export ZIP.
String registerFromZip(List<int> bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final register = archive.files.where((file) {
    return file.isFile && file.name.toLowerCase().endsWith('register.csv');
  }).firstOrNull;
  if (register == null) {
    throw const FormatException('Το ZIP δεν περιέχει Register.csv.');
  }
  return utf8.decode(register.content);
}

/// Parses a YNAB `Register.csv` into transactions, newest first.
///
/// Each row gets a fresh id: YNAB's register export carries no stable ids.
List<Transaction> parseRegister(String rawText) {
  final text = rawText.replaceFirst('﻿', '');
  final rows = Csv().decode(text);
  if (rows.isEmpty) {
    throw const FormatException('Το αρχείο δεν περιέχει γραμμές.');
  }
  final headers = rows.first.map((value) => value.toString().trim()).toList();
  final index = {for (var i = 0; i < headers.length; i++) headers[i]: i};
  final missing = ynabRequiredColumns
      .where((header) => !index.containsKey(header))
      .toList();
  if (missing.isNotEmpty) {
    throw FormatException('Δεν βρέθηκαν οι στήλες: ${missing.join(', ')}');
  }
  String value(List<dynamic> row, String key) {
    final column = index[key];
    return column == null ? '' : row[column].toString().trim();
  }

  final imported = <Transaction>[];
  for (final row in rows.skip(1)) {
    if (row.length < headers.length) continue;
    final date = parseRegisterDate(value(row, 'Date'));
    if (date == null) continue;
    imported.add(
      Transaction(
        account: value(row, 'Account'),
        flag: value(row, 'Flag'),
        date: date,
        payee: value(row, 'Payee'),
        category: value(row, 'Category'),
        categoryGroup: value(row, 'Category Group'),
        memo: value(row, 'Memo'),
        outflowCents: parseYnabMoneyCents(value(row, 'Outflow')),
        inflowCents: parseYnabMoneyCents(value(row, 'Inflow')),
        cleared: value(row, 'Cleared'),
      ),
    );
  }
  imported.sort((a, b) => b.date.compareTo(a.date));
  return imported;
}

DateTime? parseRegisterDate(String value) {
  for (final pattern in ['dd/MM/yyyy', 'd/M/yyyy', 'yyyy-MM-dd']) {
    try {
      return DateFormat(pattern).parseStrict(value);
    } catch (_) {}
  }
  return null;
}

/// Reads the export timestamp from a YNAB ZIP name such as
/// `My Budget as of 2026-08-27 14-24 - Register.zip`.
DateTime? exportDateFromFileName(String fileName) {
  final match = RegExp(
    r'as of (\d{4}-\d{2}-\d{2}) (\d{2})-(\d{2})',
    caseSensitive: false,
  ).firstMatch(fileName);
  if (match == null) return null;
  return parseExportDate(
    '${match.group(1)} ${match.group(2)}:${match.group(3)}',
  );
}

DateTime? parseExportDate(String value) {
  try {
    return _exportDateFormat.parseStrict(value);
  } catch (_) {
    return null;
  }
}

String formatExportDate(DateTime value) => _exportDateFormat.format(value);
