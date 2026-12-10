import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

// Every synced table carries the same bookkeeping columns:
// - `id`: UUID created on the device that made the record;
// - `updatedAt`: milliseconds since epoch of the last local change;
// - `deleted`: soft-delete marker, so deletions can be synced later.

@DataClassName('AccountRow')
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryGroupRow')
class CategoryGroups extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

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

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PayeeRow')
class Payees extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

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
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TransactionImageRow')
class TransactionImages extends Table {
  TextColumn get transactionId => text().references(Transactions, #id)();
  BlobColumn get bytes => blob()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {transactionId};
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
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
