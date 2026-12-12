import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/models/scheduled_transaction.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction tx({
  String? id,
  String account = 'Πορτοφόλι',
  String payee = 'Φούρνος',
  String group = 'Καθημερινά',
  String category = 'Τρόφιμα',
  String memo = '',
  int outflowCents = 240,
  int inflowCents = 0,
  DateTime? date,
  String? transferLinkId,
}) => Transaction(
  id: id,
  account: account,
  flag: '',
  date: date ?? DateTime(2026, 9, 1),
  payee: payee,
  category: category,
  categoryGroup: group,
  memo: memo,
  outflowCents: outflowCents,
  inflowCents: inflowCents,
  cleared: 'Cleared',
  transferLinkId: transferLinkId,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late FinanceRepository repository;
  var now = 1000;

  setUp(() {
    now = 1000;
    db = AppDatabase(NativeDatabase.memory());
    repository = FinanceRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  test('import round-trips every field', () async {
    final original = tx(
      memo: 'ψωμί',
      date: DateTime(2026, 12, 31),
      transferLinkId: 'link-1',
    );
    await repository.replaceAll([original], exportDate: '2026-08-27 14:24');

    final fresh = FinanceRepository(db);
    final loaded = await fresh.loadTransactions();
    expect(loaded, hasLength(1));
    expect(loaded.single.id, original.id);
    expect(loaded.single.hasSameValues(original), isTrue);
    expect(await fresh.exportDate(), '2026-08-27 14:24');
  });

  test('the bank reference is stored and loaded back', () async {
    final item = tx().copyWith(bankRef: '3226913293');
    await repository.saveChanges(upserts: [item]);
    final loaded = await repository.loadTransactions();
    expect(loaded.single.bankRef, '3226913293');
  });

  test('an import without a date clears the stored one', () async {
    await repository.replaceAll([tx()], exportDate: '2026-08-27 14:24');
    await repository.replaceAll([tx()]);
    expect(await repository.exportDate(), isNull);
  });

  test('entities are shared by name', () async {
    await repository.replaceAll([
      tx(),
      tx(payee: 'Φούρνος', outflowCents: 100),
      tx(payee: '', group: '', category: ''),
    ]);
    expect(await db.select(db.payees).get(), hasLength(1));
    expect(await db.select(db.accounts).get(), hasLength(1));
    expect(await db.select(db.categories).get(), hasLength(1));
    final loaded = await FinanceRepository(db).loadTransactions();
    expect(
      loaded.where((t) => t.payee.isEmpty && t.category.isEmpty),
      hasLength(1),
    );
  });

  test('saveChanges upserts, creates entities and soft-deletes', () async {
    final kept = tx();
    final removed = tx(payee: 'Περίπτερο');
    await repository.replaceAll([kept, removed]);

    now = 2000;
    final edited = kept.copyWith(payee: 'Νέος Πληρωτής', memo: 'αλλαγή');
    final added = tx(account: 'Τράπεζα', outflowCents: 0, inflowCents: 5000);
    await repository.saveChanges(
      upserts: [edited, added],
      deletedIds: [removed.id],
    );

    final loaded = await FinanceRepository(db).loadTransactions();
    expect(loaded.map((t) => t.id).toSet(), {kept.id, added.id});
    expect(
      loaded.firstWhere((t) => t.id == kept.id).hasSameValues(edited),
      isTrue,
    );
    final deletedRow = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(removed.id))).getSingle();
    expect(deletedRow.deleted, isTrue);
    expect(deletedRow.updatedAt, 2000);
  });

  test('countLocalChanges counts edits made after the import', () async {
    final first = tx();
    final second = tx(payee: 'Άλλος');
    await repository.replaceAll([first, second]);
    expect(await repository.countLocalChanges(), 0);

    now = 2000;
    await repository.saveChanges(
      upserts: [first.copyWith(memo: 'x')],
      deletedIds: [second.id],
    );
    expect(await repository.countLocalChanges(), 2);

    now = 3000;
    await repository.replaceAll([tx()]);
    expect(await repository.countLocalChanges(), 0);
  });

  test('images are stored and survive edits of their transaction', () async {
    final transaction = tx();
    await repository.replaceAll([transaction]);
    final bytes = Uint8List.fromList([1, 2, 3]);
    await repository.saveImage(transaction.id, bytes);
    await repository.saveChanges(upserts: [transaction.copyWith(memo: 'x')]);

    final images = await repository.loadImages();
    expect(images[transaction.id], bytes);
  });

  group('import with stable ids', () {
    Future<TransactionRow> row(String id) =>
        (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();

    test('leaves unchanged rows alone and writes only differences', () async {
      final same = tx(id: 'same');
      final changed = tx(id: 'changed', payee: 'Άλλος');
      final gone = tx(id: 'gone', payee: 'Τρίτος');
      await repository.replaceAll([same, changed, gone]);
      await repository.saveImage(same.id, Uint8List.fromList([1]));

      now = 2000;
      final result = await repository.replaceAll([
        tx(id: 'same'),
        changed.copyWith(memo: 'νέο'),
        tx(id: 'new', payee: 'Νέος'),
      ]);

      expect((await row('same')).updatedAt, 1000);
      expect((await row('changed')).updatedAt, 2000);
      // Never synced yet: nothing else knows the row, so it is removed.
      expect(
        await (db.select(
          db.transactions,
        )..where((t) => t.id.equals('gone'))).getSingleOrNull(),
        isNull,
      );
      expect((await row('new')).updatedAt, 2000);
      // The image stayed with its row: nothing to report.
      expect(result, (restoredImages: 0, lostImages: 0));
      expect((await repository.loadImages()).keys, ['same']);
    });

    test('after the first sync missing rows become tombstones', () async {
      await repository.replaceAll([tx(id: 'gone')]);
      await db
          .into(db.meta)
          .insert(
            MetaCompanion.insert(
              key: FinanceRepository.syncStartedKey,
              value: '1',
            ),
          );
      now = 2000;
      await repository.replaceAll([tx(id: 'other')]);
      final gone = await row('gone');
      expect(gone.deleted, isTrue);
      expect(gone.dirty, isTrue);
      expect(gone.updatedAt, 2000);
    });

    test('a deleted row comes back when the import has it again', () async {
      await repository.replaceAll([tx(id: 'a')]);
      await repository.saveChanges(deletedIds: ['a']);
      await repository.replaceAll([tx(id: 'a')]);
      expect((await row('a')).deleted, isFalse);
    });

    test('entities get the same id on every device', () async {
      final otherDb = AppDatabase(NativeDatabase.memory());
      final other = FinanceRepository(otherDb);
      await repository.replaceAll([tx()]);
      await other.saveChanges(upserts: [tx()]);
      final here = await row((await repository.loadTransactions()).single.id);
      final otherRow = await otherDb.select(otherDb.transactions).getSingle();
      expect(otherRow.accountId, here.accountId);
      expect(otherRow.payeeId, here.payeeId);
      expect(otherRow.categoryId, here.categoryId);
      await other.close();
    });
  });

  group('import re-links images', () {
    Future<Map<String, Uint8List>> imagesAfterImport(
      List<Transaction> imported,
      void Function(ImportResult) check,
    ) async {
      now = 2000;
      final result = await repository.replaceAll(imported);
      check(result);
      return repository.loadImages();
    }

    test('to the matching row, which has a new id', () async {
      final original = tx(memo: 'ψωμί');
      await repository.replaceAll([original, tx(payee: 'Άλλος')]);
      await repository.saveImage(original.id, Uint8List.fromList([7]));

      final reimported = tx(memo: 'ψωμί');
      final images = await imagesAfterImport([
        tx(payee: 'Άλλος'),
        reimported,
      ], (r) => expect(r, (restoredImages: 1, lostImages: 0)));
      expect(images, {
        reimported.id: Uint8List.fromList([7]),
      });
      // Re-linked images are not local changes.
      expect(await repository.countLocalChanges(), 0);
    });

    test('twins are told apart by memo', () async {
      final first = tx(memo: 'α');
      final second = tx(memo: 'β');
      await repository.replaceAll([first, second]);
      await repository.saveImage(second.id, Uint8List.fromList([2]));

      final newFirst = tx(memo: 'α');
      final newSecond = tx(memo: 'β');
      final images = await imagesAfterImport([
        newFirst,
        newSecond,
      ], (r) => expect(r.restoredImages, 1));
      expect(images.keys, [newSecond.id]);
    });

    test('loose match only when unambiguous', () async {
      final edited = tx(memo: 'τοπικό σχόλιο');
      await repository.replaceAll([edited]);
      await repository.saveImage(edited.id, Uint8List.fromList([3]));

      // Memo differs in YNAB, but only one row has that account/date/amount.
      final single = tx(memo: 'από YNAB');
      expect((await imagesAfterImport([single], (_) {})).keys, [single.id]);

      // Two equally good candidates: leave the image out rather than guess.
      final current = (await repository.loadTransactions()).single;
      await repository.saveChanges(
        upserts: [current.copyWith(memo: 'πάλι τοπικό')],
      );
      final images = await imagesAfterImport([
        tx(memo: 'x'),
        tx(memo: 'y'),
      ], (r) => expect(r, (restoredImages: 0, lostImages: 1)));
      expect(images, isEmpty);
    });

    test('images of vanished transactions are reported lost', () async {
      final gone = tx(payee: 'Παλιός');
      await repository.replaceAll([gone]);
      await repository.saveImage(gone.id, Uint8List.fromList([4]));
      await imagesAfterImport([
        tx(payee: 'Νέος'),
      ], (r) => expect(r, (restoredImages: 0, lostImages: 1)));
    });
  });

  test('scheduled transactions are stored, changed and soft-deleted', () async {
    final item = ScheduledTransaction(
      account: 'Πορτοφόλι',
      payee: 'ΔΕΗ',
      category: 'Λογαριασμοί',
      categoryGroup: 'Πάγια',
      memo: 'ρεύμα',
      outflowCents: 5000,
      inflowCents: 0,
      flag: '',
      frequency: Frequency.monthly,
      nextDate: DateTime(2026, 12, 31),
    );
    await repository.saveScheduled(upserts: [item]);
    var loaded = await repository.loadScheduled();
    expect(loaded.single.hasSameValues(item), isTrue);
    expect(loaded.single.id, item.id);
    final row = await db.select(db.scheduledTransactions).getSingle();
    expect(row.dirty, isTrue);

    await repository.saveScheduled(upserts: [item.advanced()!]);
    loaded = await repository.loadScheduled();
    expect(loaded.single.nextDate, DateTime(2027, 1, 31));
    expect(loaded.single.anchorDay, 31);

    await repository.saveScheduled(deletedIds: [item.id]);
    expect(await repository.loadScheduled(), isEmpty);
    expect(await db.select(db.scheduledTransactions).get(), hasLength(1));
  });
}
