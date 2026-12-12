import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:intl/intl.dart';

import '../models/ids.dart';
import '../models/money.dart';
import '../models/split_groups.dart';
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
final _dayFormat = DateFormat('yyyy-MM-dd');

/// The contents of a YNAB export ZIP that the app uses.
typedef YnabExport = ({String register, DateTime? exportDate});

/// Reads `Register.csv` and the export timestamp from a YNAB export ZIP.
///
/// The timestamp comes from the ZIP's [fileName] (`… as of 2026-08-27
/// 14-24 …`), else from the names of the files inside it, else from the
/// modification time stored for `Register.csv`. It is null when none exists.
YnabExport readYnabZip(List<int> bytes, {String fileName = ''}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final register = archive.files.where((file) {
    return file.isFile && file.name.toLowerCase().endsWith('register.csv');
  }).firstOrNull;
  if (register == null) {
    throw const FormatException('Το ZIP δεν περιέχει Register.csv.');
  }
  final exportDate =
      exportDateFromFileName(fileName) ??
      archive.files
          .map((file) => exportDateFromFileName(file.name))
          .nonNulls
          .firstOrNull ??
      _zipEntryTime(register);
  return (register: utf8.decode(register.content), exportDate: exportDate);
}

/// The local time a ZIP entry was last modified, or null if it has none.
DateTime? _zipEntryTime(ArchiveFile file) {
  // ZIP stores the local wall-clock time; the getter labels it as UTC.
  final stored = file.lastModDateTime;
  if (stored.year < 2000 || stored.month < 1 || stored.day < 1) return null;
  return DateTime(
    stored.year,
    stored.month,
    stored.day,
    stored.hour,
    stored.minute,
  );
}

/// Parses a YNAB `Register.csv` into transactions, newest first.
///
/// YNAB's register carries no ids, so each row gets [importIds]: the same row
/// keeps its id across imports and devices.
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
  final grouped = groupImportedSplits(imported);
  grouped.sort((a, b) => b.date.compareTo(a.date));
  // Ids come from the rows as exported; then the prefix goes.
  return stripSplitPrefixes(importIds(grouped));
}

/// Finds the parts of each split in the register's rows (given in file
/// order) and marks them with a shared temporary [Transaction.splitId] that
/// [importIds] turns into the real one. Parts are the rows with a
/// `Split (i/n)` memo prefix on the same account and date, numbered 1..n,
/// taken in order. Their memos and payees may differ (a transfer part has
/// the other account as payee).
List<Transaction> groupImportedSplits(List<Transaction> rows) {
  final open = <String, List<({String id, int next})>>{};
  var counter = 0;
  final ids = <String?>[];
  for (final row in rows) {
    final match = RegExp(r'^Split \((\d+)/(\d+)\)').firstMatch(row.memo);
    if (match == null) {
      ids.add(null);
      continue;
    }
    final index = int.parse(match.group(1)!);
    final count = int.parse(match.group(2)!);
    final key = [
      row.account,
      _dayFormat.format(row.date),
      count,
    ].join('\u0000');
    final groups = open.putIfAbsent(key, () => []);
    var position = groups.indexWhere((group) => group.next == index);
    final String id;
    if (position >= 0) {
      id = groups[position].id;
    } else {
      id = 'split-run:${counter++}';
      groups.add((id: id, next: index));
      position = groups.length - 1;
    }
    ids.add(id);
    if (index >= count) {
      groups.removeAt(position);
    } else {
      groups[position] = (id: id, next: index + 1);
    }
  }
  return [
    for (var i = 0; i < rows.length; i++)
      ids[i] == null ? rows[i] : rows[i].copyWith(splitId: ids[i]),
  ];
}

/// Gives each transaction an id derived from its content: account, date,
/// amounts, payee, category and memo. Cleared state and flag are left out,
/// since they change in YNAB without making it a different transaction.
/// Identical rows are numbered in order, so they stay distinct.
List<Transaction> importIds(List<Transaction> transactions) {
  final seen = <String, int>{};
  final withIds = [
    for (final t in transactions)
      () {
        final key = [
          t.account,
          _dayFormat.format(t.date),
          t.outflowCents,
          t.inflowCents,
          t.payee,
          t.categoryGroup,
          t.category,
          t.memo,
        ].join('\u0000');
        final occurrence = seen[key] = (seen[key] ?? -1) + 1;
        return t.copyWith(id: stableId('ynab-row\u0000$key\u0000$occurrence'));
      }(),
  ];
  // A split's id comes from its smallest part id, so it does not depend on
  // the order the rows are in.
  final firstPart = <String, String>{};
  for (final t in withIds) {
    final temporary = t.splitId;
    if (temporary == null) continue;
    final current = firstPart[temporary];
    if (current == null || t.id.compareTo(current) < 0) {
      firstPart[temporary] = t.id;
    }
  }
  return [
    for (final t in withIds)
      t.splitId == null
          ? t
          : t.copyWith(
              splitId: stableId('ynab-split\u0000${firstPart[t.splitId]}'),
            ),
  ];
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
