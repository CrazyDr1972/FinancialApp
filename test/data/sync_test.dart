import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/sync.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory server with the same rules as the Supabase one: last writer
/// wins by `updated_at`, and every stored change gets the next `seq`.
class FakeRemote implements SyncRemote {
  final tables = <String, Map<String, SyncRow>>{};
  final images = <String, Uint8List>{};
  var _seq = 0;
  int pushes = 0;
  int downloads = 0;

  /// Runs during the next push, to simulate an edit made meanwhile.
  Future<void> Function()? duringPush;

  /// Tables this server was not given.
  final missing = <String>{};

  @override
  Future<void> push(String table, String key, List<SyncRow> rows) async {
    if (missing.contains(table)) throw MissingTableException(table);
    pushes++;
    final hook = duringPush;
    duringPush = null;
    if (hook != null) await hook();
    final stored = tables.putIfAbsent(table, () => {});
    for (final row in rows) {
      final current = stored[row[key]];
      if (current != null &&
          (row['updated_at'] as int) < (current['updated_at'] as int)) {
        continue;
      }
      expect(row.containsKey('bytes'), isFalse, reason: 'bytes go apart');
      stored[row[key] as String] = {...row, 'seq': ++_seq};
    }
  }

  @override
  Future<List<SyncRow>> pull(String table, int cursor, int limit) async {
    if (missing.contains(table)) throw MissingTableException(table);
    final rows =
        (tables[table]?.values ?? const <SyncRow>[])
            .where((row) => (row['seq'] as int) > cursor)
            .toList()
          ..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
    return rows.take(limit).toList();
  }

  @override
  Future<void> uploadImage(String transactionId, Uint8List bytes) async =>
      images[transactionId] = bytes;

  @override
  Future<Uint8List?> downloadImage(String transactionId) async {
    downloads++;
    return images[transactionId];
  }

  @override
  Future<void> deleteImage(String transactionId) async =>
      images.remove(transactionId);
}

/// One device: its own database, repository and sync engine.
class Device {
  Device(FakeRemote remote, {int pageSize = 500})
    : db = AppDatabase(NativeDatabase.memory()) {
    repository = FinanceRepository(db, clock: () => now);
    engine = SyncEngine(db, remote, pageSize: pageSize);
  }

  final AppDatabase db;
  late final FinanceRepository repository;
  late final SyncEngine engine;
  int now = 1000;

  Future<SyncResult> sync() => engine.sync();
  Future<List<Transaction>> transactions() => repository.loadTransactions();
}

