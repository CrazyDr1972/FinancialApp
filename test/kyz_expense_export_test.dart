import 'dart:io';

import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/kyz_expense_export.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only.
Transaction row(
  String id,
  String group,
  String category, {
  int out = 0,
  int inflow = 0,
  String payee = 'Προμηθευτής',
  DateTime? date,
}) => Transaction(
  id: id,
  account: 'Πορτοφόλι',
  flag: '',
  date: date ?? DateTime(2026, 12, 5),
  payee: payee,
  categoryGroup: group,
  category: category,
  memo: 'σημείωση $id',
  outflowCents: out,
  inflowCents: inflow,
  cleared: 'Uncleared',
);

void main() {
  test('only the practice group is exported, refunds as negative', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = FinanceRepository(db);
    await repository.saveChanges(
      upserts: [
        row('b', kyzExpenseGroup, 'Ενοίκιο ιατρείου', out: 45000),
        row('a', kyzExpenseGroup, 'Διαφήμιση ιατρείου', out: 5500),
        row(
          'c',
          kyzExpenseGroup,
          'Ενοίκιο ιατρείου',
          inflow: 1000,
          date: DateTime(2026, 12, 7),
        ),
        row('d', 'Σπίτι', 'Ρεύμα', out: 9900),
        row('e', 'Τράπεζες & Εφορία', 'Φόρος Εισοδήματος', out: 11026),
        row('f', 'Τράπεζες & Εφορία', 'ΕΝΦΙΑ', out: 7777),
      ],
    );
    final json = await kyzExpensesJson(db);
    expect(json, contains('"cents": 5500'));
    expect(json, contains('"cents": -1000'));
    expect(json, isNot(contains('9900')));
    expect(json, contains('"cents": 11026'));
    expect(json, isNot(contains('7777')));
    expect(
      json.indexOf('Διαφήμιση ιατρείου'),
      lessThan(json.indexOf('"cents": -1000')),
    );
  });

  test('EOPYY and HDIKA payments are exported as income', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = FinanceRepository(db);
    await repository.saveChanges(
      upserts: [
        row('i1', 'Ready', 'Ready to Assign', inflow: 41900, payee: 'ΕΟΠΥΥ'),
        row('i2', 'Ready', 'Ready to Assign', inflow: 11200, payee: 'ΗΔΙΚΑ'),
        row('i3', 'Ready', 'Ready to Assign', inflow: 5000, payee: 'Ασθενείς'),
        row('i4', 'Ready', 'Ready to Assign', out: 3000, payee: 'ΕΟΠΥΥ'),
      ],
    );
    final json = await kyzExpensesJson(db);
    expect(json, contains('"cents": 41900'));
    expect(json, contains('"cents": 11200'));
    expect(json, isNot(contains('"cents": 5000')));
    expect(json, isNot(contains('"cents": 3000')));
  });

  test('the file is rewritten only when something changed', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = FinanceRepository(db);
    final folder = await Directory.systemTemp.createTemp('kyz_expenses');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}${Platform.pathSeparator}x.json');
    await repository.saveChanges(
      upserts: [row('a', kyzExpenseGroup, 'Λογιστικά ιατρείου', out: 5000)],
    );
    expect(await writeKyzExpenses(db, file), isTrue);
    expect(await writeKyzExpenses(db, file), isFalse);
    await repository.saveChanges(deletedIds: ['a']);
    expect(await writeKyzExpenses(db, file), isTrue);
    expect(await file.readAsString(), isNot(contains('Λογιστικά')));
  });
}
