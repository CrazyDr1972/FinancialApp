import 'package:drift/drift.dart';

import 'database.dart';
import 'finance_repository.dart';

/// A row as sent to and received from the server: SQL column names
/// (`updated_at`, `account_id`, …) to JSON values.
typedef SyncRow = Map<String, Object?>;

/// The server side of sync. Implemented with Supabase; tests use a fake.
abstract class SyncRemote {
  /// Stores [rows] in [table]. The server keeps, per row, the version with
  /// the newer `updated_at` (last writer wins); on a tie the newest push.
  Future<void> push(String table, List<SyncRow> rows);

  /// Up to [limit] rows of [table] changed after [cursor], in change order.
  /// Each row carries its change number in `seq`, the next cursor.
  Future<List<SyncRow>> pull(String table, int cursor, int limit);
}

typedef SyncResult = ({int pushed, int pulled});

/// Exchanges changes between the local database and a [SyncRemote].
///
/// Every device keeps the whole data set. Local writes mark rows `dirty`;
/// [sync] sends those, then fetches what other devices changed since the
/// last time (a cursor per table). A row from the server replaces the local
/// one unless the local one has unsent changes that are newer.
class SyncEngine {
  SyncEngine(this._db, this._remote, {this.pageSize = 500});

  final AppDatabase _db;
  final SyncRemote _remote;
  final int pageSize;

  /// Synced tables, parents before children (foreign keys).
  static const tables = [
    'accounts',
    'category_groups',
    'categories',
    'payees',
    'transactions',
  ];

  static String cursorKey(String table) => 'sync-cursor:$table';

  Future<SyncResult> sync() async {
    var pushed = 0;
    var pulled = 0;
    for (final table in tables) {
      pushed += await _push(table);
    }
    await _db
        .into(_db.meta)
        .insertOnConflictUpdate(
          MetaCompanion.insert(
            key: FinanceRepository.syncStartedKey,
            value: '${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
    for (final table in tables) {
      pulled += await _pull(table);
    }
    return (pushed: pushed, pulled: pulled);
  }

  TableInfo _table(String name) =>
      _db.allTables.firstWhere((t) => t.actualTableName == name);

  /// Synced columns of [table]: all but the local `dirty` flag.
  List<GeneratedColumn> _columns(TableInfo table) => [
    for (final column in table.$columns)
      if (column.name != 'dirty') column,
  ];

  String _primaryKey(TableInfo table) => table.$primaryKey.single.name;

  Future<int> _push(String name) async {
    final table = _table(name);
    final key = _primaryKey(table);
    var pushed = 0;
    while (true) {
      final rows = await _db
          .customSelect(
            'SELECT * FROM $name WHERE dirty = 1 LIMIT ?',
            variables: [Variable.withInt(pageSize)],
            readsFrom: {table},
          )
          .get();
      if (rows.isEmpty) return pushed;
      await _remote.push(name, [
        for (final row in rows) _toRemote(table, row.data),
      ]);
      // A row edited while the push was under way keeps its newer
      // updated_at, so it stays dirty and goes in the next round.
      await _db.transaction(() async {
        for (final row in rows) {
          await _db.customUpdate(
            'UPDATE $name SET dirty = 0 WHERE $key = ? AND updated_at = ?',
            variables: [
              Variable(row.data[key]),
              Variable(row.data['updated_at']),
            ],
            updates: {table},
          );
        }
      });
      pushed += rows.length;
    }
  }

  SyncRow _toRemote(TableInfo table, Map<String, Object?> data) => {
    for (final column in _columns(table))
      column.name: column.type == DriftSqlType.bool
          ? data[column.name] == 1
          : data[column.name],
  };

  Future<int> _pull(String name) async {
    final table = _table(name);
    final columns = _columns(table);
    final key = _primaryKey(table);
    final names = columns.map((c) => c.name).toList();
    final changed = [
      for (final column in names)
        if (column != key) '$name.$column IS NOT excluded.$column',
    ].join(' OR ');
    // Replace the local row when the server's is newer, or when the local
    // one has no unsent changes and differs (same timestamp, other device).
    final upsert =
        'INSERT INTO $name (${names.join(', ')}, dirty) '
        'VALUES (${List.filled(names.length, '?').join(', ')}, 0) '
        'ON CONFLICT($key) DO UPDATE SET '
        '${[for (final c in names) '$c = excluded.$c'].join(', ')}, dirty = 0 '
        'WHERE excluded.updated_at > $name.updated_at '
        'OR ($name.dirty = 0 AND ($changed))';
    final cursorKey = SyncEngine.cursorKey(name);
    var cursor = int.tryParse(await _meta(cursorKey) ?? '') ?? 0;
    var applied = 0;
    while (true) {
      final rows = await _remote.pull(name, cursor, pageSize);
      if (rows.isEmpty) return applied;
      await _db.transaction(() async {
        for (final row in rows) {
          applied += await _db.customUpdate(
            upsert,
            variables: [
              for (final column in columns) _variable(column, row[column.name]),
            ],
            updates: {table},
          );
          cursor = (row['seq'] as num).toInt();
        }
        await _db
            .into(_db.meta)
            .insertOnConflictUpdate(
              MetaCompanion.insert(key: cursorKey, value: '$cursor'),
            );
      });
      if (rows.length < pageSize) return applied;
    }
  }

  static Variable _variable(GeneratedColumn column, Object? value) =>
      switch (value) {
        null => const Variable(null),
        bool() => Variable.withBool(value),
        num() when column.type == DriftSqlType.int => Variable.withInt(
          value.toInt(),
        ),
        _ => Variable(value),
      };

  Future<String?> _meta(String key) async => (await (_db.select(
    _db.meta,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;
}
