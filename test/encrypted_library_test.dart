// Move bundle (rev2) roundtrip, auth, and plan tests. Fixtures are
// tiny on purpose: the format is streaming, so correctness does not
// need a large library, and low test KDF iterations keep the suite
// fast (production defaults stay at 600000, recorded in the header).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/encrypted_backup.dart';
import 'package:monofile/encrypted_library.dart';
import 'package:monofile/models.dart';
import 'package:monofile/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = await Directory.systemTemp.createTemp('monofile-move-test-');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Manifest manifestV1(String id) => Manifest(
    id: id,
    name: 'T',
    schemaVersion: 1,
    migrations: const [
      Migration(1, 'CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT);'),
    ],
  );

  Future<AppMeta> seedApp(
    MonofileStore s,
    String uuid,
    String manifestId,
    String row,
  ) async {
    final a = AppMeta(
      uuid: uuid,
      name: 'App-$manifestId',
      format: 'html',
      source: 'test',
      contentHash: '0',
      manifestId: manifestId,
      schemaVersion: 1,
      createdAt: DateTime(2026),
      lastOpenedAt: DateTime(2026),
    );
    await s.installFreshDb(a, manifestV1(manifestId), null, 0);
    final db = await s.dbFor(a);
    await db.insert('items', {'name': row});
    await s
        .codeFile(a)
        .writeAsString(
          '<!-- Monofile-Builder: 1\nApp-Id: $manifestId\nApp-Version: 1.0\n'
          'Schema-Version: 1\n-->\n<html><body>$row</body></html>',
        );
    s.apps.add(a);
    await s.save();
    return a;
  }

  Future<MonofileStore> freshStore(String name) async {
    final dir = Directory('${tmp.path}/$name');
    await dir.create(recursive: true);
    final s = MonofileStore()..debugSetRoot(dir);
    return s;
  }

  test('bundle roundtrip: create, decrypt, plan, apply, data intact', () async {
    final src = await freshStore('src');
    final a = await seedApp(
      src,
      '11111111-1111-4111-8111-111111111111',
      'com.test.one',
      'one-row',
    );
    final b = await seedApp(
      src,
      '22222222-2222-4222-8222-222222222222',
      'com.test.two',
      'two-row',
    );
    expect(src.apps.length, 2);

    final bundle = File('${tmp.path}/library.monofilelib');
    final count = await createLibraryBundle(
      src,
      password: 'correct horse',
      output: bundle,
      iterations: 1000,
    );
    expect(count, 2);
    expect(await bundle.length(), greaterThan(1000));

    final staging = Directory('${tmp.path}/staging');
    final plain = await decryptLibraryBundle(
      bundle,
      password: 'correct horse',
      stagingDir: staging,
    );
    final (manifest, payloadStart) = await readLibraryPlainManifest(plain);
    expect(manifest.apps.length, 2);

    final dst = await freshStore('dst');
    final plan = planLibraryMove(dst.apps, manifest);
    expect(plan.map((p) => p.action), [
      MoveAction.installNew,
      MoveAction.installNew,
    ]);

    final (moved, failures) = await applyLibraryMove(
      dst,
      plainFile: plain,
      manifest: manifest,
      payloadStart: payloadStart,
      plan: plan,
    );
    expect(failures, isEmpty);
    expect(moved, 2);
    expect(dst.apps.length, 2);
    for (final meta in [a, b]) {
      final landed = dst.apps.firstWhere((x) => x.uuid == meta.uuid);
      final db = await dst.dbFor(landed);
      final rows = await db.query('items');
      expect(rows.single['name'], contains('-row'));
    }
  });

  test('wrong password and tampered bytes both fail closed', () async {
    final src = await freshStore('src2');
    await seedApp(
      src,
      '33333333-3333-4333-8333-333333333333',
      'com.test.three',
      'three-row',
    );
    final bundle = File('${tmp.path}/lib2.monofilelib');
    await createLibraryBundle(
      src,
      password: 'right password',
      output: bundle,
      iterations: 1000,
    );
    final staging = Directory('${tmp.path}/staging2');
    await expectLater(
      decryptLibraryBundle(
        bundle,
        password: 'wrong password',
        stagingDir: staging,
      ),
      throwsA(isA<BakAuthException>()),
    );

    final bytes = await bundle.readAsBytes();
    final tampered = Uint8List.fromList(bytes);
    tampered[tampered.length ~/ 2] ^= 0xFF;
    final damaged = File('${tmp.path}/damaged.monofilelib');
    await damaged.writeAsBytes(tampered);
    await expectLater(
      decryptLibraryBundle(
        damaged,
        password: 'right password',
        stagingDir: Directory('${tmp.path}/staging3'),
      ),
      throwsA(anyOf(isA<BakAuthException>(), isA<FormatException>())),
    );
  });

  test(
    'plan: same manifest id on another uuid forks, same uuid replaces',
    () async {
      final manifest = LibraryManifest(
        createdAt: '2026-12-15T00:00:00Z',
        hostVersion: '1.5.0',
        apps: [
          LibraryBundleEntry(
            uuid: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            manifestId: 'com.test.one',
            name: 'App-com.test.one',
            version: '1.0',
            schemaVersion: 1,
            format: 'html',
            source: 'test',
            tags: const [],
            pinned: false,
            codeOffset: 0,
            codeLen: 0,
            codeSha256: '',
            dbOffset: 0,
            dbLen: 0,
            dbSha256: '',
            approvedPermissions: const [],
            approvedHosts: const [],
          ),
        ],
      );
      AppMeta existing(String uuid) => AppMeta(
        uuid: uuid,
        name: 'Existing',
        format: 'html',
        source: 'test',
        contentHash: '0',
        manifestId: 'com.test.one',
        schemaVersion: 1,
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
      );

      final forkPlan = planLibraryMove([
        existing('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
      ], manifest);
      expect(forkPlan.single.action, MoveAction.forkCopy);

      final replacePlan = planLibraryMove([
        existing('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
      ], manifest);
      expect(replacePlan.single.action, MoveAction.replace);
    },
  );
}
