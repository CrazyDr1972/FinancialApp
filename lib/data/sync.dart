import 'package:drift/drift.dart';

import 'database.dart';
import 'finance_repository.dart';

/// A row as sent to and received from the server: SQL column names
/// (`updated_at`, `account_id`, …) to JSON values.
typedef SyncRow = Map<String, Object?>;

/// The server side of sync. Implemented with Supabase; tests use a fake.
abstract class SyncRemote {
  /// Stores [rows] in [table], identified by their [key] column. The server
  /// keeps, per row, the version with the newer `updated_at` (last writer
  /// wins); on a tie the newest push.
  Future<void> push(String table, String key, List<SyncRow> rows);

  /// Up to [limit] rows of [table] changed after [cursor], in change order.
  /// Each row carries its change number in `seq`, the next cursor.
  Future<List<SyncRow>> pull(String table, int cursor, int limit);

  /// Stores the image of a transaction, replacing any earlier one.
  Future<void> uploadImage(String transactionId, Uint8List bytes);

  /// The stored image of a transaction, or null if there is none.
  Future<Uint8List?> downloadImage(String transactionId);

  Future<void> deleteImage(String transactionId);
}

typedef SyncResult = ({int pushed, int pulled});

/// The server has no such table (`supabase/schema.sql` was not run since the
/// table was added).
class MissingTableException implements Exception {
  const MissingTableException(this.table);

  final String table;

  @override
  String toString() => 'Λείπει ο πίνακας «$table» στον διακομιστή.';
}

/// Exchanges changes between the local database and a [SyncRemote].
///
/// Every device keeps the whole data set. Local writes mark rows `dirty`;
/// [sync] sends those, then fetches what other devices changed since the
/// last time (a cursor per table). A row from the server replaces the local
/// one unless the local one has unsent changes that are newer.
///
/// Image bytes travel separately ([SyncRemote.uploadImage]); the
/// `transaction_images` rows carry only which transaction, when and whether
/// deleted. Bytes are uploaded before their row, so a device that sees the
/// row can download them.
class SyncEngine {
  SyncEngine(
    this._db,
    this._remote, {
    this.pageSize = 500,
    this.imagePageSize = 20,
  });

  final AppDatabase _db;
  final SyncRemote _remote;
  final int pageSize;

  /// Images are large: fewer per round, to bound memory.
  final int imagePageSize;

  static const _images = 'transaction_images';

  /// Synced tables, parents before children (foreign keys).
  static const tables = [
    'accounts',
    'category_groups',
    'categories',
    'payees',
    'transactions',
    _images,
    'scheduled_transactions',
    'budget_entries',
    'category_targets',
    'investment_securities',
    'investment_trades',
    'investment_cash',
    'investment_settings',
  ];

  /// Tables a server may not have yet: the rest syncs without them, and
  /// their changes stay unsent until they exist.
  static const _optional = {
    'budget_entries',
    'category_targets',
    'investment_securities',
    'investment_trades',
    'investment_cash',
    'investment_settings',
  };

  /// The optional tables the last [sync] found missing.
  final missingTables = <String>{};

  static String cursorKey(String table) => 'sync-cursor:$table';

  Future<SyncResult> sync() async {
    var pushed = 0;
    var pulled = 0;
    missingTables.clear();
    for (final table in tables) {
      pushed += await _ifThere(table, _push);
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
      pulled += await _ifThere(table, _pull);
    }
    return (pushed: pushed, pulled: pulled);
  }

  Future<int> _ifThere(
    String table,
    Future<int> Function(String table) exchange,
  ) async {
    try {
      return await exchange(table);
    } on MissingTableException {
      if (!_optional.contains(table)) rethrow;
      missingTables.add(table);
      return 0;
    }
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
    final limit = name == _images ? imagePageSize : pageSize;
    var pushed = 0;
    while (true) {
      final rows = await _db
          .customSelect(
            'SELECT * FROM $name WHERE dirty = 1 LIMIT ?',
            variables: [Variable.withInt(limit)],
            readsFrom: {table},
          )
          .get();
      if (rows.isEmpty) return pushed;
      if (name == _images) {
        for (final row in rows) {
          final id = row.data[key] as String;
          if (row.data['deleted'] == 1) {
            await _remote.deleteImage(id);
          } else {
            await _remote.uploadImage(id, row.data['bytes'] as Uint8List);
          }
        }
      }
      await _remote.push(name, key, [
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

  /// The row as the server stores it: blobs (image bytes) go separately.
  SyncRow _toRemote(TableInfo table, Map<String, Object?> data) => {
    for (final column in _columns(table))
      if (column.type != DriftSqlType.blob)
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
      var rows = await _remote.pull(name, cursor, pageSize);
      if (rows.isEmpty) return applied;
      final lastSeq = (rows.last['seq'] as num).toInt();
      if (name == _images) rows = await _withImageBytes(table, key, rows);
      await _db.transaction(() async {
        for (final row in rows) {
          applied += await _db.customUpdate(
            upsert,
            variables: [
              for (final column in columns) _variable(column, row[column.name]),
            ],
            updates: {table},
          );
        }
        cursor = lastSeq;
        await _db
            .into(_db.meta)
            .insertOnConflictUpdate(
              MetaCompanion.insert(key: cursorKey, value: '$cursor'),
            );
      });
      if (rows.length < pageSize) return applied;
    }
  }

  /// The pulled image rows that will replace the local ones, with their
  /// bytes downloaded (empty for deleted images). Rows the local data
  /// already matches, or that lose to newer unsent local changes, are
  /// dropped without a download; the upsert re-checks the same rule.
  Future<List<SyncRow>> _withImageBytes(
    TableInfo table,
    String key,
    List<SyncRow> rows,
  ) async {
    final result = <SyncRow>[];
    for (final row in rows) {
      final id = row[key] as String;
      final updatedAt = (row['updated_at'] as num).toInt();
      final deleted = row['deleted'] == true;
      final local = await _db
          .customSelect(
            'SELECT updated_at, deleted, dirty FROM ${table.actualTableName} '
            'WHERE $key = ?',
            variables: [Variable(id)],
            readsFrom: {table},
          )
          .getSingleOrNull();
      if (local != null) {
        final localUpdatedAt = local.read<int>('updated_at');
        final localDeleted = local.read<bool>('deleted');
        final unsent = local.read<bool>('dirty');
        final newer = updatedAt > localUpdatedAt;
        final differs = updatedAt != localUpdatedAt || deleted != localDeleted;
        if (!newer && (unsent || !differs)) continue;
      }
      final Uint8List? bytes = deleted
          ? Uint8List(0)
          : await _remote.downloadImage(id);
      // Gone already (replaced or deleted since): a later row brings it.
      if (bytes == null) continue;
      result.add({...row, 'bytes': bytes});
    }
    return result;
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