Transaction tx(String id, {String memo = '', String payee = 'Φούρνος'}) =>
    Transaction(
      id: id,
      account: 'Πορτοφόλι',
      flag: '',
      date: DateTime(2026, 9, 1),
      payee: payee,
      category: 'Τρόφιμα',
      categoryGroup: 'Καθημερινά',
      memo: memo,
      outflowCents: 240,
      inflowCents: 0,
      cleared: 'Cleared',
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeRemote remote;
  late Device desktop;
  late Device phone;

  setUp(() {
    remote = FakeRemote();
    desktop = Device(remote);
    phone = Device(remote);
  });

  tearDown(() async {
    await desktop.db.close();
    await phone.db.close();
  });

  test('a new device receives everything', () async {
    await desktop.repository.replaceAll([tx('a', memo: 'ψωμί'), tx('b')]);
    expect((await desktop.sync()).pushed, greaterThan(2));

    final result = await phone.sync();
    expect(result.pushed, 0);
    final received = await phone.transactions();
    expect(received.map((t) => t.id), unorderedEquals(['a', 'b']));
    final bread = received.firstWhere((t) => t.id == 'a');
    expect(bread.hasSameValues(tx('a', memo: 'ψωμί')), isTrue);
  });

  test('edits and deletions travel both ways', () async {
    await desktop.repository.replaceAll([tx('a'), tx('b')]);
    await desktop.sync();
    await phone.sync();

    phone.now = 2000;
    await phone.repository.saveChanges(
      upserts: [tx('a', memo: 'από κινητό', payee: 'Νέος')],
      deletedIds: ['b'],
    );
    await phone.sync();
    await desktop.sync();

    final onDesktop = await desktop.transactions();
    expect(onDesktop.single.memo, 'από κινητό');
    expect(onDesktop.single.payee, 'Νέος');
  });

  test('nothing more to send or apply once in step', () async {
    await desktop.repository.replaceAll([tx('a')]);
    await desktop.sync();
    await phone.sync();
    expect(await desktop.sync(), (pushed: 0, pulled: 0));
    expect(await phone.sync(), (pushed: 0, pulled: 0));
  });

  test('the later edit wins on every device', () async {
    await desktop.repository.replaceAll([tx('a')]);
    await desktop.sync();
    await phone.sync();

    // Both edit offline; the phone's edit is later but syncs first.
    desktop.now = 2000;
    await desktop.repository.saveChanges(upserts: [tx('a', memo: 'desktop')]);
    phone.now = 3000;
    await phone.repository.saveChanges(upserts: [tx('a', memo: 'phone')]);
    await phone.sync();
    await desktop.sync();
    await phone.sync();

    expect((await desktop.transactions()).single.memo, 'phone');
    expect((await phone.transactions()).single.memo, 'phone');
  });

  test('a newer local edit survives an older one from the server', () async {
    await desktop.repository.replaceAll([tx('a')]);
    await desktop.sync();
    await phone.sync();

    phone.now = 2000;
    await phone.repository.saveChanges(upserts: [tx('a', memo: 'old')]);
    await phone.sync();
    desktop.now = 3000;
    await desktop.repository.saveChanges(upserts: [tx('a', memo: 'new')]);
    await desktop.sync();

    expect((await desktop.transactions()).single.memo, 'new');
    await phone.sync();
    expect((await phone.transactions()).single.memo, 'new');
  });

  test('an edit made during a push is not lost', () async {
    await desktop.repository.replaceAll([tx('a')]);
    remote.duringPush = () async {
      desktop.now = 2000;
      await desktop.repository.saveChanges(upserts: [tx('a', memo: 'late')]);
    };
    await desktop.sync();
    await desktop.sync();
    await phone.sync();
    expect((await phone.transactions()).single.memo, 'late');
  });

  group('images', () {
    final photo = Uint8List.fromList([1, 2, 3]);
    final other = Uint8List.fromList([9, 9]);

    test('reach the other device and are downloaded once', () async {
      await desktop.repository.replaceAll([tx('a')]);
      await desktop.repository.saveImage('a', photo);
      await desktop.sync();
      expect(remote.images['a'], photo);

      await phone.sync();
      expect(await phone.repository.loadImages(), {'a': photo});
      expect(remote.downloads, 1);
      await phone.sync();
      await desktop.sync();
      expect(remote.downloads, 1, reason: 'nothing new to download');
    });

    test('a replaced image replaces it everywhere', () async {
      await desktop.repository.replaceAll([tx('a')]);
      await desktop.repository.saveImage('a', photo);
      await desktop.sync();
      await phone.sync();

      phone.now = 2000;
      await phone.repository.saveImage('a', other);
      await phone.sync();
      await desktop.sync();
      expect(await desktop.repository.loadImages(), {'a': other});
    });

    test('deleting the transaction deletes its image', () async {
      await desktop.repository.replaceAll([tx('a')]);
      await desktop.repository.saveImage('a', photo);
      await desktop.sync();
      await phone.sync();

      phone.now = 2000;
      await phone.repository.saveChanges(deletedIds: ['a']);
      await phone.sync();
      expect(remote.images, isEmpty);
      await desktop.sync();
      expect(await desktop.repository.loadImages(), isEmpty);
    });

    test('deleting only the image deletes it everywhere', () async {
      await desktop.repository.replaceAll([tx('a')]);
      await desktop.repository.saveImage('a', photo);
      await desktop.sync();
      await phone.sync();

      phone.now = 2000;
      await phone.repository.deleteImage('a');
      expect(await phone.repository.loadImages(), isEmpty);
      await phone.sync();
      expect(remote.images, isEmpty);
      await desktop.sync();
      expect(await desktop.repository.loadImages(), isEmpty);
      expect(await desktop.repository.loadTransactions(), hasLength(1));

      // A new image can be added again afterwards.
      phone.now = 3000;
      await phone.repository.saveImage('a', other);
      await phone.sync();
      await desktop.sync();
      expect(await desktop.repository.loadImages(), {'a': other});
    });

    test('a newer unsent local image is kept', () async {
      await desktop.repository.replaceAll([tx('a')]);
      await desktop.repository.saveImage('a', photo);
      await desktop.sync();
      await phone.sync();

      desktop.now = 2000;
      await desktop.repository.saveImage('a', other);
      await desktop.sync();
      phone.now = 3000;
      await phone.repository.saveImage('a', Uint8List.fromList([5]));
      final downloads = remote.downloads;
      await phone.sync();
      expect(remote.downloads, downloads, reason: 'older server copy skipped');
      expect(await phone.repository.loadImages(), {
        'a': Uint8List.fromList([5]),
      });
      await desktop.sync();
      expect(await desktop.repository.loadImages(), {
        'a': Uint8List.fromList([5]),
      });
    });
  });

  test('large sets travel in pages', () async {
    final paged = Device(remote, pageSize: 2);
    await desktop.repository.replaceAll([
      for (var i = 0; i < 7; i++) tx('t$i', memo: '$i'),
    ]);
    await desktop.sync();
    await paged.sync();
    expect(await paged.transactions(), hasLength(7));
    await paged.db.close();
  });

  test(
    'assigned amounts travel, waiting while the server lacks them',
    () async {
      final remote = FakeRemote()..missing.add('budget_entries');
      final a = Device(remote);
      final b = Device(remote);
      final month = DateTime(2027, 1);
      await a.repository.saveAssigned(month, {'Φαγητό: Σούπερ': 30000});

      await a.sync();
      expect(a.engine.missingTables, {'budget_entries'});

      remote.missing.clear();
      await a.sync();
      await b.sync();
      expect(a.engine.missingTables, isEmpty);
      expect(await b.repository.loadBudget(), {
        month: {'Φαγητό: Σούπερ': 30000},
      });

      b.now = 2000;
      await b.repository.saveAssigned(month, {'Φαγητό: Σούπερ': 25000});
      await b.sync();
      await a.sync();
      expect((await a.repository.loadBudget())[month], {
        'Φαγητό: Σούπερ': 25000,
      });
    },
  );
}
