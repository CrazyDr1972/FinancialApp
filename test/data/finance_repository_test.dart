import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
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
    expect(loaded.where((t) => t.payee.isEmpty && t.category.isEmpty), hasLength(1));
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
}
