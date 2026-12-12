import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// Host-side store: library metadata JSON + per-app directories
/// (code file, private SQLite db, snapshots). One writer connection per
/// app database is cached here (D4, D60).
class MonofileStore {
  Directory? _root;
  final List<AppMeta> apps = [];
  final Map<String, Database> _openDbs = {};

  Directory get root => _root!;
  File get _libraryFile => File('${root.path}/library.json');

  Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    _root = Directory('${docs.path}/monofile');
    await root.create(recursive: true);
    if (await _libraryFile.exists()) {
      try {
        final j = jsonDecode(await _libraryFile.readAsString());
        if (j is List) {
          apps
            ..clear()
            ..addAll(j
                .map((e) => AppMeta.fromJson((e as Map).cast<String, dynamic>()))
                .toList());
        }
      } catch (_) {
        apps.clear();
      }
    }
  }

  Future<void> save() async {
    await _libraryFile
        .writeAsString(jsonEncode(apps.map((a) => a.toJson()).toList()));
  }

  Directory appDir(String uuid) => Directory('${root.path}/$uuid');
  File codeFile(AppMeta a) => File('${appDir(a.uuid).path}/app.html');
  File dbFile(AppMeta a) => File('${appDir(a.uuid).path}/app.db');
  Directory snapshotsDir(AppMeta a) =>
      Directory('${appDir(a.uuid).path}/snapshots');

  Future<Database> dbFor(AppMeta a) async {
    final existing = _openDbs[a.uuid];
    if (existing != null && existing.isOpen) return existing;
    final db = await openDatabase(dbFile(a).path, singleInstance: false);
    _openDbs[a.uuid] = db;
    return db;
  }

  Future<void> closeDb(String uuid) async {
    final db = _openDbs.remove(uuid);
    if (db != null && db.isOpen) await db.close();
  }

  Future<void> ensureKvTable(Database db) async {
    await db.execute(
        'CREATE TABLE IF NOT EXISTS _monofile_kv (k TEXT PRIMARY KEY, v TEXT)');
  }

  Future<void> runChain(Database db, List<Migration> migrations) async {
    await db.transaction((txn) async {
      for (final m in migrations) {
        await txn.execute(m.sql);
      }
    });
  }

  Future<List<String>> integrityProblems(Database db) async {
    final problems = <String>[];
    try {
      final ic = await db.rawQuery('PRAGMA integrity_check');
      for (final row in ic) {
        final v = row.values.first?.toString() ?? '';
        if (v != 'ok') problems.add('integrity_check: $v');
      }
    } catch (e) {
      problems.add('integrity_check failed: $e');
    }
    try {
      final fk = await db.rawQuery('PRAGMA foreign_key_check');
      if (fk.isNotEmpty) problems.add('foreign_key_check: ${fk.length} violation(s)');
    } catch (e) {
      problems.add('foreign_key_check failed: $e');
    }
    return problems;
  }

  /// Snapshot via VACUUM INTO when available, else checkpoint+close copy.
  Future<void> snapshotDb(File source, File dest) async {
    await dest.parent.create(recursive: true);
    if (await dest.exists()) await dest.delete();
    var copied = false;
    final db = await openDatabase(source.path, singleInstance: false);
    try {
      final esc = dest.path.replaceAll("'", "''");
      await db.execute("VACUUM INTO '$esc'");
      copied = await dest.exists();
    } catch (_) {
      copied = false;
    }
    if (!copied) {
      try {
        await db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}
      await db.close();
      await source.copy(dest.path);
      copied = true;
    } else {
      await db.close();
    }
    if (!copied) throw StateError('snapshot failed');
  }

  /// Dry-run [migrations] on a COPY of [snapshot]; returns problems ([] = ok).
  Future<List<String>> dryRun(File snapshot, List<Migration> migrations) async {
    final tmp = File(
        '${snapshot.parent.path}/dry-${DateTime.now().millisecondsSinceEpoch}.db');
    await snapshot.copy(tmp.path);
    final db = await openDatabase(tmp.path, singleInstance: false);
    List<String> problems;
    try {
      // Enable FK enforcement on the dry-run connection.
      await db.execute('PRAGMA foreign_keys = ON');
      await runChain(db, migrations);
      problems = await integrityProblems(db);
    } catch (e) {
      problems = ['migration failed: $e'];
    } finally {
      await db.close();
      if (await tmp.exists()) await tmp.delete();
    }
    return problems;
  }

  Future<File> takeSnapshot(AppMeta a, String label) async {
    await closeDb(a.uuid);
    final dir = snapshotsDir(a);
    await dir.create(recursive: true);
    final dest = File(
        '${dir.path}/snap-${DateTime.now().millisecondsSinceEpoch}-v${a.schemaVersion}-$label.db');
    await snapshotDb(dbFile(a), dest);
    await pruneSnapshots(a);
    return dest;
  }

  /// Keep newest (index <5 AND age <=90d); always keep the newest (D64).
  Future<void> pruneSnapshots(AppMeta a) async {
    final dir = snapshotsDir(a);
    if (!await dir.exists()) return;
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.db'))
        .cast<File>()
        .toList();
    files.sort((x, y) => y.path.compareTo(x.path)); // timestamp-prefixed, desc
    final now = DateTime.now();
    for (var i = 0; i < files.length; i++) {
      if (i == 0) continue;
      final age = now.difference(await files[i].lastModified());
      if (i >= 5 || age.inDays > 90) {
        try {
          await files[i].delete();
        } catch (_) {}
      }
    }
  }

  Future<File?> latestSnapshot(AppMeta a) async {
    final dir = snapshotsDir(a);
    if (!await dir.exists()) return null;
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.db'))
        .cast<File>()
        .toList();
    if (files.isEmpty) return null;
    files.sort((x, y) => y.path.compareTo(x.path));
    return files.first;
  }

  Future<void> installFreshDb(AppMeta a, Manifest? manifest,
      Uint8List? embeddedDb, int embeddedSchema) async {
    final dir = appDir(a.uuid);
    await dir.create(recursive: true);
    final f = dbFile(a);
    if (embeddedDb != null) {
      await f.writeAsBytes(embeddedDb);
      if (manifest != null && manifest.schemaVersion > embeddedSchema) {
        final plan = planMigrations(
            manifest.migrations, embeddedSchema, manifest.schemaVersion);
        final db = await dbFor(a);
        await runChain(db, plan);
        a.schemaVersion = manifest.schemaVersion;
      } else {
        a.schemaVersion = embeddedSchema;
      }
      return;
    }
    if (await f.exists()) await f.delete();
    final db = await dbFor(a);
    if (manifest != null && manifest.schemaVersion > 0) {
      if (!chainComplete(manifest.migrations, 0, manifest.schemaVersion)) {
        throw FormatException(
            'Migration chain must be complete from version 0 to ${manifest.schemaVersion}');
      }
      await runChain(db, planMigrations(
          manifest.migrations, 0, manifest.schemaVersion));
      a.schemaVersion = manifest.schemaVersion;
    }
  }

  /// Sample rows for the Improve prompt (opt-in only, D32). Shape-only,
  /// capped at 3 rows per table, values truncated.
  Future<String> sampleSchemaAndRows(AppMeta a, {bool includeRows = false}) async {
    final db = await dbFor(a);
    final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name");
    final buf = StringBuffer();
    for (final t in tables) {
      final name = t['name'].toString();
      final cols = await db.rawQuery('PRAGMA table_info("$name")');
      buf.writeln(
          'TABLE $name (${cols.map((c) => c['name']).join(', ')})');
      if (includeRows) {
        try {
          final rows = await db.rawQuery('SELECT * FROM "$name" LIMIT 3');
          for (final r in rows) {
            final cells = r.entries.map((e) {
              var v = '${e.value}';
              if (v.length > 40) v = '${v.substring(0, 40)}…';
              return '${e.key}=$v';
            }).join(' ');
            buf.writeln('  $cells');
          }
        } catch (_) {}
      }
    }
    return buf.toString();
  }

  Future<void> deleteApp(AppMeta a) async {
    await closeDb(a.uuid);
    apps.remove(a);
    final dir = appDir(a.uuid);
    if (await dir.exists()) await dir.delete(recursive: true);
    await save();
  }
}
