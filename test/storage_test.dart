import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/models.dart';
import 'package:monofile/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Stage-1 storage integration tests (sqflite FFI): the data-safety
/// core (snapshot/migrate/embedded/prune) previously had zero coverage.
void main() {
  late MonofileStore store;
  late Directory tmp;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = await Directory.systemTemp.createTemp('monofile-test-');
    store = MonofileStore()..debugSetRoot(tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  AppMeta meta(String id) => AppMeta(
    uuid: id,
    name: 'T$id',
    format: 'html',
    source: 'test',
    contentHash: '0',
    createdAt: DateTime(2026),
    lastOpenedAt: DateTime(2026),
  );

  Manifest manifestV1() => Manifest(
    id: 'com.test.t',
    name: 'T',
    schemaVersion: 1,
    migrations: const [
      Migration(1, 'CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT);'),
    ],
  );

  Future<void> seed(MonofileStore s, AppMeta a) async {
    await s.installFreshDb(a, manifestV1(), null, 0);
    final db = await s.dbFor(a);
    await db.insert('items', {'name': 'one'});
  }

  test(
    'installFreshDb + snapshot integrity + apply-on-copy migration',
    () async {
      final a = meta('11111111-1111-4111-8111-111111111111');
      await seed(store, a);
      await store.codeFile(a).writeAsString('<html></html>');
      final snap = await store.takeSnapshot(a, 'preupgrade');
      expect(await snap.exists(), isTrue);
      expect(await store.fileIntegrityProblems(snap), isEmpty);

      final copy = File('${tmp.path}/migrated-copy.db');
      final problems = await store.applyMigrationsToCopy(snap, const [
        Migration(2, 'ALTER TABLE items ADD COLUMN tag TEXT;'),
      ], copy);
      expect(problems, isEmpty);
      expect(await copy.exists(), isTrue);
      final db = await store.dbFor(a); // reopen live (snapshot closed it)
      final cols = await db.rawQuery('PRAGMA table_info(items)');
      expect(cols.map((c) => c['name']), contains('name')); // live untouched
      expect(cols.map((c) => c['name']), isNot(contains('tag')));
      await store.closeDb(a.uuid);
      expect(copy.existsSync(), isTrue);
      // T9-02: the migrated COPY must actually carry the data + column
      // (the former test only asserted existence, so a no-op migration
      // passed green).
      final copyDb = await databaseFactory.openDatabase(copy.path);
      try {
        final copyCols = await copyDb.rawQuery('PRAGMA table_info(items)');
        expect(copyCols.map((c) => c['name']), containsAll(['name', 'tag']));
        final rows = await copyDb.rawQuery('SELECT name FROM items');
        expect(rows.single['name'], 'one'); // seeded row survived migration
      } finally {
        await copyDb.close();
      }
    },
  );

  test('multi-statement migration applies every statement (DS7-02)', () async {
    final a = meta('77777777-7777-4777-8777-777777777777');
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    final snap = await store.takeSnapshot(a, 'preupgrade');
    final copy = File('${tmp.path}/multi-copy.db');
    final problems = await store.applyMigrationsToCopy(snap, const [
      Migration(
        2,
        'ALTER TABLE items ADD COLUMN tag TEXT; INSERT INTO items(name, tag) VALUES(\'two\', \'x\'); CREATE INDEX idx_items_name ON items(name);',
      ),
    ], copy);
    expect(problems, isEmpty);
    final copyDb = await databaseFactory.openDatabase(copy.path);
    try {
      final rows = await copyDb.rawQuery(
        'SELECT name, tag FROM items ORDER BY id',
      );
      expect(rows, hasLength(2));
      expect(rows[1]['tag'], 'x');
    } finally {
      await copyDb.close();
    }
  });

  test('trigger-body migration applies as one statement (DS7-02)', () async {
    final a = meta('88888888-8888-4888-8888-888888888888');
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    final snap = await store.takeSnapshot(a, 'preupgrade');
    final copy = File('${tmp.path}/trig-copy.db');
    final problems = await store.applyMigrationsToCopy(snap, const [
      Migration(
        2,
        'CREATE TRIGGER trg AFTER INSERT ON items BEGIN UPDATE items SET tag = \'t\' WHERE id = NEW.id; SELECT 1; END; ALTER TABLE items ADD COLUMN tag TEXT;',
      ),
    ], copy);
    expect(problems, isEmpty);
    final copyDb = await databaseFactory.openDatabase(copy.path);
    try {
      final trigs = await copyDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='trigger'",
      );
      expect(trigs.single['name'], 'trg');
    } finally {
      await copyDb.close();
    }
  });

  test('renameApp persists name only; appSizes buckets (lens 8)', () async {
    final a = meta('dddddddd-dddd-4ddd-8ddd-dddddddddddd');
    store.apps.add(a);
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    await store.renameApp(a, 'Renamed App');
    final sizes = await store.appSizes(a);
    expect(sizes.codeBytes, greaterThan(0));
    expect(sizes.dbBytes, greaterThan(0));
    expect(
      sizes.totalBytes,
      sizes.codeBytes +
          sizes.dbBytes +
          sizes.walBytes +
          sizes.shmBytes +
          sizes.thumbBytes +
          sizes.snapshotsBytes +
          sizes.historyBytes,
    );
    final j = await File('${tmp.path}/library.json').readAsString();
    expect(j, contains('Renamed App'));
  });

  test(
    'schema dump is typed (FK/index/view) and excludes _monofile_kv (P6-01)',
    () async {
      final a = meta('cccccccc-cccc-4ccc-8ccc-cccccccccccc');
      await seed(store, a);
      await store.codeFile(a).writeAsString('<html></html>');
      final db = await store.dbFor(a);
      await store.ensureKvTable(db);
      await db.execute(
        'CREATE TABLE assets (id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL REFERENCES items(id), label TEXT DEFAULT \'x\');',
      );
      await db.execute('CREATE INDEX idx_assets_item ON assets(item_id);');
      await db.execute('CREATE VIEW v_names AS SELECT name FROM items;');
      final dump = await store.schemaAndRows(a, includeRows: true);
      expect(
        dump.schema,
        contains('TABLE items (id INTEGER PRIMARY KEY, name TEXT'),
      );
      expect(
        dump.schema,
        contains(
          'TABLE assets (id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL',
        ),
      );
      expect(
        dump.schema,
        contains('FOREIGN KEY (item_id) REFERENCES items(id)'),
      );
      expect(dump.schema, contains('INDEX idx_assets_item'));
      expect(dump.schema, contains('VIEW v_names'));
      expect(dump.schema, isNot(contains('_monofile_kv')));
      expect(dump.rows, isNot(contains('_monofile_kv')));
    },
  );

  test(
    'reconcile rolls back interrupted upgrade and clears journal (DS7-05)',
    () async {
      final a = meta('99999999-9999-4999-8999-999999999999');
      store.apps.add(a);
      await seed(store, a);
      await store.codeFile(a).writeAsString('<html>v1</html>');
      final snap = await store.takeSnapshot(a, 'preupgrade');
      await store.writeUpgradeIntent(a, snap.path);
      // Simulate a half-applied upgrade: extra row + new code, then "kill".
      final db = await store.dbFor(a);
      await db.insert('items', {'name': 'two'});
      await store.closeDb(a.uuid);
      await store.codeFile(a).writeAsString('<html>v2</html>');
      await store.reconcileUpgradeIntents();
      expect(await store.intentFile(a).exists(), isFalse); // cleared on success
      expect(await store.codeFile(a).readAsString(), contains('v1'));
      final db2 = await store.dbFor(a);
      final rows = await db2.rawQuery('SELECT name FROM items');
      expect(rows.map((r) => r['name']), ['one']);
    },
  );

  test('reconcile KEEPS journal when snapshot is missing (DS7-05)', () async {
    final a = meta('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
    store.apps.add(a);
    await seed(store, a);
    await store.writeUpgradeIntent(a, '${tmp.path}/nope.db');
    await store.reconcileUpgradeIntents();
    expect(await store.intentFile(a).exists(), isTrue); // retained
    final rows = await (await store.dbFor(
      a,
    )).rawQuery('SELECT name FROM items');
    expect(rows.single['name'], 'one'); // live DB untouched
  });

  test('reconcile KEEPS journal on truncated intent JSON (DS7-05)', () async {
    final a = meta('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
    store.apps.add(a);
    await store.appDir(a.uuid).create(recursive: true);
    await store.intentFile(a).writeAsString('{oops truncated');
    await store.reconcileUpgradeIntents();
    expect(await store.intentFile(a).exists(), isTrue);
  });

  test('applyMigrationsToCopy FK violation refuses and deletes copy', () async {
    final a = meta('22222222-2222-4222-8222-222222222222');
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    final snap = await store.takeSnapshot(a, 'preupgrade');
    final copy = File('${tmp.path}/bad-copy.db');
    final problems = await store.applyMigrationsToCopy(snap, const [
      Migration(
        2,
        'CREATE TABLE c(id INTEGER PRIMARY KEY, pid INTEGER REFERENCES items(id)); INSERT INTO c VALUES(1,999);',
      ),
    ], copy);
    expect(problems, isNotEmpty);
    expect(await copy.exists(), isFalse);
  });

  test('installFreshDb rejects non-database embedded bytes', () async {
    final a = meta('33333333-3333-4333-8333-333333333333');
    final junk = Uint8List.fromList('definitely not sqlite......'.codeUnits);
    expect(
      () => store.installFreshDb(a, null, junk, 0),
      throwsA(isA<FormatException>()),
    );
  });

  test('embedded export roundtrips rows and schema', () async {
    final src = meta('44444444-4444-4444-8444-444444444444');
    await seed(store, src);
    await store.dbFor(src);
    await store.closeDb(src.uuid);
    final bytes = await store.dbFile(src).readAsBytes();

    final dst = meta('55555555-5555-4555-8555-555555555555');
    await store.installFreshDb(dst, manifestV1(), bytes, 1);
    expect(dst.schemaVersion, 1);
    final db2 = await store.dbFor(dst);
    final rows = await db2.rawQuery('SELECT name FROM items');
    expect(rows.single['name'], 'one');
  });

  test(
    'prune keeps newest preupgrade even past 90 days, prunes older',
    () async {
      final a = meta('66666666-6666-4666-8666-666666666666');
      final dir = store.snapshotsDir(a);
      await dir.create(recursive: true);
      final old = File('${dir.path}/preupgrade-1000000000000-v1.db');
      final newer = File('${dir.path}/preupgrade-2000000000000-v1.db');
      await old.writeAsBytes(const [0]);
      await newer.writeAsBytes(const [0]);
      final longAgo = DateTime.now().subtract(const Duration(days: 120));
      await old.setLastModified(longAgo);
      await newer.setLastModified(longAgo);
      await store.pruneSnapshots(a);
      expect(await newer.exists(), isTrue); // newest always kept (D64)
      expect(await old.exists(), isFalse); // aged out
    },
  );
}
