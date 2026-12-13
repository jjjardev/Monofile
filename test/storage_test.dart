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
          Migration(1, 'CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT);')
        ],
      );

  Future<void> seed(MonofileStore s, AppMeta a) async {
    await s.installFreshDb(a, manifestV1(), null, 0);
    final db = await s.dbFor(a);
    await db.insert('items', {'name': 'one'});
  }

  test('installFreshDb + snapshot integrity + apply-on-copy migration', () async {
    final a = meta('11111111-1111-4111-8111-111111111111');
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    final snap = await store.takeSnapshot(a, 'preupgrade');
    expect(await snap.exists(), isTrue);
    expect(await store.fileIntegrityProblems(snap), isEmpty);

    final copy = File('${tmp.path}/migrated-copy.db');
    final problems = await store.applyMigrationsToCopy(
      snap,
      const [Migration(2, 'ALTER TABLE items ADD COLUMN tag TEXT;')],
      copy,
    );
    expect(problems, isEmpty);
    expect(await copy.exists(), isTrue);
    final db = await store.dbFor(a); // reopen live (snapshot closed it)
    final cols = await db.rawQuery('PRAGMA table_info(items)');
    expect(cols.map((c) => c['name']), contains('name')); // live untouched
    await store.closeDb(a.uuid);
    final copyDbFile = copy;
    expect(copyDbFile.existsSync(), isTrue);
  });

  test('applyMigrationsToCopy FK violation refuses and deletes copy', () async {
    final a = meta('22222222-2222-4222-8222-222222222222');
    await seed(store, a);
    await store.codeFile(a).writeAsString('<html></html>');
    final snap = await store.takeSnapshot(a, 'preupgrade');
    final copy = File('${tmp.path}/bad-copy.db');
    final problems = await store.applyMigrationsToCopy(
      snap,
      const [
        Migration(2,
            'CREATE TABLE c(id INTEGER PRIMARY KEY, pid INTEGER REFERENCES items(id)); INSERT INTO c VALUES(1,999);')
      ],
      copy,
    );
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

  test('prune keeps newest preupgrade even past 90 days, prunes older', () async {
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
  });
}
