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
  final Set<String> _kvReady = {};
  final Set<String> _quiesced = {};

  /// True while an upgrade/rollback for [uuid] is in flight: bridge
  /// calls are refused so snapshots/dry-runs see a quiesced database
  /// (Stage-1, D60 single-writer across screens).
  bool isQuiesced(String uuid) => _quiesced.contains(uuid);
  void quiesceApp(String uuid) => _quiesced.add(uuid);
  void unquiesceApp(String uuid) => _quiesced.remove(uuid);

  Directory get root => _root!;

  @visibleForTesting
  void debugSetRoot(Directory dir) => _root = dir;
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
            // Per-entry parse (Stage-1 F10): one corrupt entry must not
            // discard every other app's metadata.
            final out = <AppMeta>[];
            var skipped = 0;
            for (final e in j) {
              try {
                out.add(AppMeta.fromJson((e as Map).cast<String, dynamic>()));
              } catch (_) {
                skipped++;
              }
            }
            if (skipped > 0) {
              debugPrint('monofile library: skipped $skipped corrupt entr'
                  '${skipped == 1 ? 'y' : 'ies'}');
            }
            return out;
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
        if (loaded != null) {
          // Adopt the backup immediately: rewrite main from it now, so
          // the next save cannot copy the corrupt main over the good .bak.
          try {
            await _libraryFile.writeAsString(await bak.readAsString());
          } catch (_) {}
        } else {
          try {
            await _libraryFile.copy(
                '${_libraryFile.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}');
          } catch (_) {}
        }
      }
      if (loaded != null) apps.addAll(loaded);
    }
    // Crash-safe upgrade reconciliation (Stage-1 F4): finish rolling
    // back any upgrade that died mid-swap before touching anything else.
    await reconcileUpgradeIntents();
    for (final a in apps) {
      a.thumbReady = await File('${appDir(a.uuid).path}/thumb.png').exists();
    }
    await pruneExports();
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
    // Never copy a corrupt main over the good .bak (Stage-1 F10).
    final tmp = File('${_libraryFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(apps.map((a) => a.toJson()).toList()));
    if (await _libraryFile.exists()) {
      var mainValid = false;
      try {
        mainValid = jsonDecode(await _libraryFile.readAsString()) is List;
      } catch (_) {}
      if (mainValid) {
        try {
          await _libraryFile.copy('${_libraryFile.path}.bak');
        } catch (_) {}
      }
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
    _kvReady.removeWhere((k) => k.contains(uuid));
    if (db != null && db.isOpen) await db.close();
  }

  /// DDL once per open database (Stage-1 perf): the bridge used to pay
  /// one CREATE round-trip per query.
  Future<void> ensureKvTable(Database db) async {
    if (_kvReady.contains(db.path)) return;
    await db.execute(
        'CREATE TABLE IF NOT EXISTS _monofile_kv (k TEXT PRIMARY KEY, v TEXT)');
    _kvReady.add(db.path);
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

  /// Integrity/FK problems of a database FILE (opens it standalone).
  /// Used to verify snapshots and embedded export data before trusting
  /// them (Stage-1 F3/F8).
  Future<List<String>> fileIntegrityProblems(File f) async {
    final db = await openDatabase(f.path);
    try {
      return await integrityProblems(db);
    } finally {
      await db.close();
    }
  }

  /// Runs [migrations] on a copy of [snapshot] written to [destCopy]
  /// in its own excluded subdir; returns problems ([] = ok, destCopy
  /// holds the migrated database ready to swap in). The copy is kept
  /// on success so the upgrade applies the already-verified result
  /// instead of re-running migrations against the live file (F4).
  Future<List<String>> applyMigrationsToCopy(
      File snapshot, List<Migration> migrations, File destCopy) async {
    await destCopy.parent.create(recursive: true);
    if (await destCopy.exists()) await destCopy.delete();
    await snapshot.copy(destCopy.path);
    final db = await openDatabase(destCopy.path);
    List<String> problems;
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await runChain(db, migrations);
      problems = await integrityProblems(db);
    } catch (e) {
      problems = ['migration failed: $e'];
    } finally {
      await db.close();
    }
    if (problems.isNotEmpty) {
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('${destCopy.path}$suffix');
        if (await f.exists()) await f.delete();
      }
    }
    return problems;
  }

  /// Dry-run [migrations] on a COPY of [snapshot]; returns problems ([] = ok).
  Future<List<String>> dryRun(File snapshot, List<Migration> migrations) async {
    final tmpDir = Directory('${snapshot.parent.path}/drytmp');
    await tmpDir.create(recursive: true);
    final tmp = File(
        '${tmpDir.path}/dry-${DateTime.now().millisecondsSinceEpoch}.db');
    final problems = await applyMigrationsToCopy(snapshot, migrations, tmp);
    for (final suffix in ['', '-wal', '-shm']) {
      final f = File('${tmp.path}$suffix');
      if (await f.exists()) await f.delete();
    }
    try {
      await tmpDir.delete();
    } catch (_) {}
    return problems;
  }

  /// Labeled snapshot: `<label>-<ts>-v<schema>.db` plus a code companion
  /// `<label>-<ts>-v<schema>.html` so rollback restores code AND data (F5/F11).
  Future<File> takeSnapshot(AppMeta a, String label) async {
    await closeDb(a.uuid);
    final dir = snapshotsDir(a);
    await dir.create(recursive: true);
    // Free space first (Stage-1 F7/F9): pruning after the snapshot needs
    // the very space that may be missing.
    await pruneSnapshots(a);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final base = '$label-$ts-v${a.schemaVersion}';
    final dest = File('${dir.path}/$base.db');
    final tmpDb = File('${dir.path}/$base.db.tmp');
    final sw = Stopwatch()..start();
    await snapshotDb(dbFile(a), tmpDb);
    // Verify before the snapshot counts (Stage-1 F3): a truncated copy
    // must never shadow rollback as "newest".
    final problems = await fileIntegrityProblems(tmpDb);
    if (problems.isNotEmpty) {
      try {
        await tmpDb.delete();
      } catch (_) {}
      throw StateError(
          'Snapshot failed its integrity check (${problems.first})');
    }
    await tmpDb.rename(dest.path);
    // PT-5 metering receipt (visible in logcat during device runs).
    debugPrint(
        'monofile snapshot label=$label ms=${sw.elapsedMilliseconds} bytes=${await dest.length()}');
    try {
      final tmpCode = File('${dir.path}/$base.html.tmp');
      await codeFile(a).copy(tmpCode.path);
      await tmpCode.rename('${dir.path}/$base.html');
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
        // 90-day age-out applies to every label (Stage-1 F9).
        final prune = i >= keep || age.inDays > 90;
        if (prune) {
          try {
            await list[i].delete();
            final code =
                File(list[i].path.replaceAll(RegExp(r'\.db$'), '.html'));
            if (await code.exists()) await code.delete();
          } catch (e) {
            debugPrint('monofile prune failed: $e');
          }
        }
      }
    }
  }

  /// Exports directory retention (Stage-1 perf): keep the newest 5
  /// exported files; older ones are user saves already harvested.
  Future<void> pruneExports() async {
    try {
      final dir = Directory('${root.path}/exports');
      if (!await dir.exists()) return;
      final files =
          await dir.list().where((e) => e is File).cast<File>().toList();
      final withAge = <(File, DateTime)>[];
      for (final f in files) {
        withAge.add((f, await f.lastModified()));
      }
      withAge.sort((x, y) => y.$2.compareTo(x.$2));
      for (var i = 5; i < withAge.length; i++) {
        try {
          await withAge[i].$1.delete();
        } catch (_) {}
      }
    } catch (_) {}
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
      if (embeddedSchema < 0) {
        throw const FormatException('Corrupt embedded data (bad schema version)');
      }
      if (manifest != null && embeddedSchema > manifest.schemaVersion) {
        throw FormatException(
            'Embedded data (schema $embeddedSchema) is newer than this app (schema ${manifest.schemaVersion})');
      }
      if (embeddedSchema > 0 && manifest == null) {
        throw FormatException(
            'Embedded data (schema $embeddedSchema) has no app manifest to migrate against');
      }
      // Validate before trusting (Stage-1 F8): the block checksum is
      // sender-computable, so prove the bytes are a sound database.
      const magic = 'SQLite format 3\x00';
      final headOk = embeddedDb.length >= 16 &&
          utf8.decode(embeddedDb.sublist(0, 16), allowMalformed: true) ==
              magic;
      if (!headOk) {
        throw const FormatException('Corrupt embedded data (not a database)');
      }
      await f.writeAsBytes(embeddedDb);
      final embeddedProblems = await fileIntegrityProblems(f);
      if (embeddedProblems.isNotEmpty) {
        try {
          await f.delete();
        } catch (_) {}
        throw FormatException(
            'Corrupt embedded data (${embeddedProblems.first})');
      }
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
        final afterProblems = await integrityProblems(db);
        if (afterProblems.isNotEmpty) {
          await closeDb(a.uuid);
          try {
            await f.delete();
          } catch (_) {}
          throw FormatException(
              'Embedded data failed its integrity check after migration (${afterProblems.first})');
        }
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

  // --- Crash-safe upgrade journal (Stage-1 F4, D34 under kills) ---
  // Written BEFORE the swap of db/code files, cleared after metadata
  // save. A leftover journal at startup means the swap died midway;
  // reconcileUpgradeIntents rolls back from the recorded snapshot.

  File intentFile(AppMeta a) =>
      File('${appDir(a.uuid).path}/upgrade-intent.json');

  Future<void> writeUpgradeIntent(AppMeta a, String snapshotPath) async {
    await intentFile(a).writeAsString(jsonEncode({
      'snapshot': snapshotPath,
      'at': DateTime.now().toIso8601String(),
    }));
  }

  Future<void> clearUpgradeIntent(AppMeta a) async {
    try {
      final f = intentFile(a);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> reconcileUpgradeIntents() async {
    var reconciled = false;
    for (final a in apps) {
      final f = intentFile(a);
      if (!await f.exists()) continue;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final snap = File(j['snapshot'].toString());
        final companion =
            File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
        if (await snap.exists() && await companion.exists()) {
          await closeDb(a.uuid);
          await replaceDbFile(snap, a);
          final code = await companion.readAsString();
          final tmp = File('${codeFile(a).path}.tmp');
          await tmp.writeAsString(code);
          await tmp.rename(codeFile(a).path);
          a.schemaVersion = snapshotSchema(snap);
          final m = parseManifest(code);
          if (m != null) {
            a.version = m.version;
            a.manifestId = m.id;
          }
          a.format = detectFormat(code).name;
          reconciled = true;
          debugPrint('monofile: rolled back interrupted upgrade for ${a.uuid}');
        }
      } catch (e) {
        debugPrint('monofile: upgrade-intent reconcile failed: $e');
      }
      try {
        await f.delete();
      } catch (_) {}
    }
    if (reconciled) await save();
  }

  Future<void> deleteApp(AppMeta a) async {
    apps.remove(a);
    await purgeAppDir(a.uuid);
    await save();
  }

  /// Staged delete (Stage-2 undo): metadata removed now, files kept
  /// until [purgeAppDir] runs, so Undo is a plain re-add.
  Future<void> stageDelete(AppMeta a) async {
    apps.remove(a);
    await save();
  }

  Future<void> unstageDelete(AppMeta a) async {
    if (!apps.contains(a)) apps.add(a);
    await save();
  }

  Future<void> purgeAppDir(String uuid) async {
    await closeDb(uuid);
    final dir = appDir(uuid);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
