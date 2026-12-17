/// The practice's expenses, handed to the patient program (KYZ_Patients),
/// which reads them for its net-profit page instead of having them typed in
/// twice. They are the transactions of the group [kyzExpenseGroup] and of the
/// categories [kyzExpenseCategories] (income tax counts as the practice's
/// expense, the user decided), written to `<Dropbox>\FinancialApp\kyz-expenses.json`.
///
/// The file has no time stamp or device name: both computers write the same
/// bytes, so Dropbox sees no change (and no conflicted copy) when they agree.
/// Splitting a yearly bill over its months is the patient program's job.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import 'database.dart';

/// The category group whose transactions are the practice's expenses.
const kyzExpenseGroup = 'Ιατρείο - Εκπαίδευση';

/// Categories of other groups that are the practice's expenses too.
const kyzExpenseCategories = ['Φόρος Εισοδήματος'];

const kyzExpenseFileName = 'kyz-expenses.json';

/// Payees whose inflows are the practice's income (the monthly payments of
/// EOPYY and of the HDIKA programme). The memo says which month a payment is
/// for; the patient program reads that.
const kyzIncomePayees = ['ΕΟΠΥΥ', 'ΗΔΙΚΑ'];

/// The file's content: an outflow is a positive amount, a refund (an inflow
/// in one of the group's categories) a negative one.
Future<String> kyzExpensesJson(AppDatabase db) async {
  final categories = List.filled(kyzExpenseCategories.length, '?').join(', ');
  final rows = await db
      .customSelect(
        'SELECT t.id AS id, t.date AS date, t.memo AS memo, '
        't.outflow_cents - t.inflow_cents AS cents, '
        'p.name AS payee, c.name AS category '
        'FROM transactions t '
        'JOIN categories c ON c.id = t.category_id AND c.deleted = 0 '
        'JOIN category_groups g ON g.id = c.group_id AND g.deleted = 0 '
        'LEFT JOIN payees p ON p.id = t.payee_id AND p.deleted = 0 '
        'WHERE t.deleted = 0 AND (g.name = ? OR c.name IN ($categories)) '
        'ORDER BY t.date, t.id',
        variables: [
          Variable.withString(kyzExpenseGroup),
          for (final name in kyzExpenseCategories) Variable.withString(name),
        ],
      )
      .get();
  final expenses = [
    for (final row in rows)
      {
        'id': row.read<String>('id'),
        'date': row.read<String>('date'),
        'category': row.read<String>('category'),
        'payee': row.readNullable<String>('payee') ?? '',
        'memo': row.read<String>('memo'),
        'cents': row.read<int>('cents'),
      },
  ];
  final payees = List.filled(kyzIncomePayees.length, '?').join(', ');
  final incomeRows = await db
      .customSelect(
        'SELECT t.id AS id, t.date AS date, t.memo AS memo, '
        't.inflow_cents AS cents, p.name AS payee '
        'FROM transactions t '
        'JOIN payees p ON p.id = t.payee_id AND p.deleted = 0 '
        'WHERE t.deleted = 0 AND t.inflow_cents > 0 AND p.name IN ($payees) '
        'ORDER BY t.date, t.id',
        variables: [for (final name in kyzIncomePayees) Variable.withString(name)],
      )
      .get();
  final income = [
    for (final row in incomeRows)
      {
        'id': row.read<String>('id'),
        'date': row.read<String>('date'),
        'payee': row.read<String>('payee'),
        'memo': row.read<String>('memo'),
        'cents': row.read<int>('cents'),
      },
  ];
  return const JsonEncoder.withIndent(' ').convert({
    'version': 1,
    'group': kyzExpenseGroup,
    'expenses': expenses,
    'income': income,
  });
}

/// `<Dropbox>\FinancialApp` of the backups' [folder] (its parent).
File kyzExpenseFile(Directory backupsFolder) => File(
  '${backupsFolder.parent.path}${Platform.pathSeparator}$kyzExpenseFileName',
);

/// Writes the file when its content changed; true when it was written.
Future<bool> writeKyzExpenses(AppDatabase db, File file) async {
  final json = await kyzExpensesJson(db);
  if (file.existsSync() && await file.readAsString() == json) return false;
  await file.parent.create(recursive: true);
  // Under another name first, so that Dropbox and the reader never see half
  // of it.
  final partial = File('${file.path}.partial');
  await partial.writeAsString(json, flush: true);
  await partial.rename(file.path);
  return true;
}
