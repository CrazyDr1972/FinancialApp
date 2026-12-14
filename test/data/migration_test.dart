import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('a version 1 database gains the dirty flags, all set', () async {
    final dir = await Directory.systemTemp.createTemp('migration_test');
    final file = File('${dir.path}/app.sqlite');
    addTearDown(() => dir.delete(recursive: true));

    // Build what version 1 looked like: today's schema without `dirty`.
    final v1 = AppDatabase(NativeDatabase(file));
    await FinanceRepository(v1).replaceAll([
      Transaction(
        account: 'Πορτοφόλι',
        flag: '',
        date: DateTime(2026, 9, 1),
        payee: 'Φούρνος',
        category: 'Τρόφιμα',
        categoryGroup: 'Καθημερινά',
        memo: '',
        outflowCents: 240,
        inflowCents: 0,
        cleared: 'Cleared',
      ),
    ]);
    for (final table in [
      'accounts',
      'category_groups',
      'categories',
      'payees',
      'transactions',
      'transaction_images',
    ]) {
      await v1.customStatement('ALTER TABLE $table DROP COLUMN dirty');
    }
    await v1.customStatement('DROP TABLE scheduled_transactions');
    await v1.customStatement('DROP TABLE budget_entries');
    await v1.customStatement('ALTER TABLE transactions DROP COLUMN split_id');
    await v1.customStatement('ALTER TABLE transactions DROP COLUMN bank_ref');
    await v1.customStatement('PRAGMA user_version = 1');
    await v1.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    final rows = await upgraded.select(upgraded.transactions).get();
    expect(rows.single.dirty, isTrue);
    expect((await upgraded.select(upgraded.payees).get()).single.dirty, isTrue);
    await upgraded.close();
  });
}
