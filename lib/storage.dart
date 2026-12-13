import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
      Future<List<AppMeta>?> tryLoad(File f) async {
        try {
          final j = jsonDecode(await f.readAsString());
          if (j is List) {
            return j
                .map((e) => AppMeta.fromJson((e as Map).cast<String, dynamic>()))
                .toList();
          }
        } catch (_) {}
        return null;
      }

      var loaded = await tryLoad(_libraryFile);
      if (loaded == null) {
        // Never silently orphan app data (F7): preserve the corrupt file
        // and fall back to the last good backup.
        final bak = File('${_libraryFile.path}.bak');
        loaded = await tryLoad(bak);
        if (loaded == null) {
          try {
            await _libraryFile.copy(
                '${_libraryFile.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}');
          } catch (_) {}
        }
      }
      if (loaded != null) apps.addAll(loaded);
    }
  }

  Future<void> _saveLock = Future.value();

  /// Serialized save (R-16): concurrent callers queue instead of racing
  /// on the shared temp file.
  Future<void> save() {
    final completer = Completer<void>();
    _saveLock = _saveLock.then((_) async {
      try {
        await _saveLocked();
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _saveLocked() async {
    // Atomic replace via temp file + rename; keep last good as .bak (F7).
    final tmp = File('${_libraryFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(apps.map((a) => a.toJson()).toList()));
    if (await _libraryFile.exists()) {
      try {
        await _libraryFile.copy('${_libraryFile.path}.bak');
      } catch (_) {}
    }
    await tmp.rename(_libraryFile.path);
  }

  Directory appDir(String uuid) => Directory('${root.path}/$uuid');
  File codeFile(AppMeta a) => File('${appDir(a.uuid).path}/app.html');
  File dbFile(AppMeta a) => File('${appDir(a.uuid).path}/app.db');
  File thumbFile(AppMeta a) => File('${appDir(a.uuid).path}/thumb.png');
  Directory snapshotsDir(AppMeta a) =>
      Directory('${appDir(a.uuid).path}/snapshots');

  Future<Database> dbFor(AppMeta a) async {
    final existing = _openDbs[a.uuid];
    if (existing != null && existing.isOpen) return existing;
    final db = await openDatabase(dbFile(a).path); // singleInstance: one writer (F6)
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
    for (final m in migrations) {
      if (!migrationSqlAllowed(m.sql)) {
        throw FormatException(
            'Migration to version ${m.to} uses a denied SQL operation');
      }
    }
    // FK enforcement must be set BEFORE the transaction (the pragma is
    // a no-op inside one), matching dryRun's connection setup (R-17).
    await db.execute('PRAGMA foreign_keys = ON');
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
    final db = await openDatabase(source.path);
    try {
      // VACUUM INTO only when SQLite >= 3.27 (spec §2 feature-detect);
      // older builds fall through to checkpoint+copy below.
      final vraw = await db.rawQuery('SELECT sqlite_version() AS v');
      final parts = (vraw.first['v']?.toString() ?? '0')
          .split('.')
          .map((p) => int.tryParse(p) ?? 0)
          .toList();
      final canVacuum = parts.length >= 2 &&
          (parts[0] > 3 || (parts[0] == 3 && parts[1] >= 27));
      if (canVacuum) {
        final esc = dest.path.replaceAll("'", "''");
        await db.execute("VACUUM INTO '$esc'");
        copied = await dest.exists();
      }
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
    final db = await openDatabase(tmp.path);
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

  /// Labeled snapshot: `<label>-<ts>-v<schema>.db` plus a code companion
  /// `<label>-<ts>-v<schema>.html` so rollback restores code AND data (F5/F11).
  Future<File> takeSnapshot(AppMeta a, String label) async {
    await closeDb(a.uuid);
    final dir = snapshotsDir(a);
    await dir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final dest = File('${dir.path}/$label-$ts-v${a.schemaVersion}.db');
    final sw = Stopwatch()..start();
    await snapshotDb(dbFile(a), dest);
    // PT-5 metering receipt (visible in logcat during device runs).
    debugPrint(
        'monofile snapshot label=$label ms=${sw.elapsedMilliseconds} bytes=${await dest.length()}');
    try {
      await codeFile(a).copy('${dir.path}/$label-$ts-v${a.schemaVersion}.html');
    } catch (e) {
      // A snapshot without its code companion cannot support rollback;
      // fail the snapshot instead of silently keeping a db-only pair.
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      rethrow;
    }
    await pruneSnapshots(a);
    return dest;
  }

  /// Atomically replace an app DB with [snapshot]: copy to a temp file,
  /// remove stale WAL sidecars, then rename over the target (R-18), so a
  /// crash mid-copy cannot corrupt the live database in place.
  Future<void> replaceDbFile(File snapshot, AppMeta a) async {
    final target = dbFile(a);
    final tmp = File('${target.path}.replace-tmp');
    if (await tmp.exists()) await tmp.delete();
    await snapshot.copy(tmp.path);
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('${target.path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    await tmp.rename(target.path);
  }

  String snapshotPrefix(File f) =>
      f.path.split('/').last.split('-').first;

  int snapshotSchema(File f) {
    final m = RegExp(r'-v(\d+)\.db$').firstMatch(f.path);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  /// Pre-upgrade snapshots: keep newest (index <5 AND age <=90d), always
  /// keep the newest (D64). Export snapshots are pruned separately (F11).
  Future<void> pruneSnapshots(AppMeta a) async {
    final dir = snapshotsDir(a);
    if (!await dir.exists()) return;
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.db'))
        .cast<File>()
        .toList();
    final byLabel = <String, List<File>>{};
    for (final f in files) {
      byLabel.putIfAbsent(snapshotPrefix(f), () => []).add(f);
    }
    final now = DateTime.now();
    for (final entry in byLabel.entries) {
      final list = entry.value
        ..sort((x, y) => y.path.compareTo(x.path)); // ts-prefixed desc
      final keep = entry.key == 'preupgrade' ? 5 : 3;
      for (var i = 0; i < list.length; i++) {
        if (i == 0) continue; // always keep newest of each kind
        final age = now.difference(await list[i].lastModified());
        final prune = entry.key == 'preupgrade'
            ? (i >= keep || age.inDays > 90)
            : i >= keep;
        if (prune) {
          try {
            await list[i].delete();
            final code =
                File(list[i].path.replaceAll(RegExp(r'\.db$'), '.html'));
            if (await code.exists()) await code.delete();
          } catch (_) {}
        }
      }
    }
  }

  /// Latest pre-upgrade snapshot only (export snapshots never shadow it, F11).
  Future<File?> latestPreUpgradeSnapshot(AppMeta a) async {
    final dir = snapshotsDir(a);
    if (!await dir.exists()) return null;
    final files = await dir
        .list()
        .where((e) =>
            e is File &&
            e.path.endsWith('.db') &&
            snapshotPrefix(e) == 'preupgrade')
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
      if (manifest != null && embeddedSchema > manifest.schemaVersion) {
        throw FormatException(
            'Embedded data (schema $embeddedSchema) is newer than this app (schema ${manifest.schemaVersion})');
      }
      await f.writeAsBytes(embeddedDb);
      if (manifest != null && manifest.schemaVersion > embeddedSchema) {
        if (!chainComplete(
            manifest.migrations, embeddedSchema, manifest.schemaVersion)) {
          // Never stamp a target schema the chain does not reach (F9).
          try {
            await f.delete();
          } catch (_) {}
          throw FormatException(
              'Migration chain must be complete from version $embeddedSchema to ${manifest.schemaVersion}');
        }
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
