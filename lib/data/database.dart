import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

// Every synced table carries the same bookkeeping columns:
// - `id`: UUID created on the device that made the record;
// - `updatedAt`: milliseconds since epoch of the last local change;
// - `deleted`: soft-delete marker, so deletions can be synced;
// - `dirty`: changed here and not yet sent to the server. Every local write
//   sets it (new rows by default, updates explicitly); sync clears it.

@DataClassName('AccountRow')
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryGroupRow')
class CategoryGroups extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryRow')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get groupId => text().nullable().references(CategoryGroups, #id)();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PayeeRow')
class Payees extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TransactionRow')
@TableIndex(name: 'transactions_account', columns: {#accountId})
@TableIndex(name: 'transactions_updated', columns: {#updatedAt})
class Transactions extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().references(Accounts, #id)();

  /// Calendar date as `yyyy-MM-dd` (no time zone).
  TextColumn get date => text()();
  TextColumn get payeeId => text().nullable().references(Payees, #id)();
  TextColumn get categoryId => text().nullable().references(Categories, #id)();
  TextColumn get memo => text()();
  IntColumn get outflowCents => integer()();
  IntColumn get inflowCents => integer()();
  TextColumn get cleared => text()();
  TextColumn get flag => text()();
  TextColumn get transferLinkId => text().nullable()();

  /// Groups the parts of a split transaction (null when not part of one).
  TextColumn get splitId => text().nullable()();

  /// The bank's reference number of a line imported from a bank file.
  TextColumn get bankRef => text().nullable()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A transaction waiting to be entered, optionally repeating (see
/// `ScheduledTransaction`). Entering one creates a normal transaction.
@DataClassName('ScheduledTransactionRow')
class ScheduledTransactions extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().references(Accounts, #id)();
  TextColumn get payeeId => text().nullable().references(Payees, #id)();
  TextColumn get categoryId => text().nullable().references(Categories, #id)();
  TextColumn get memo => text()();
  IntColumn get outflowCents => integer()();
  IntColumn get inflowCents => integer()();
  TextColumn get flag => text()();

  /// A `Frequency` name.
  TextColumn get frequency => text()();

  /// The next due date as `yyyy-MM-dd`.
  TextColumn get nextDate => text()();
  IntColumn get anchorDay => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TransactionImageRow')
class TransactionImages extends Table {
  TextColumn get transactionId => text().references(Transactions, #id)();
  BlobColumn get bytes => blob()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {transactionId};
}

/// The money given to a category in a month. The category is kept by its
/// `Group: Name` label, which also covers the card payment categories.
@DataClassName('BudgetEntryRow')
class BudgetEntries extends Table {
  TextColumn get id => text()();

  /// `yyyy-MM`.
  TextColumn get month => text()();
  TextColumn get category => text()();
  IntColumn get assignedCents => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// What a category should get (see `CategoryTarget`), one row per category
/// label.
@DataClassName('CategoryTargetRow')
class CategoryTargets extends Table {
  TextColumn get id => text()();
  TextColumn get category => text()();
  IntColumn get amountCents => integer()();

  /// A `TargetCadence` name.
  TextColumn get cadence => text()();
  BoolColumn get refill => boolean()();

  /// `yyyy-MM`, empty when monthly.
  TextColumn get due => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A security bought through a broker (see `Security`), one row per ISIN.
@DataClassName('SecurityRow')
class InvestmentSecurities extends Table {
  TextColumn get id => text()();
  TextColumn get isin => text()();
  TextColumn get name => text()();
  TextColumn get currency => text()();
  TextColumn get symbol => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A purchase or sale of a security (see `Trade`).
@DataClassName('TradeRow')
class InvestmentTrades extends Table {
  TextColumn get id => text()();
  TextColumn get isin => text()();

  /// `yyyy-MM-dd`.
  TextColumn get date => text()();
  IntColumn get quantityMicro => integer()();
  IntColumn get priceMicro => integer()();
  TextColumn get currency => text()();
  IntColumn get totalCents => integer()();

  /// Nullable, so that a server without the column can still be read.
  IntColumn get feeCents => integer().nullable()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A deposit, distribution, tax or fee of the broker's account, and its cash
/// balance (see `CashEntry`).
@DataClassName('InvestmentCashRow')
class InvestmentCash extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get isin => text()();

  /// `yyyy-MM-dd`.
  TextColumn get date => text()();
  IntColumn get cents => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A setting of the investments page that all devices share (the account
/// kept at the portfolio's value, the target allocation, the classes of the
/// ETFs), one row per key.
@DataClassName('InvestmentSettingRow')
class InvestmentSettings extends Table {
  /// From the key, so devices agree on it.
  TextColumn get id => text()();
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Local key/value settings that are not synced (e.g. import timestamps).
@DataClassName('MetaRow')
class Meta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    Accounts,
    CategoryGroups,
    Categories,
    Payees,
    Transactions,
    TransactionImages,
    ScheduledTransactions,
    BudgetEntries,
    CategoryTargets,
    InvestmentSecurities,
    InvestmentTrades,
    InvestmentCash,
    InvestmentSettings,
    Meta,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the on-device database in the app's support directory
  /// (on Windows: `%APPDATA%\<company>\financial_app`).
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'financial_app',
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
    ),
  );

  @override
  int get schemaVersion => 11;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // Existing rows have never been sent: they start out dirty.
        await m.addColumn(accounts, accounts.dirty);
        await m.addColumn(categoryGroups, categoryGroups.dirty);
        await m.addColumn(categories, categories.dirty);
        await m.addColumn(payees, payees.dirty);
        await m.addColumn(transactions, transactions.dirty);
        await m.addColumn(transactionImages, transactionImages.dirty);
      }
      if (from < 3) {
        await m.createTable(scheduledTransactions);
      }
      if (from < 4) {
        // Existing splits get their id when the transactions are first read
        // (see `assignMissingSplitIds`).
        await m.addColumn(transactions, transactions.splitId);
      }
      if (from < 5) {
        await m.addColumn(transactions, transactions.bankRef);
      }
      if (from < 6) {
        await m.createTable(budgetEntries);
      }
      if (from < 7) {
        await m.createTable(categoryTargets);
      }
      if (from < 8) {
        await m.createTable(investmentSecurities);
        await m.createTable(investmentTrades);
      }
      if (from == 8) {
        await m.addColumn(investmentTrades, investmentTrades.feeCents);
      }
      if (from < 10) {
        await m.createTable(investmentCash);
      }
      if (from < 11) {
        await m.createTable(investmentSettings);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
