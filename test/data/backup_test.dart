import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/backup.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory folder;
  late AppDatabase db;
  var now = DateTime(2026, 12, 10, 9);

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('backup_test');
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 10, 9);
    await FinanceRepository(db).replaceAll([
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
  });

  tearDown(() async {
    await db.close();
    await folder.delete(recursive: true);
  });

  DatabaseBackup backup({int keep = 14, String device = 'DESKTOP'}) =>
      DatabaseBackup(
        db,
        folder: folder,
        device: device,
        keep: keep,
        clock: () => now,
      );

  test('writes a readable copy of the database', () async {
    final file = await backup().backupIfDue();
    expect(file, isNotNull);
    expect(
      file!.path,
      endsWith('financial_app-DESKTOP-20261210-090000.sqlite'),
    );
    expect(File('${file.path}.partial').existsSync(), isFalse);

    final copy = AppDatabase(NativeDatabase(file));
    final transactions = await FinanceRepository(copy).loadTransactions();
    expect(transactions.single.payee, 'Φούρνος');
    await copy.close();
  });

  test('one backup a day, keeping the newest', () async {
    final service = backup(keep: 2);
    expect(await service.backupIfDue(), isNotNull);
    now = now.add(const Duration(hours: 5));
    expect(await service.backupIfDue(), isNull, reason: 'not due yet');
    for (var day = 1; day <= 3; day++) {
      now = now.add(const Duration(days: 1));
      expect(await service.backupIfDue(), isNotNull);
    }
    final kept = service.backups();
    expect(kept, hasLength(2));
    expect(kept.first.$2, now);
  });

  test('each device keeps its own backups', () async {
    await backup(keep: 1, device: 'DESKTOP').backupIfDue();
    await backup(keep: 1, device: 'LAPTOP').backupIfDue();
    now = now.add(const Duration(days: 1));
    await backup(keep: 1, device: 'DESKTOP').backupIfDue();
    expect(backup(device: 'LAPTOP').backups(), hasLength(1));
    expect(backup(device: 'DESKTOP').backups(), hasLength(1));
  });
}
