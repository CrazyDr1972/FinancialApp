import 'package:drift/drift.dart';

import '../models/ids.dart';
import '../models/transaction.dart';
import 'database.dart';

/// Reads and writes the finance data in the local database.
///
/// The UI works with [Transaction], which carries account, payee and
/// category *names*. This repository stores those as entities with their own
/// ids and translates in both directions, creating entities on first use.
class FinanceRepository {
  FinanceRepository(this._db, {int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase _db;
  final int Function() _clock;

  static const _importedAtKey = 'imported-at';
  static const _exportDateKey = 'export-date';

  // Name <-> id caches, filled by [loadTransactions] and on first use.
  final _accountIds = <String, String>{};
  final _accountNames = <String, String>{};
  final _payeeIds = <String, String>{};
  final _payeeNames = <String, String>{};
  final _groupIds = <String, String>{};
  final _categoryIds = <String, String>{};
  final _categoryById = <String, ({String group, String name})>{};
  bool _entitiesLoaded = false;

  static String _categoryKey(String group, String name) => '$group\u0000$name';

  Future<void> close() => _db.close();

  /// Loads all live transactions, newest first.
  Future<List<Transaction>> loadTransactions() async {
    await _loadEntities();
    final rows =
        await (_db.select(_db.transactions)
              ..where((t) => t.deleted.equals(false))
              ..orderBy([(t) => OrderingTerm.desc(t.date)]))
            .get();
    return [for (final row in rows) _toModel(row)];
  }

  /// Replaces every record with [transactions] (a fresh YNAB import).
  Future<void> replaceAll(
    List<Transaction> transactions, {
    String? exportDate,
  }) async {
    final now = _clock();
    await _db.transaction(() async {
      // Children before parents, for the foreign keys.
      await _db.delete(_db.transactionImages).go();
      await _db.delete(_db.transactions).go();
      await _db.delete(_db.categories).go();
      await _db.delete(_db.categoryGroups).go();
      await _db.delete(_db.payees).go();
      await _db.delete(_db.accounts).go();
      _clearCaches();
      await _db.batch((batch) {
        for (final transaction in transactions) {
          _queueTransaction(batch, transaction, now);
        }
      });
      await _setMeta(_importedAtKey, '$now');
      if (exportDate != null) await _setMeta(_exportDateKey, exportDate);
    });
  }

  /// Stores new or changed [upserts] and soft-deletes [deletedIds].
  Future<void> saveChanges({
    Iterable<Transaction> upserts = const [],
    Iterable<String> deletedIds = const [],
  }) async {
    if (!_entitiesLoaded) await _loadEntities();
    final now = _clock();
    try {
      await _writeChanges(upserts, deletedIds, now);
    } catch (_) {
      // Entities queued in the failed batch were cached; resync with the db.
      await _loadEntities();
      rethrow;
    }
  }

  Future<void> _writeChanges(
    Iterable<Transaction> upserts,
    Iterable<String> deletedIds,
    int now,
  ) async {
    await _db.transaction(() async {
      await _db.batch((batch) {
        for (final transaction in upserts) {
          _queueTransaction(batch, transaction, now);
        }
        for (final id in deletedIds) {
          batch.update(
            _db.transactions,
            TransactionsCompanion(
              deleted: const Value(true),
              updatedAt: Value(now),
            ),
            where: (t) => t.id.equals(id),
          );
          batch.update(
            _db.transactionImages,
            TransactionImagesCompanion(
              deleted: const Value(true),
              updatedAt: Value(now),
            ),
            where: (t) => t.transactionId.equals(id),
          );
        }
      });
    });
  }

  /// Number of transactions/images changed locally since the last import.
  Future<int> countLocalChanges() async {
    final importedAt = int.tryParse(await getMeta(_importedAtKey) ?? '') ?? 0;
    final transactions = _db.transactions.id.count();
    final changed =
        await (_db.selectOnly(_db.transactions)
              ..addColumns([transactions])
              ..where(_db.transactions.updatedAt.isBiggerThanValue(importedAt)))
            .map((row) => row.read(transactions) ?? 0)
            .getSingle();
    final images = _db.transactionImages.transactionId.count();
    final changedImages =
        await (_db.selectOnly(_db.transactionImages)
              ..addColumns([images])
              ..where(
                _db.transactionImages.updatedAt.isBiggerThanValue(importedAt),
              ))
            .map((row) => row.read(images) ?? 0)
            .getSingle();
    return changed + changedImages;
  }

  /// The YNAB export timestamp of the last import (`yyyy-MM-dd HH:mm`).
  Future<String?> exportDate() => getMeta(_exportDateKey);

  Future<Map<String, Uint8List>> loadImages() async {
    final rows = await (_db.select(
      _db.transactionImages,
    )..where((t) => t.deleted.equals(false))).get();
    return {for (final row in rows) row.transactionId: row.bytes};
  }

  Future<void> saveImage(String transactionId, Uint8List bytes) => _db
      .into(_db.transactionImages)
      .insertOnConflictUpdate(
        TransactionImagesCompanion.insert(
          transactionId: transactionId,
          bytes: bytes,
          updatedAt: _clock(),
          deleted: const Value(false),
        ),
      );

  Future<String?> getMeta(String key) async {
    final row = await (_db.select(
      _db.meta,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _setMeta(String key, String value) => _db
      .into(_db.meta)
      .insertOnConflictUpdate(MetaCompanion.insert(key: key, value: value));

  void _clearCaches() {
    _entitiesLoaded = true;
    _accountIds.clear();
    _accountNames.clear();
    _payeeIds.clear();
    _payeeNames.clear();
    _groupIds.clear();
    _categoryIds.clear();
    _categoryById.clear();
  }

  Future<void> _loadEntities() async {
    _clearCaches();
    for (final row in await _db.select(_db.accounts).get()) {
      _accountIds[row.name] = row.id;
      _accountNames[row.id] = row.name;
    }
    for (final row in await _db.select(_db.payees).get()) {
      _payeeIds[row.name] = row.id;
      _payeeNames[row.id] = row.name;
    }
    final groupNames = <String, String>{};
    for (final row in await _db.select(_db.categoryGroups).get()) {
      _groupIds[row.name] = row.id;
      groupNames[row.id] = row.name;
    }
    for (final row in await _db.select(_db.categories).get()) {
      final group = row.groupId == null ? '' : groupNames[row.groupId] ?? '';
      _categoryIds[_categoryKey(group, row.name)] = row.id;
      _categoryById[row.id] = (group: group, name: row.name);
    }
  }

  Transaction _toModel(TransactionRow row) {
    final category = row.categoryId == null
        ? null
        : _categoryById[row.categoryId];
    return Transaction(
      id: row.id,
      account: _accountNames[row.accountId] ?? '',
      flag: row.flag,
      date: DateTime.parse(row.date),
      payee: row.payeeId == null ? '' : _payeeNames[row.payeeId] ?? '',
      category: category?.name ?? '',
      categoryGroup: category?.group ?? '',
      memo: row.memo,
      outflowCents: row.outflowCents,
      inflowCents: row.inflowCents,
      cleared: row.cleared,
      transferLinkId: row.transferLinkId,
    );
  }

  /// Adds [transaction] (and any entity it names for the first time).
  void _queueTransaction(Batch batch, Transaction transaction, int now) {
    final accountId = _accountIds.putIfAbsent(transaction.account, () {
      final id = newId();
      _accountNames[id] = transaction.account;
      batch.insert(
        _db.accounts,
        AccountsCompanion.insert(
          id: id,
          name: transaction.account,
          updatedAt: now,
        ),
      );
      return id;
    });
    String? payeeId;
    if (transaction.payee.isNotEmpty) {
      payeeId = _payeeIds.putIfAbsent(transaction.payee, () {
        final id = newId();
        _payeeNames[id] = transaction.payee;
        batch.insert(
          _db.payees,
          PayeesCompanion.insert(
            id: id,
            name: transaction.payee,
            updatedAt: now,
          ),
        );
        return id;
      });
    }
    String? categoryId;
    final group = transaction.categoryGroup;
    final name = transaction.category;
    if (group.isNotEmpty || name.isNotEmpty) {
      categoryId = _categoryIds.putIfAbsent(_categoryKey(group, name), () {
        String? groupId;
        if (group.isNotEmpty) {
          groupId = _groupIds.putIfAbsent(group, () {
            final id = newId();
            batch.insert(
              _db.categoryGroups,
              CategoryGroupsCompanion.insert(
                id: id,
                name: group,
                updatedAt: now,
              ),
            );
            return id;
          });
        }
        final id = newId();
        _categoryById[id] = (group: group, name: name);
        batch.insert(
          _db.categories,
          CategoriesCompanion.insert(
            id: id,
            groupId: Value(groupId),
            name: name,
            updatedAt: now,
          ),
        );
        return id;
      });
    }
    // A true upsert: REPLACE would delete the row first, which the image
    // table's foreign key forbids.
    batch.insertAllOnConflictUpdate(_db.transactions, [
      TransactionsCompanion.insert(
        id: transaction.id,
        accountId: accountId,
        date: _formatDate(transaction.date),
        payeeId: Value(payeeId),
        categoryId: Value(categoryId),
        memo: transaction.memo,
        outflowCents: transaction.outflowCents,
        inflowCents: transaction.inflowCents,
        cleared: transaction.cleared,
        flag: transaction.flag,
        transferLinkId: Value(transaction.transferLinkId),
        updatedAt: now,
        deleted: const Value(false),
      ),
    ]);
  }

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
