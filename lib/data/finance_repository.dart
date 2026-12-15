import 'dart:math';

import 'package:drift/drift.dart';

import '../models/ids.dart';
import '../models/scheduled_transaction.dart';
import '../models/split_groups.dart';
import '../models/targets.dart';
import '../models/portfolio.dart';
import 'quotes.dart';
import '../models/transaction.dart';
import 'database.dart';

/// Outcome of [FinanceRepository.replaceAll] for attached images, which the
/// YNAB export does not carry and are re-linked to the imported rows.
typedef ImportResult = ({int restoredImages, int lostImages});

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

  /// Set by the first sync. Before it no other device has seen the data, so
  /// an import deletes missing rows instead of keeping tombstones to sync.
  static const syncStartedKey = 'sync-started';
  static const _kyzFlaggedKey = 'kyz-flagged';

  /// Whether the patient program's rows entered before they had a flag have
  /// been given one (done once, so that a flag removed later stays removed).
  Future<bool> kyzRowsFlagged() async => await getMeta(_kyzFlaggedKey) != null;

  Future<void> markKyzRowsFlagged() => _setMeta(_kyzFlaggedKey, 'yes');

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

  AppDatabase get database => _db;

  /// Deletes all local data and sync cursors, so that the next sync
  /// downloads the server's copy. For a device joining sync whose own data
  /// (e.g. the bundled seed) must not overwrite the server's.
  Future<void> clearForServerCopy() => _db.transaction(() async {
    await _db.delete(_db.budgetEntries).go();
    await _db.delete(_db.categoryTargets).go();
    await _db.delete(_db.investmentSecurities).go();
    await _db.delete(_db.investmentTrades).go();
    await _db.delete(_db.investmentCash).go();
    await _db.delete(_db.investmentSettings).go();
    await _db.delete(_db.scheduledTransactions).go();
    await _db.delete(_db.transactionImages).go();
    await _db.delete(_db.transactions).go();
    await _db.delete(_db.categories).go();
    await _db.delete(_db.categoryGroups).go();
    await _db.delete(_db.payees).go();
    await _db.delete(_db.accounts).go();
    await (_db.delete(
      _db.meta,
    )..where((t) => t.key.like('sync-cursor:%'))).go();
    // Rows from the server are not changes made on this device.
    await _setMeta(_importedAtKey, '${_clock()}');
    _clearCaches();
  });

  /// Loads all live transactions, newest first.
  Future<List<Transaction>> loadTransactions() async {
    await _loadEntities();
    final rows =
        await (_db.select(_db.transactions)
              ..where((t) => t.deleted.equals(false))
              ..orderBy([(t) => OrderingTerm.desc(t.date)]))
            .get();
    final loaded = [for (final row in rows) _toModel(row)];
    return _storeMissingSplitIds(loaded);
  }

  /// Gives the parts of older splits their split id and drops the
  /// `Split (i/n)` memo prefix, storing both (so they sync); see
  /// [assignMissingSplitIds] and [stripSplitPrefixes].
  Future<List<Transaction>> _storeMissingSplitIds(
    List<Transaction> loaded,
  ) async {
    final fixed = stripSplitPrefixes(assignMissingSplitIds(loaded));
    if (identical(fixed, loaded)) return loaded;
    final now = _clock();
    await _db.batch((batch) {
      for (var index = 0; index < loaded.length; index++) {
        if (fixed[index].splitId == loaded[index].splitId &&
            fixed[index].memo == loaded[index].memo) {
          continue;
        }
        batch.update(
          _db.transactions,
          TransactionsCompanion(
            splitId: Value(fixed[index].splitId),
            memo: Value(fixed[index].memo),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
          where: (t) => t.id.equals(fixed[index].id),
        );
      }
    });
    return fixed;
  }

  /// Makes the data match [transactions] (a fresh YNAB import).
  ///
  /// Import ids are derived from the row content ([importIds]), so a row that
  /// did not change in YNAB keeps its id and is left untouched; changed rows
  /// are written, and rows missing from the import are deleted. Only real
  /// differences are recorded as changes, which keeps sync traffic small.
  ///
  /// An image whose transaction was deleted moves to the new transaction that
  /// matches it: exactly (account, date, amounts, payee, category, memo), or
  /// else loosely (account, date, amounts, payee) when only one candidate is
  /// left. Images without a match are dropped.
  Future<ImportResult> replaceAll(
    List<Transaction> transactions, {
    String? exportDate,
  }) async {
    final now = _clock();
    return _db.transaction(() async {
      await _loadEntities();
      final existing = {
        for (final row in await _db.select(_db.transactions).get()) row.id: row,
      };
      final images = await _imagesWithTransactions();
      final importedIds = {for (final t in transactions) t.id};
      final keepTombstones = await getMeta(syncStartedKey) != null;
      final missing = [
        for (final row in existing.values)
          if (!importedIds.contains(row.id) &&
              (!row.deleted || !keepTombstones))
            row.id,
      ];
      await _db.batch((batch) {
        for (final transaction in transactions) {
          final row = existing[transaction.id];
          if (row != null &&
              !row.deleted &&
              _toModel(row).hasSameValues(transaction)) {
            continue;
          }
          _queueTransaction(batch, transaction, now);
        }
        if (keepTombstones) {
          for (final id in missing) {
            _queueDelete(batch, id, now);
          }
        }
      });
      final orphans = [
        for (final image in images)
          if (!importedIds.contains(image.$1.id)) image,
      ];
      final withImage = {for (final image in images) image.$1.id};
      final relinked = _relinkImages(orphans, [
        for (final t in transactions)
          if (!withImage.contains(t.id)) t,
      ]);
      await _db.batch((batch) {
        batch.insertAllOnConflictUpdate(_db.transactionImages, [
          for (final entry in relinked.entries)
            TransactionImagesCompanion.insert(
              transactionId: entry.key,
              bytes: entry.value,
              updatedAt: now,
              deleted: const Value(false),
              dirty: const Value(true),
            ),
        ]);
      });
      if (!keepTombstones) {
        // Children first, for the foreign keys.
        for (var i = 0; i < missing.length; i += 500) {
          final ids = missing.sublist(i, min(i + 500, missing.length));
          await (_db.delete(
            _db.transactionImages,
          )..where((t) => t.transactionId.isIn(ids))).go();
          await (_db.delete(
            _db.transactions,
          )..where((t) => t.id.isIn(ids))).go();
        }
      }
      await _setMeta(_importedAtKey, '$now');
      // A missing date clears the old one: a stale date would wrongly reject
      // or accept the next import.
      if (exportDate != null) {
        await _setMeta(_exportDateKey, exportDate);
      } else {
        await (_db.delete(
          _db.meta,
        )..where((t) => t.key.equals(_exportDateKey))).go();
      }
      return (
        restoredImages: relinked.length,
        lostImages: orphans.length - relinked.length,
      );
    });
  }

  /// Live images with the transaction each one belongs to.
  Future<List<(Transaction, Uint8List)>> _imagesWithTransactions() async {
    await _loadEntities();
    final query =
        _db.select(_db.transactionImages).join([
          innerJoin(
            _db.transactions,
            _db.transactions.id.equalsExp(_db.transactionImages.transactionId),
          ),
        ])..where(
          _db.transactionImages.deleted.equals(false) &
              _db.transactions.deleted.equals(false),
        );
    return [
      for (final row in await query.get())
        (
          _toModel(row.readTable(_db.transactions)),
          row.readTable(_db.transactionImages).bytes,
        ),
    ];
  }

  static String _looseKey(Transaction t) =>
      '${t.account}\u0000${t.date.toIso8601String()}\u0000'
      '${t.outflowCents}\u0000${t.inflowCents}\u0000${t.payee}';

  static String _exactKey(Transaction t) =>
      '${_looseKey(t)}\u0000${t.categoryGroup}\u0000${t.category}'
      '\u0000${t.memo}';

  /// Maps each image to an imported transaction id (see [replaceAll]).
  static Map<String, Uint8List> _relinkImages(
    List<(Transaction, Uint8List)> images,
    List<Transaction> imported,
  ) {
    final byExact = <String, List<Transaction>>{};
    final byLoose = <String, List<Transaction>>{};
    for (final transaction in imported) {
      byExact.putIfAbsent(_exactKey(transaction), () => []).add(transaction);
      byLoose.putIfAbsent(_looseKey(transaction), () => []).add(transaction);
    }
    final result = <String, Uint8List>{};
    final unmatched = <(Transaction, Uint8List)>[];
    for (final image in images) {
      final candidate = byExact[_exactKey(image.$1)]
          ?.where((t) => !result.containsKey(t.id))
          .firstOrNull;
      if (candidate == null) {
        unmatched.add(image);
      } else {
        result[candidate.id] = image.$2;
      }
    }
    for (final image in unmatched) {
      final candidates = (byLoose[_looseKey(image.$1)] ?? const [])
          .where((t) => !result.containsKey(t.id))
          .toList();
      if (candidates.length == 1) result[candidates.single.id] = image.$2;
    }
    return result;
  }

  static const _removedRef = 'kyz-removed';

  /// The ids of the transactions that have been deleted, without those
  /// removed because the patient program no longer had the payment.
  Future<Set<String>> deletedTransactionIds() async {
    final rows = await (_db.select(
      _db.transactions,
    )..where((t) => t.deleted.equals(true))).get();
    return {
      for (final row in rows)
        if (row.bankRef != _removedRef) row.id,
    };
  }

  /// Marks deleted rows as removed with their payment, so that they come
  /// back if the payment does.
  Future<void> markRemovedByKyz(Iterable<String> ids) =>
      (_db.update(
        _db.transactions,
      )..where((t) => t.id.isIn(ids) & t.deleted.equals(true))).write(
        TransactionsCompanion(
          bankRef: const Value(_removedRef),
          updatedAt: Value(_clock()),
          dirty: const Value(true),
        ),
      );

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
          _queueDelete(batch, id, now);
        }
      });
    });
  }

  /// Soft-deletes a transaction and its image.
  void _queueDelete(Batch batch, String id, int now) {
    batch.update(
      _db.transactions,
      TransactionsCompanion(
        deleted: const Value(true),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
      where: (t) => t.id.equals(id),
    );
    batch.update(
      _db.transactionImages,
      TransactionImagesCompanion(
        deleted: const Value(true),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
      where: (t) => t.transactionId.equals(id) & t.deleted.equals(false),
    );
  }

  /// Number of transactions changed locally since the last import (images
  /// are not counted: an import re-links them).
  Future<int> countLocalChanges() async {
    final importedAt = int.tryParse(await getMeta(_importedAtKey) ?? '') ?? 0;
    final transactions = _db.transactions.id.count();
    final changed =
        await (_db.selectOnly(_db.transactions)
              ..addColumns([transactions])
              ..where(_db.transactions.updatedAt.isBiggerThanValue(importedAt)))
            .map((row) => row.read(transactions) ?? 0)
            .getSingle();
    return changed;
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
          dirty: const Value(true),
        ),
      );

  /// Soft-deletes the image of [transactionId] (synced like other rows).
  Future<void> deleteImage(String transactionId) =>
      (_db.update(_db.transactionImages)..where(
            (t) =>
                t.transactionId.equals(transactionId) & t.deleted.equals(false),
          ))
          .write(
            TransactionImagesCompanion(
              deleted: const Value(true),
              updatedAt: Value(_clock()),
              dirty: const Value(true),
            ),
          );

  /// The amounts given to categories, per month (its first day) and label.
  Future<Map<DateTime, Map<String, int>>> loadBudget() async {
    final rows = await (_db.select(
      _db.budgetEntries,
    )..where((t) => t.deleted.equals(false))).get();
    final result = <DateTime, Map<String, int>>{};
    for (final row in rows) {
      final month = DateTime.parse('${row.month}-01');
      result.putIfAbsent(month, () => {})[row.category] = row.assignedCents;
    }
    return result;
  }

  /// Stores what categories are given in [month]. The id follows from month
  /// and category, so devices that set the same one agree on the row.
  Future<void> saveAssigned(DateTime month, Map<String, int> amounts) async {
    final now = _clock();
    final key = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    await _db.batch((batch) {
      batch.insertAllOnConflictUpdate(_db.budgetEntries, [
        for (final entry in amounts.entries)
          BudgetEntriesCompanion.insert(
            id: stableId('budget\u0000$key\u0000${entry.key}'),
            month: key,
            category: entry.key,
            assignedCents: entry.value,
            updatedAt: now,
            deleted: const Value(false),
            dirty: const Value(true),
          ),
      ]);
    });
  }

  /// The targets by category label.
  Future<Map<String, CategoryTarget>> loadTargets() async {
    final rows = await (_db.select(
      _db.categoryTargets,
    )..where((t) => t.deleted.equals(false))).get();
    return {
      for (final row in rows)
        // A cadence from a newer version is left alone.
        if (TargetCadence.values.asNameMap()[row.cadence] case final cadence?)
          row.category: CategoryTarget(
            amountCents: row.amountCents,
            cadence: cadence,
            refill: row.refill,
            due: row.due.isEmpty ? null : DateTime.parse('${row.due}-01'),
          ),
    };
  }

  /// Sets or removes (null) the target of [category]. The id follows from the
  /// category, so devices agree on the row.
  Future<void> saveTarget(String category, CategoryTarget? target) async {
    final id = stableId('target\u0000$category');
    if (target == null) {
      await (_db.update(
        _db.categoryTargets,
      )..where((t) => t.id.equals(id))).write(
        CategoryTargetsCompanion(
          deleted: const Value(true),
          updatedAt: Value(_clock()),
          dirty: const Value(true),
        ),
      );
      return;
    }
    final due = target.due;
    await _db
        .into(_db.categoryTargets)
        .insertOnConflictUpdate(
          CategoryTargetsCompanion.insert(
            id: id,
            category: category,
            amountCents: target.amountCents,
            cadence: target.cadence.name,
            refill: target.refill,
            due: due == null
                ? ''
                : '${due.year}-${due.month.toString().padLeft(2, '0')}',
            updatedAt: _clock(),
            deleted: const Value(false),
            dirty: const Value(true),
          ),
        );
  }

  /// The securities by ISIN.
  Future<Map<String, Security>> loadSecurities() async {
    final rows = await (_db.select(
      _db.investmentSecurities,
    )..where((t) => t.deleted.equals(false))).get();
    return {
      for (final row in rows)
        row.isin: Security(
          isin: row.isin,
          name: row.name,
          currency: row.currency,
          symbol: row.symbol,
        ),
    };
  }

  InvestmentSecuritiesCompanion _securityRow(Security security, int now) =>
      InvestmentSecuritiesCompanion.insert(
        id: stableId('security\u0000${security.isin}'),
        isin: security.isin,
        name: security.name,
        currency: security.currency,
        symbol: security.symbol,
        updatedAt: now,
        deleted: const Value(false),
        dirty: const Value(true),
      );

  Future<void> saveSecurity(Security security) => _db
      .into(_db.investmentSecurities)
      .insertOnConflictUpdate(_securityRow(security, _clock()));

  /// The trades, newest first.
  Future<List<Trade>> loadTrades() async {
    final rows =
        await (_db.select(_db.investmentTrades)
              ..where((t) => t.deleted.equals(false))
              ..orderBy([(t) => OrderingTerm.desc(t.date)]))
            .get();
    return [
      for (final row in rows)
        Trade(
          id: row.id,
          isin: row.isin,
          date: DateTime.parse(row.date),
          quantityMicro: row.quantityMicro,
          priceMicro: row.priceMicro,
          currency: row.currency,
          totalCents: row.totalCents,
          feeCents: row.feeCents,
        ),
    ];
  }

  /// Adds what a broker's file holds; rows already here stay as they are,
  /// but for a fee they were stored without.
  Future<void> addInvestments(
    List<Trade> trades,
    List<Security> securities,
  ) async {
    final now = _clock();
    await _db.batch((batch) {
      batch.insertAll(_db.investmentSecurities, [
        for (final security in securities) _securityRow(security, now),
      ], mode: InsertMode.insertOrIgnore);
      batch.insertAll(_db.investmentTrades, [
        for (final trade in trades)
          InvestmentTradesCompanion.insert(
            id: trade.id,
            isin: trade.isin,
            date: trade.date.toIso8601String().substring(0, 10),
            quantityMicro: trade.quantityMicro,
            priceMicro: trade.priceMicro,
            currency: trade.currency,
            totalCents: trade.totalCents,
            feeCents: Value(trade.feeCents),
            updatedAt: now,
          ),
      ], mode: InsertMode.insertOrIgnore);
      for (final trade in trades) {
        if (trade.feeCents == null) continue;
        batch.update(
          _db.investmentTrades,
          InvestmentTradesCompanion(
            feeCents: Value(trade.feeCents),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
          where: (t) => t.id.equals(trade.id) & t.feeCents.isNull(),
        );
      }
    });
  }

  Future<List<CashEntry>> loadCash() async {
    final rows = await (_db.select(
      _db.investmentCash,
    )..where((t) => t.deleted.equals(false))).get();
    return [
      for (final row in rows)
        // A kind from a newer version is left alone.
        if (CashKind.values.asNameMap()[row.kind] case final kind?)
          CashEntry(
            id: row.id,
            kind: kind,
            date: DateTime.parse(row.date),
            cents: row.cents,
            isin: row.isin,
          ),
    ];
  }

  /// Adds an account statement's rows; the balance is replaced unless the
  /// stored one is of a later day.
  Future<void> addCash(List<CashEntry> entries) async {
    final now = _clock();
    InvestmentCashCompanion row(CashEntry e) => InvestmentCashCompanion.insert(
      id: e.id,
      kind: e.kind.name,
      isin: e.isin,
      date: e.date.toIso8601String().substring(0, 10),
      cents: e.cents,
      updatedAt: now,
      deleted: const Value(false),
      dirty: const Value(true),
    );
    final stored = {for (final e in await loadCash()) e.id: e};
    await _db.batch((batch) {
      for (final entry in entries) {
        final old = stored[entry.id];
        if (old == null) {
          batch.insert(
            _db.investmentCash,
            row(entry),
            mode: InsertMode.insertOrIgnore,
          );
        } else if (entry.kind == CashKind.balance &&
            !entry.date.isBefore(old.date) &&
            (entry.date != old.date || entry.cents != old.cents)) {
          batch.insert(
            _db.investmentCash,
            row(entry),
            mode: InsertMode.insertOrReplace,
          );
        }
      }
    });
  }

  /// The investments page's settings shared by all devices, by key.
  Future<Map<String, String>> loadInvestmentSettings() async {
    final rows = await (_db.select(
      _db.investmentSettings,
    )..where((t) => t.deleted.equals(false))).get();
    return {for (final row in rows) row.key: row.value};
  }

  Future<void> saveInvestmentSetting(String key, String value) => _db
      .into(_db.investmentSettings)
      .insertOnConflictUpdate(
        InvestmentSettingsCompanion.insert(
          id: stableId('investment-setting\u0000$key'),
          key: key,
          value: value,
          updatedAt: _clock(),
          deleted: const Value(false),
          dirty: const Value(true),
        ),
      );

  static const _pricePrefix = 'prices:';
  static const _pricesFetchedKey = 'prices-fetched';

  /// The price histories last fetched on this device (not synced).
  Future<({Map<String, PriceSeries> prices, DateTime? fetched})>
  loadPrices() async {
    final rows = await (_db.select(
      _db.meta,
    )..where((t) => t.key.like('$_pricePrefix%'))).get();
    final fetched = await getMeta(_pricesFetchedKey);
    return (
      prices: {
        for (final row in rows)
          row.key.substring(_pricePrefix.length): decodeSeries(row.value),
      },
      fetched: fetched == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(int.parse(fetched)),
    );
  }

  Future<void> savePrices(String symbol, PriceSeries series) async {
    await _setMeta('$_pricePrefix$symbol', encodeSeries(series));
    await _setMeta(_pricesFetchedKey, '${_clock()}');
  }

  /// Loads the live scheduled transactions, soonest first.
  Future<List<ScheduledTransaction>> loadScheduled() async {
    await _loadEntities();
    final rows =
        await (_db.select(_db.scheduledTransactions)
              ..where((t) => t.deleted.equals(false))
              ..orderBy([(t) => OrderingTerm.asc(t.nextDate)]))
            .get();
    return [for (final row in rows) _scheduledToModel(row)];
  }

  /// Stores new or changed scheduled transactions and soft-deletes
  /// [deletedIds].
  Future<void> saveScheduled({
    Iterable<ScheduledTransaction> upserts = const [],
    Iterable<String> deletedIds = const [],
  }) async {
    if (!_entitiesLoaded) await _loadEntities();
    final now = _clock();
    try {
      await _db.transaction(() async {
        await _db.batch((batch) {
          for (final item in upserts) {
            final entities = _resolveEntities(
              batch,
              now,
              account: item.account,
              payee: item.payee,
              categoryGroup: item.categoryGroup,
              category: item.category,
            );
            batch.insertAllOnConflictUpdate(_db.scheduledTransactions, [
              ScheduledTransactionsCompanion.insert(
                id: item.id,
                accountId: entities.accountId,
                payeeId: Value(entities.payeeId),
                categoryId: Value(entities.categoryId),
                memo: item.memo,
                outflowCents: item.outflowCents,
                inflowCents: item.inflowCents,
                flag: item.flag,
                frequency: item.frequency.name,
                nextDate: _formatDate(item.nextDate),
                anchorDay: item.anchorDay,
                updatedAt: now,
                deleted: const Value(false),
                dirty: const Value(true),
              ),
            ]);
          }
          for (final id in deletedIds) {
            batch.update(
              _db.scheduledTransactions,
              ScheduledTransactionsCompanion(
                deleted: const Value(true),
                updatedAt: Value(now),
                dirty: const Value(true),
              ),
              where: (t) => t.id.equals(id),
            );
          }
        });
      });
    } catch (_) {
      await _loadEntities();
      rethrow;
    }
  }

  ScheduledTransaction _scheduledToModel(ScheduledTransactionRow row) {
    final category = row.categoryId == null
        ? null
        : _categoryById[row.categoryId];
    return ScheduledTransaction(
      id: row.id,
      account: _accountNames[row.accountId] ?? '',
      payee: row.payeeId == null ? '' : _payeeNames[row.payeeId] ?? '',
      category: category?.name ?? '',
      categoryGroup: category?.group ?? '',
      memo: row.memo,
      outflowCents: row.outflowCents,
      inflowCents: row.inflowCents,
      flag: row.flag,
      frequency: Frequency.parse(row.frequency),
      nextDate: DateTime.parse(row.nextDate),
      anchorDay: row.anchorDay,
    );
  }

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
      splitId: row.splitId,
      bankRef: row.bankRef,
    );
  }

  /// The ids of the account, payee and category named by a transaction,
  /// queueing the entities that are new.
  ({String accountId, String? payeeId, String? categoryId}) _resolveEntities(
    Batch batch,
    int now, {
    required String account,
    required String payee,
    required String categoryGroup,
    required String category,
  }) {
    final accountId = _accountIds.putIfAbsent(account, () {
      final id = stableId('account\u0000$account');
      _accountNames[id] = account;
      batch.insert(
        _db.accounts,
        AccountsCompanion.insert(id: id, name: account, updatedAt: now),
        mode: InsertMode.insertOrIgnore,
      );
      return id;
    });
    String? payeeId;
    if (payee.isNotEmpty) {
      payeeId = _payeeIds.putIfAbsent(payee, () {
        final id = stableId('payee\u0000$payee');
        _payeeNames[id] = payee;
        batch.insert(
          _db.payees,
          PayeesCompanion.insert(id: id, name: payee, updatedAt: now),
          mode: InsertMode.insertOrIgnore,
        );
        return id;
      });
    }
    final categoryId = _resolveCategory(batch, now, categoryGroup, category);
    return (accountId: accountId, payeeId: payeeId, categoryId: categoryId);
  }

  /// The id of the category [name] in [group] (null when both are empty),
  /// queueing it and its group when new.
  String? _resolveCategory(Batch batch, int now, String group, String name) {
    if (group.isEmpty && name.isEmpty) return null;
    return _categoryIds.putIfAbsent(_categoryKey(group, name), () {
      String? groupId;
      if (group.isNotEmpty) {
        groupId = _groupIds.putIfAbsent(group, () {
          final id = stableId('category-group\u0000$group');
          batch.insert(
            _db.categoryGroups,
            CategoryGroupsCompanion.insert(id: id, name: group, updatedAt: now),
            mode: InsertMode.insertOrIgnore,
          );
          return id;
        });
      }
      final id = stableId('category\u0000$group\u0000$name');
      _categoryById[id] = (group: group, name: name);
      batch.insert(
        _db.categories,
        CategoriesCompanion.insert(
          id: id,
          groupId: Value(groupId),
          name: name,
          updatedAt: now,
        ),
        mode: InsertMode.insertOrIgnore,
      );
      return id;
    });
  }

  /// Stores a category before any transaction uses it.
  Future<void> addCategory(String group, String name) async {
    if (!_entitiesLoaded) await _loadEntities();
    final now = _clock();
    try {
      await _db.batch((batch) {
        _resolveCategory(batch, now, group, name);
      });
    } catch (_) {
      await _loadEntities();
      rethrow;
    }
  }

  /// `Group: Name` of the stored categories to offer: those never used and
  /// those in use. One left only on deleted rows (e.g. renamed in YNAB) is
  /// left out.
  Future<List<String>> loadCategories() async {
    final rows = await _db
        .customSelect(
          'SELECT g.name AS group_name, c.name AS name FROM categories c '
          'JOIN category_groups g ON g.id = c.group_id '
          'WHERE c.deleted = 0 AND g.deleted = 0 AND ('
          'NOT EXISTS (SELECT 1 FROM transactions t WHERE t.category_id = c.id) '
          'OR EXISTS (SELECT 1 FROM transactions t '
          'WHERE t.category_id = c.id AND t.deleted = 0))',
        )
        .get();
    return [
      for (final row in rows)
        '${row.read<String>('group_name')}: ${row.read<String>('name')}',
    ];
  }

  /// Adds [transaction] (and any entity it names for the first time).
  void _queueTransaction(Batch batch, Transaction transaction, int now) {
    final entities = _resolveEntities(
      batch,
      now,
      account: transaction.account,
      payee: transaction.payee,
      categoryGroup: transaction.categoryGroup,
      category: transaction.category,
    );
    final accountId = entities.accountId;
    final payeeId = entities.payeeId;
    final categoryId = entities.categoryId;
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
        splitId: Value(transaction.splitId),
        bankRef: Value(transaction.bankRef),
        updatedAt: now,
        deleted: const Value(false),
        dirty: const Value(true),
      ),
    ]);
  }

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
