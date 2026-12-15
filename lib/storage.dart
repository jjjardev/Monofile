import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'prefs.dart';

/// Host-side store: library metadata JSON + per-app directories
/// (code file, private SQLite db, snapshots). One writer connection per
/// app database is cached here (D4, D60).
enum UpgradeApplyStatus {
  applied,
  blockedDowngrade,
  blockedIncompleteChain,
  dryRunRefused,
  failedRestored,
  failedInterrupted,
}

enum UpgradeStage { snapshot, dryRun, applying }

class UpgradeApplyResult {
  final UpgradeApplyStatus status;
  final List<String> problems;
  final String? snapshotPath;
  final bool swapped;
  final Object? error;
  const UpgradeApplyResult({
    required this.status,
    this.problems = const [],
    this.snapshotPath,
    this.swapped = false,
    this.error,
  });
  bool get applied => status == UpgradeApplyStatus.applied;
}

typedef UpgradeApprovalSets = ({
  List<String> approvedPermissions,
  List<String> deniedPermissions,
  List<String> approvedHosts,
  List<String> deniedHosts,
});

sealed class UpgradeApprovalPolicy {
  const UpgradeApprovalPolicy();
}

final class InteractiveUpgradeApprovalPolicy extends UpgradeApprovalPolicy {
  final Set<String> approvedNewPermissions;
  final Set<String> approvedNewHosts;
  const InteractiveUpgradeApprovalPolicy({
    required this.approvedNewPermissions,
    required this.approvedNewHosts,
  });
}

final class DenyAllUpgradeApprovalPolicy extends UpgradeApprovalPolicy {
  const DenyAllUpgradeApprovalPolicy();
}

/// Resolves final approval lists from PRE-OP lists through a policy.
/// Interactive reproduces the library cascade exactly (order and
/// quirks included); deny-all makes every declared capability
/// denied, including previously approved items (agent upgrades).
UpgradeApprovalSets resolveUpgradeApprovals(
  UpgradeApprovalPolicy policy, {
  required List<String> approvedPermissions,
  required List<String> approvedHosts,
  required List<String> deniedPermissions,
  required List<String> deniedHosts,
  required List<String> declaredPermissions,
  required List<String> declaredHosts,
  required List<String> newPermissions,
  required List<String> newHosts,
}) {
  return switch (policy) {
    InteractiveUpgradeApprovalPolicy p => (
      approvedPermissions: [
        ...approvedPermissions.where(declaredPermissions.contains),
        ...p.approvedNewPermissions.where(
          (x) => !approvedPermissions.contains(x),
        ),
      ],
      deniedPermissions: [
        ...deniedPermissions,
        ...newPermissions.where((x) => !p.approvedNewPermissions.contains(x)),
      ],
      approvedHosts: [
        ...approvedHosts.where(declaredHosts.contains),
        ...p.approvedNewHosts.where((x) => !approvedHosts.contains(x)),
      ],
      deniedHosts: [
        ...deniedHosts,
        ...newHosts.where((x) => !p.approvedNewHosts.contains(x)),
      ],
    ),
    DenyAllUpgradeApprovalPolicy() => (
      approvedPermissions: const [],
      deniedPermissions: List<String>.of(declaredPermissions),
      approvedHosts: const [],
      deniedHosts: List<String>.of(declaredHosts),
    ),
  };
}

/// Pure upgrade plan shared by the library summary, the apply core
/// guard, and agent verification. No IO.
({
  int newSchema,
  List<Migration> plan,
  List<String> newPermissions,
  List<String> newHosts,
  List<String> removedPermissions,
  List<String> removedHosts,
  bool downgradeBlocked,
  bool chainBlocked,
})
planCodeUpgrade(AppMeta meta, Manifest? manifest) {
  final newSchema = manifest?.schemaVersion ?? meta.schemaVersion;
  final plan = manifest == null
      ? <Migration>[]
      : planMigrations(manifest.migrations, meta.schemaVersion, newSchema);
  final declaredP = manifest?.declaredPermissions ?? const <String>[];
  final declaredH = manifest?.declaredHosts ?? const <String>[];
  return (
    newSchema: newSchema,
    plan: plan,
    newPermissions: declaredP
        .where(
          (p) =>
              !meta.approvedPermissions.contains(p) &&
              !meta.deniedPermissions.contains(p),
        )
        .toList(),
    newHosts: declaredH
        .where(
          (h) =>
              !meta.approvedHosts.contains(h) && !meta.deniedHosts.contains(h),
        )
        .toList(),
    removedPermissions: meta.approvedPermissions
        .where((p) => !declaredP.contains(p))
        .toList(),
    removedHosts: meta.approvedHosts
        .where((h) => !declaredH.contains(h))
        .toList(),
    downgradeBlocked: newSchema < meta.schemaVersion,
    chainBlocked:
        manifest != null &&
        newSchema > meta.schemaVersion &&
        !chainComplete(manifest.migrations, meta.schemaVersion, newSchema),
  );
}

class MonofileStore {
  Directory? _root;
  final List<AppMeta> apps = [];
  final Map<String, Database> _openDbs = {};
  final Set<String> _kvReady = {};
  final Set<String> _quiesced = {};

  /// True while an upgrade/rollback for [uuid] is in flight: bridge
  /// calls are refused so snapshots/dry-runs see a quiesced database
  /// (D60 single-writer across screens).
  bool isQuiesced(String uuid) => _quiesced.contains(uuid);

  /// In-flight bridge DB operations per app, incremented synchronously
  /// in the bridge handler BEFORE work is enqueued (runner
  /// `_serialized` / py non-transaction paths). Quiesce is a barrier:
  /// jobs already queued when quiesce starts are
  /// counted here and re-check [isQuiesced] at execution time, and
  /// [quiesceApp] waits for the count to drain to zero so an
  /// acknowledged write can never land after the snapshot and be
  /// overwritten by the swap.
  final Map<String, int> _bridgeInflight = {};
  void bridgeEnter(String uuid) =>
      _bridgeInflight[uuid] = (_bridgeInflight[uuid] ?? 0) + 1;
  void bridgeExit(String uuid) {
    final n = (_bridgeInflight[uuid] ?? 1) - 1;
    if (n <= 0) {
      _bridgeInflight.remove(uuid);
    } else {
      _bridgeInflight[uuid] = n;
    }
  }

  int bridgeInflightCount(String uuid) => _bridgeInflight[uuid] ?? 0;

  /// Refuse new bridge work, then wait for already-accepted work to
  /// finish (bounded so a wedged job cannot hang an upgrade forever;
  /// on timeout the upgrade proceeds but logs: the queued jobs
  /// themselves re-check quiesce at execution and abort).
  Future<void> quiesceApp(String uuid) async {
    _quiesced.add(uuid);
    final sw = Stopwatch()..start();
    while (bridgeInflightCount(uuid) > 0) {
      if (sw.elapsed > const Duration(seconds: 30)) {
        debugPrint(
          'monofile: quiesce drain timed out for $uuid '
          '(${bridgeInflightCount(uuid)} op(s) still in flight)',
        );
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  void unquiesceApp(String uuid) => _quiesced.remove(uuid);

  /// Per-app mutex serializing open/close of the cached connection so
  /// a rapid close→reopen cannot hand back a closing handle.
  final Map<String, Future<void>> _dbLocks = {};
  Future<T> _withDbLock<T>(String uuid, Future<T> Function() fn) {
    final prev = _dbLocks[uuid] ?? Future<void>.value();
    final completer = Completer<T>();
    _dbLocks[uuid] = prev.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  // --- Prefs (v2, lib/prefs.dart) ---
  // Serialized atomic saves: every setter updates memory first, then
  // enqueues a whole-object write (the old saveSortMode rewrote the
  // file with only {sortMode}, silently erasing any other key).
  Prefs prefs = const Prefs();
  final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier<ThemeMode>(
    ThemeMode.system,
  );
  List<CustomPrompt> customPrompts = [];

  int get sortMode => prefs.sortMode;
  Future<void> saveSortMode(int v) => setSortMode(v);

  File get _prefsFile => File('${root.path}/prefs.json');
  File get _customPromptsFile => File('${root.path}/custom_prompts.json');

  Future<void> _prefsLock = Future<void>.value();
  Future<void> _promptsLock = Future<void>.value();

  Future<void> _copyToBakIfParses(File f) async {
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is Map || j is List) await f.copy('${f.path}.bak');
    } catch (_) {}
  }

  Future<void> _enqueuePrefsSave() {
    final completer = Completer<void>();
    _prefsLock = _prefsLock.then((_) async {
      try {
        await _copyToBakIfParses(_prefsFile);
        await _writeFileAtomic(_prefsFile, jsonEncode(prefs.toJson()));
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> setSortMode(int v) async {
    prefs = prefs.copyWith(sortMode: v.clamp(0, 2));
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setLibraryGrid(bool v) async {
    prefs = prefs.copyWith(libraryGrid: v);
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setQnaMode(bool v) async {
    prefs = prefs.copyWith(qnaMode: v);
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setAgentDefaults(
    String provider,
    String model, {
    bool thinking = true,
    String effort = 'high',
    int maxTokens = 8192,
    String? baseUrl,
    int timeoutSeconds = 180,
  }) async {
    prefs = prefs.copyWith(
      agentProvider: provider,
      agentModel: model,
      agentThinking: thinking,
      agentEffort: effort,
      agentMaxTokens: maxTokens,
      agentBaseUrl: baseUrl,
      agentTimeoutSeconds: timeoutSeconds,
    );
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    prefs = prefs.copyWith(themeMode: mode);
    themeModeNotifier.value = mode;
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setOnboardingDone(bool done) async {
    prefs = prefs.copyWith(onboardingDone: done);
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> setLastDesignThemeId(String? id) async {
    prefs = prefs.copyWith(lastDesignThemeId: id);
    try {
      await _enqueuePrefsSave();
    } catch (_) {}
  }

  Future<void> _loadPrefs() async {
    try {
      Prefs? loaded;
      for (final candidate in [_prefsFile, File('${_prefsFile.path}.bak')]) {
        try {
          if (!await candidate.exists()) continue;
          final j = jsonDecode(await candidate.readAsString());
          if (j is Map) {
            loaded = Prefs.fromJson(j.cast<String, dynamic>());
            break;
          }
        } catch (_) {}
      }
      if (loaded != null) prefs = loaded;
    } catch (_) {}
    themeModeNotifier.value = prefs.themeMode;
  }

  /// Loads custom_prompts.json (missing/corrupt -> empty; per-entry
  /// corrupt entries skipped, valid siblings kept). Never throws.
  Future<void> loadCustomPrompts() async {
    try {
      List<CustomPrompt>? parse(File f) {
        try {
          final j = jsonDecode(f.readAsStringSync());
          final list = j is Map ? j['prompts'] : j;
          if (list is! List) return null;
          final out = <CustomPrompt>[];
          final seen = <String>{};
          for (final e in list) {
            try {
              final p = CustomPrompt.fromJson(
                (e as Map).cast<String, dynamic>(),
              );
              if (seen.add(p.id) && out.length < CustomPrompt.maxPrompts) {
                out.add(p);
              }
            } catch (_) {}
          }
          return out;
        } catch (_) {
          return null;
        }
      }

      final loaded =
          parse(_customPromptsFile) ??
          parse(File('${_customPromptsFile.path}.bak'));
      if (loaded != null) customPrompts = loaded;
    } catch (_) {}
  }

  Future<bool> saveCustomPrompts() {
    final completer = Completer<bool>();
    _promptsLock = _promptsLock.then((_) async {
      try {
        await _copyToBakIfParses(_customPromptsFile);
        await _writeFileAtomic(
          _customPromptsFile,
          jsonEncode({
            'version': 1,
            'prompts': customPrompts.map((p) => p.toJson()).toList(),
          }),
        );
        completer.complete(true);
      } catch (_) {
        completer.complete(false);
      }
    });
    return completer.future;
  }

  /// Validates caps; stamps updatedAtMs. Returns false without
  /// mutating when invalid or (for a new id) at the prompt cap.
  Future<bool> upsertCustomPrompt(CustomPrompt p) async {
    final name = p.name.trim();
    final isNew = !customPrompts.any((e) => e.id == p.id);
    if (name.isEmpty ||
        name.length > CustomPrompt.maxNameChars ||
        p.body.trim().isEmpty ||
        p.body.length > CustomPrompt.maxBodyChars ||
        (isNew && customPrompts.length >= CustomPrompt.maxPrompts)) {
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final stamped = CustomPrompt(
      id: p.id,
      name: name,
      body: p.body,
      createdAtMs: p.createdAtMs == 0 ? now : p.createdAtMs,
      updatedAtMs: now,
    );
    final idx = customPrompts.indexWhere((e) => e.id == p.id);
    if (idx >= 0) {
      customPrompts[idx] = stamped;
    } else {
      customPrompts.add(stamped);
    }
    return saveCustomPrompts();
  }

  Future<bool> deleteCustomPrompt(String id) async {
    final before = customPrompts.length;
    customPrompts.removeWhere((p) => p.id == id);
    if (customPrompts.length == before) return false;
    return saveCustomPrompts();
  }

  static String newCustomPromptId() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x0f) | 0x80;
    final hex = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Directory get root => _root!;

  @visibleForTesting
  void debugSetRoot(Directory dir) => _root = dir;
  File get _libraryFile => File('${root.path}/library.json');

  Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    _root = Directory('${docs.path}/monofile');
    await root.create(recursive: true);
    // Prefs first (before library load/reconcile): theme mode must be
    // seeded before the first frame to avoid a brightness flash.
    await _loadPrefs();
    await loadCustomPrompts();
    if (await _libraryFile.exists()) {
      Future<List<AppMeta>?> tryLoad(File f) async {
        try {
          final j = jsonDecode(await f.readAsString());
          if (j is List) {
            // Per-entry parse: one corrupt entry must not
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
              debugPrint(
                'monofile library: skipped $skipped corrupt entr'
                '${skipped == 1 ? 'y' : 'ies'}',
              );
            }
            return out;
          }
        } catch (_) {}
        return null;
      }

      var loaded = await tryLoad(_libraryFile);
      if (loaded == null) {
        // Never silently orphan app data: preserve the corrupt file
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
              '${_libraryFile.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}',
            );
          } catch (_) {}
        }
      }
      if (loaded != null) apps.addAll(loaded);
    }
    // Crash-safe upgrade reconciliation: finish rolling
    // back any upgrade that died mid-swap before touching anything else.
    await reconcileUpgradeIntents();
    // Visual Git genesis per app (idempotent; legacy snapshots are
    // copied, never moved). Sequential per-app try/catch inside.
    for (final a in apps) {
      await ensureGenesis(a);
    }
    await _sweepOrphans();
    await Future.wait(
      apps.map((a) async {
        a.thumbReady = await File('${appDir(a.uuid).path}/thumb.png').exists();
        final dir = snapshotsDir(a);
        a.hasSnapshot =
            await dir.exists() &&
            await dir.list().any(
              (f) => f.path.contains('preupgrade-') && f.path.endsWith('.db'),
            );
      }),
    );
    // Deferred: exports pruning must not block the first frame
    //; it self-catches internally.
    unawaited(pruneExports());
  }

  /// Removes on-disk state no live metadata points at: staged-delete
  /// app dirs whose purge timer died with the process (undo window),
  /// failed-install leftovers, and stray temp files from interrupted
  /// snapshots/upgrades. Runs at init after reconcile, so a
  /// "deleted" app never retains its database forever.
  Future<void> _sweepOrphans() async {
    try {
      final keep = apps.map((a) => a.uuid).toSet();
      await for (final e in root.list()) {
        if (e is! Directory) continue;
        final name = e.path.split('/').last;
        if (name == 'exports') continue;
        if (!keep.contains(name)) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
          continue;
        }
        try {
          final strays = <File>[];
          await for (final f in e.list(recursive: true)) {
            if (f is File &&
                (f.path.endsWith('.tmp') ||
                    f.path.endsWith('.replace-tmp') ||
                    f.path.endsWith('upgrade-copy.db'))) {
              strays.add(f);
            }
          }
          for (final f in strays) {
            try {
              await f.delete();
            } catch (_) {}
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _saveLock = Future.value();

  /// Serialized save: concurrent callers queue instead of racing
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
    // Atomic replace via temp file + rename; keep last good as .bak.
    // Never copy a corrupt main over the good .bak.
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

  /// Per-app Visual Git history dir: inside the uuid dir so
  /// _sweepOrphans covers temp cleanup and staged delete purges it
  /// with the app.
  Directory historyDir(AppMeta a) =>
      Directory('${appDir(a.uuid).path}/history');

  Directory exportsDir() => Directory('${root.path}/exports');

  /// Point-in-time sizes for the details sheet: async length
  /// reads only, missing files count 0, never throws. Exports are
  /// estimated by sanitized-name prefix in the shared exports dir
  /// and EXCLUDED from the total (shared folder, may duplicate
  /// user-harvested copies).
  Future<
    ({
      int codeBytes,
      int dbBytes,
      int walBytes,
      int shmBytes,
      int thumbBytes,
      int snapshotsBytes,
      int snapshotCount,
      int historyBytes,
      int exportsBytes,
      int totalBytes,
    })
  >
  appSizes(AppMeta a) async {
    Future<int> len(File f) async {
      try {
        return await f.exists() ? await f.length() : 0;
      } catch (_) {
        return 0;
      }
    }

    final codeBytes = await len(codeFile(a));
    final dbBytes = await len(dbFile(a));
    final walBytes = await len(File('${dbFile(a).path}-wal'));
    final shmBytes = await len(File('${dbFile(a).path}-shm'));
    final thumbBytes = await len(thumbFile(a));
    var snapshotsBytes = 0;
    var snapshotCount = 0;
    final sdir = snapshotsDir(a);
    if (await sdir.exists()) {
      await for (final e in sdir.list()) {
        if (e is File) {
          snapshotsBytes += await len(e);
          if (e.path.endsWith('.db')) snapshotCount++;
        }
      }
    }
    var historyBytes = 0;
    final hdir = historyDir(a);
    if (await hdir.exists()) {
      await for (final e in hdir.list()) {
        if (e is File) historyBytes += await len(e);
      }
    }
    var exportsBytes = 0;
    final edir = exportsDir();
    if (await edir.exists()) {
      final prefix = '${a.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')}-';
      await for (final e in edir.list()) {
        if (e is File && e.path.split('/').last.startsWith(prefix)) {
          exportsBytes += await len(e);
        }
      }
    }
    final total =
        codeBytes +
        dbBytes +
        walBytes +
        shmBytes +
        thumbBytes +
        snapshotsBytes +
        historyBytes;
    return (
      codeBytes: codeBytes,
      dbBytes: dbBytes,
      walBytes: walBytes,
      shmBytes: shmBytes,
      thumbBytes: thumbBytes,
      snapshotsBytes: snapshotsBytes,
      snapshotCount: snapshotCount,
      historyBytes: historyBytes,
      exportsBytes: exportsBytes,
      totalBytes: total,
    );
  }

  /// Duplicate an app into a fresh uuid dir: verified snapshot of the
  /// source (never raw WAL copy) restored through the embedded path,
  /// so integrity/migration rules apply exactly like an import.
  /// manifestId is copied (install-as-copy already forks ids); the
  /// import duplicate dialog discloses the shared id. Approvals are
  /// the dialog-chosen sets re-intersected with declared here.
  Future<AppMeta> duplicateApp(
    AppMeta source, {
    required String uuid,
    required String name,
    required Set<String> approvedPermissions,
    required Set<String> approvedHosts,
    bool copyTags = true,
  }) async {
    if (apps.any((a) => a.uuid == uuid)) {
      throw StateError('duplicate app uuid');
    }
    final snap = await takeSnapshot(source, 'duplicate');
    AppMeta? created;
    try {
      final companion = File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
      final code = await companion.readAsString();
      final bytes = await snap.readAsBytes();
      final manifest =
          parseManifest(code) ??
          (source.schemaVersion > 0 ? syntheticManifestFor(source) : null);
      final declaredP = manifest?.declaredPermissions ?? const <String>[];
      final declaredH = manifest?.declaredHosts ?? const <String>[];
      created = AppMeta(
        uuid: uuid,
        manifestId: manifest?.id ?? source.manifestId,
        name: name,
        version: manifest?.version ?? source.version,
        format: source.format,
        source: 'Duplicated from ${source.name}',
        contentHash: source.contentHash,
        createdAt: DateTime.now(),
        lastOpenedAt: DateTime.now(),
        tags: copyTags ? List<String>.of(source.tags) : const [],
        pinned: source.pinned,
        approvedPermissions: declaredP
            .where(approvedPermissions.contains)
            .toList(),
        approvedHosts: declaredH.where(approvedHosts.contains).toList(),
        deniedPermissions: declaredP
            .where((p) => !approvedPermissions.contains(p))
            .toList(),
        deniedHosts: declaredH
            .where((h) => !approvedHosts.contains(h))
            .toList(),
        permissionsAskedAtMs: 0,
      );
      await appDir(uuid).create(recursive: true);
      await writeCodeAtomically(created, code);
      await installFreshDb(created, manifest, bytes, source.schemaVersion);
      try {
        if (await thumbFile(source).exists()) {
          await thumbFile(source).copy(thumbFile(created).path);
          created.thumbReady = true;
        }
      } catch (_) {}
      apps.add(created);
      await save();
    } catch (_) {
      if (created != null) apps.remove(created);
      try {
        await closeDb(uuid);
      } catch (_) {}
      try {
        await appDir(uuid).delete(recursive: true);
      } catch (_) {}
      rethrow;
    } finally {
      try {
        if (await snap.exists()) await snap.delete();
      } catch (_) {}
      try {
        final c = File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
        if (await c.exists()) await c.delete();
      } catch (_) {}
    }
    final result = created;
    try {
      await recordCurrentState(
        result,
        reason: HistoryReason.duplicate,
        label: 'Duplicated from ${source.name}',
      );
    } catch (e) {
      debugPrint('monofile: history record (duplicate) failed: $e');
    }
    return result;
  }

  /// Display-name only rename: no file moves (everything is
  /// uuid-keyed), no quiesce. On save failure the in-memory name is
  /// restored so meta never diverges from disk.
  Future<void> renameApp(AppMeta a, String newName) async {
    final old = a.name;
    a.name = newName;
    try {
      await save();
    } catch (_) {
      a.name = old;
      rethrow;
    }
  }

  Future<Database> dbFor(AppMeta a) {
    return _withDbLock(a.uuid, () async {
      final existing = _openDbs[a.uuid];
      if (existing != null && existing.isOpen) return existing;
      final db = await openDatabase(
        dbFile(a).path,
      ); // singleInstance: one writer
      _openDbs[a.uuid] = db;
      return db;
    });
  }

  Future<void> closeDb(String uuid) {
    return _withDbLock(uuid, () async {
      final db = _openDbs.remove(uuid);
      _kvReady.removeWhere((k) => k.contains(uuid));
      if (db != null && db.isOpen) await db.close();
    });
  }

  /// DDL once per open database: the bridge used to pay
  /// one CREATE round-trip per query.
  Future<void> ensureKvTable(Database db) async {
    if (_kvReady.contains(db.path)) return;
    await db.execute(
      'CREATE TABLE IF NOT EXISTS _monofile_kv (k TEXT PRIMARY KEY, v TEXT)',
    );
    _kvReady.add(db.path);
  }

  Future<void> runChain(Database db, List<Migration> migrations) async {
    for (final m in migrations) {
      if (!migrationSqlAllowed(m.sql)) {
        throw FormatException(
          'Migration to version ${m.to} uses a denied SQL operation',
        );
      }
    }
    // FK enforcement must be set BEFORE the transaction (the pragma is
    // a no-op inside one), matching applyMigrationsToCopy's setup.
    await db.execute('PRAGMA foreign_keys = ON');
    await db.transaction((txn) async {
      for (final m in migrations) {
        // One statement per execute: sqflite's Android path compiles a
        // single statement, so a multi-statement migration string
        // would silently run only its first statement.
        // splitSqlStatements is trigger/string-aware.
        for (final stmt in splitSqlStatements(m.sql)) {
          await txn.execute(stmt);
        }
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
      if (fk.isNotEmpty) {
        problems.add('foreign_key_check: ${fk.length} violation(s)');
      }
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
      final canVacuum =
          parts.length >= 2 &&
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
      // Checkpoint-and-close fallback (D60): a busy checkpoint returns
      // busy=1 as a ROW, not an error: discarding it (the old code)
      // copied a main file missing WAL-committed rows, and integrity
      // checks still passed because the stale file is internally
      // consistent. Retry briefly, then fail the snapshot.
      var checkpointOk = false;
      for (var attempt = 0; attempt < 20 && !checkpointOk; attempt++) {
        try {
          final rows = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
          final busy = rows.isNotEmpty
              ? ((rows.first['busy'] as num?)?.toInt() ?? 1)
              : 1;
          checkpointOk = busy == 0;
        } catch (_) {
          checkpointOk = false;
        }
        if (!checkpointOk) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      await db.close();
      if (!checkpointOk) {
        throw StateError(
          'snapshot failed: database busy (checkpoint did not complete)',
        );
      }
      final wal = File('${source.path}-wal');
      if (await wal.exists() && await wal.length() > 0) {
        throw StateError(
          'snapshot failed: uncheckpointed write-ahead data remains',
        );
      }
      await source.copy(dest.path);
      copied = true;
    } else {
      await db.close();
    }
    if (!copied) throw StateError('snapshot failed');
  }

  /// Integrity/FK problems of a database FILE (opens it standalone).
  /// Used to verify snapshots and embedded export data before trusting
  /// them.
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
  /// instead of re-running migrations against the live file.
  Future<List<String>> applyMigrationsToCopy(
    File snapshot,
    List<Migration> migrations,
    File destCopy,
  ) async {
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

  /// Crash-safe upgrade apply (extracted from library _upgrade):
  /// quiesce, preupgrade snapshot, dry-run on the snapshot copy,
  /// intent journal, swap db then code then meta, save, journal
  /// clear, history record in its own try. On failure the snapshot
  /// and pre-op meta are restored in-session; if that also fails
  /// the journal stays for next-launch reconcile. Approvals are
  /// resolved once from pre-op lists through [approvals].
  Future<UpgradeApplyResult> applyUpgrade(
    AppMeta meta,
    String code,
    Manifest? manifest, {
    required UpgradeApprovalPolicy approvals,
    void Function(UpgradeStage stage)? onStage,
    String? historyLabel,
  }) async {
    final info = planCodeUpgrade(meta, manifest);
    if (info.downgradeBlocked) {
      return const UpgradeApplyResult(
        status: UpgradeApplyStatus.blockedDowngrade,
      );
    }
    if (info.chainBlocked) {
      return const UpgradeApplyResult(
        status: UpgradeApplyStatus.blockedIncompleteChain,
      );
    }
    final declaredP = manifest?.declaredPermissions ?? const <String>[];
    final declaredH = manifest?.declaredHosts ?? const <String>[];
    final resolved = resolveUpgradeApprovals(
      approvals,
      approvedPermissions: List<String>.of(meta.approvedPermissions),
      approvedHosts: List<String>.of(meta.approvedHosts),
      deniedPermissions: List<String>.of(meta.deniedPermissions),
      deniedHosts: List<String>.of(meta.deniedHosts),
      declaredPermissions: declaredP,
      declaredHosts: declaredH,
      newPermissions: info.newPermissions,
      newHosts: info.newHosts,
    );
    final preVersion = meta.version;
    final preSchema = meta.schemaVersion;
    final preManifestId = meta.manifestId;
    final preFormat = meta.format;
    final preLastOpened = meta.lastOpenedAt;
    final preApprovedPerms = List<String>.of(meta.approvedPermissions);
    final preApprovedHosts = List<String>.of(meta.approvedHosts);
    final preDeniedPerms = List<String>.of(meta.deniedPermissions);
    final preDeniedHosts = List<String>.of(meta.deniedHosts);
    File? migratedCopy;
    var swapped = false;
    String? snapshotPath;
    try {
      onStage?.call(UpgradeStage.snapshot);
      await quiesceApp(meta.uuid);
      final snapshot = await takeSnapshot(meta, 'preupgrade');
      snapshotPath = snapshot.path;
      if (info.plan.isNotEmpty) {
        onStage?.call(UpgradeStage.dryRun);
        migratedCopy = File('${appDir(meta.uuid).path}/upgrade-copy.db');
        final problems = await applyMigrationsToCopy(
          snapshot,
          info.plan,
          migratedCopy,
        );
        if (problems.isNotEmpty) {
          return UpgradeApplyResult(
            status: UpgradeApplyStatus.dryRunRefused,
            problems: problems,
            snapshotPath: snapshotPath,
          );
        }
      }
      onStage?.call(UpgradeStage.applying);
      await writeUpgradeIntent(meta, snapshot.path);
      await closeDb(meta.uuid);
      if (migratedCopy != null) {
        await replaceDbFile(migratedCopy, meta);
      }
      await writeCodeAtomically(meta, code);
      swapped = true;
      meta
        ..version = manifest?.version ?? meta.version
        ..schemaVersion = info.newSchema
        ..manifestId = manifest?.id ?? meta.manifestId
        ..format = detectFormat(code).name
        ..lastOpenedAt = DateTime.now()
        ..approvedPermissions = resolved.approvedPermissions
        ..deniedPermissions = resolved.deniedPermissions
        ..approvedHosts = resolved.approvedHosts
        ..deniedHosts = resolved.deniedHosts;
      await save();
      await clearUpgradeIntent(meta);
      try {
        await recordCurrentState(
          meta,
          reason: HistoryReason.upgrade,
          label:
              historyLabel ??
              'Upgraded to v${manifest?.version ?? meta.version}',
        );
      } catch (e) {
        debugPrint(
          'monofile: history record (upgrade) failed: ${e.runtimeType}',
        );
      }
      return UpgradeApplyResult(
        status: UpgradeApplyStatus.applied,
        snapshotPath: snapshotPath,
        swapped: true,
      );
    } catch (e) {
      var restored = false;
      if (snapshotPath != null) {
        try {
          final snap = File(snapshotPath);
          final companion = File(
            snap.path.replaceAll(RegExp(r'\.db$'), '.html'),
          );
          await closeDb(meta.uuid);
          await replaceDbFile(snap, meta);
          if (await companion.exists()) {
            final oldCode = await companion.readAsString();
            await writeCodeAtomically(meta, oldCode);
          }
          meta
            ..version = preVersion
            ..schemaVersion = preSchema
            ..manifestId = preManifestId
            ..format = preFormat
            ..lastOpenedAt = preLastOpened
            ..approvedPermissions = preApprovedPerms
            ..approvedHosts = preApprovedHosts
            ..deniedPermissions = preDeniedPerms
            ..deniedHosts = preDeniedHosts;
          try {
            await save();
          } catch (_) {}
          await clearUpgradeIntent(meta);
          restored = true;
        } catch (_) {}
      }
      return UpgradeApplyResult(
        status: restored
            ? UpgradeApplyStatus.failedRestored
            : UpgradeApplyStatus.failedInterrupted,
        snapshotPath: snapshotPath,
        swapped: swapped,
        error: e,
      );
    } finally {
      unquiesceApp(meta.uuid);
      if (migratedCopy != null) {
        for (final suffix in ['', '-wal', '-shm']) {
          try {
            final f = File('${migratedCopy.path}$suffix');
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
  }

  /// Row counts per user table plus the host kv count, read from a
  /// standalone copy file (never row values). Used by agent upgrade
  /// verification compares.
  Future<({Map<String, int> tables, int kvCount})> dbRowCounts(
    File dbFile,
  ) async {
    final db = await openDatabase(dbFile.path, readOnly: true);
    try {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      );
      final tables = <String, int>{};
      var kvCount = 0;
      for (final r in rows) {
        final name = r['name'] as String;
        final esc = name.replaceAll('"', '""');
        final counted = await db.rawQuery('SELECT COUNT(*) AS c FROM "$esc"');
        final count = (counted.first['c'] as num).toInt();
        if (name == '_monofile_kv') {
          kvCount = count;
        } else {
          tables[name] = count;
        }
      }
      return (tables: tables, kvCount: kvCount);
    } finally {
      await db.close();
    }
  }

  /// Labeled snapshot: `<label>-<ts>-v<schema>.db` plus a code companion
  /// `<label>-<ts>-v<schema>.html` so rollback restores code AND data.
  Future<File> takeSnapshot(AppMeta a, String label) async {
    await closeDb(a.uuid);
    final dir = snapshotsDir(a);
    await dir.create(recursive: true);
    // Free space first: pruning after the snapshot needs
    // the very space that may be missing.
    await pruneSnapshots(a);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final base = '$label-$ts-v${a.schemaVersion}';
    final dest = File('${dir.path}/$base.db');
    final tmpDb = File('${dir.path}/$base.db.tmp');
    final tmpCode = File('${dir.path}/$base.html.tmp');
    final sw = Stopwatch()..start();
    try {
      await snapshotDb(dbFile(a), tmpDb);
      // Verify before the snapshot counts: a truncated copy
      // must never shadow rollback as "newest".
      final problems = await fileIntegrityProblems(tmpDb);
      if (problems.isNotEmpty) {
        throw StateError(
          'Snapshot failed its integrity check (${problems.first})',
        );
      }
      await tmpDb.rename(dest.path);
      // PT-5 metering receipt (visible in logcat during device runs).
      debugPrint(
        'monofile snapshot label=$label ms=${sw.elapsedMilliseconds} bytes=${await dest.length()}',
      );
      try {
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
    } catch (_) {
      // Failure-path temp cleanup: a partial snapshot temp is
      // DB-sized; leaking one per retry on a full disk makes the
      // disk-full condition self-perpetuating.
      for (final f in [tmpDb, tmpCode]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      rethrow;
    }
    if (label == 'preupgrade') a.hasSnapshot = true;
    await pruneSnapshots(a);
    return dest;
  }

  /// Atomically replace an app DB with [snapshot]: copy to a temp file,
  /// remove stale WAL sidecars, then rename over the target, so a
  /// crash mid-copy cannot corrupt the live database in place.
  Future<void> replaceDbFile(File snapshot, AppMeta a) async {
    final target = dbFile(a);
    final tmp = File('${target.path}.replace-tmp');
    if (await tmp.exists()) await tmp.delete();
    try {
      await snapshot.copy(tmp.path);
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('${target.path}$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  String snapshotPrefix(File f) => f.path.split('/').last.split('-').first;

  int snapshotSchema(File f) {
    final m = RegExp(r'-v(\d+)\.db$').firstMatch(f.path);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  /// Pre-upgrade snapshots: keep newest (index <5 AND age <=90d), always
  /// keep the newest (D64). Export snapshots are pruned separately.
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
        if (i == 0) continue;
        final age = now.difference(await list[i].lastModified());
        // 90-day age-out applies to every label.
        final prune = i >= keep || age.inDays > 90;
        if (prune) {
          try {
            await list[i].delete();
            final code = File(
              list[i].path.replaceAll(RegExp(r'\.db$'), '.html'),
            );
            if (await code.exists()) await code.delete();
          } catch (e) {
            debugPrint('monofile prune failed: $e');
          }
        }
      }
    }
  }

  /// Exports directory retention: keep the newest 5
  /// exported files; older ones are user saves already harvested.
  Future<void> pruneExports() async {
    try {
      final dir = Directory('${root.path}/exports');
      if (!await dir.exists()) return;
      final files = await dir
          .list()
          .where((e) => e is File)
          .cast<File>()
          .toList();
      final withAge = await Future.wait(
        files.map((f) async => (f, await f.lastModified())),
      );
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
        .where(
          (e) =>
              e is File &&
              e.path.endsWith('.db') &&
              snapshotPrefix(e) == 'preupgrade',
        )
        .cast<File>()
        .toList();
    if (files.isEmpty) return null;
    files.sort((x, y) => y.path.compareTo(x.path));
    return files.first;
  }

  Future<void> installFreshDb(
    AppMeta a,
    Manifest? manifest,
    Uint8List? embeddedDb,
    int embeddedSchema,
  ) async {
    final dir = appDir(a.uuid);
    await dir.create(recursive: true);
    final f = dbFile(a);
    if (embeddedDb != null) {
      if (embeddedSchema < 0) {
        throw const FormatException(
          'Corrupt embedded data (bad schema version)',
        );
      }
      if (manifest != null && embeddedSchema > manifest.schemaVersion) {
        throw FormatException(
          'Embedded data (schema $embeddedSchema) is newer than this app (schema ${manifest.schemaVersion})',
        );
      }
      if (embeddedSchema > 0 && manifest == null) {
        throw FormatException(
          'Embedded data (schema $embeddedSchema) has no app manifest to migrate against',
        );
      }
      // Validate before trusting: the block checksum is
      // sender-computable, so prove the bytes are a sound database.
      const magic = 'SQLite format 3\x00';
      final headOk =
          embeddedDb.length >= 16 &&
          utf8.decode(embeddedDb.sublist(0, 16), allowMalformed: true) == magic;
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
          'Corrupt embedded data (${embeddedProblems.first})',
        );
      }
      if (manifest != null && manifest.schemaVersion > embeddedSchema) {
        if (!chainComplete(
          manifest.migrations,
          embeddedSchema,
          manifest.schemaVersion,
        )) {
          // Never stamp a target schema the chain does not reach.
          try {
            await f.delete();
          } catch (_) {}
          throw FormatException(
            'Migration chain must be complete from version $embeddedSchema to ${manifest.schemaVersion}',
          );
        }
        final plan = planMigrations(
          manifest.migrations,
          embeddedSchema,
          manifest.schemaVersion,
        );
        final db = await dbFor(a);
        await runChain(db, plan);
        final afterProblems = await integrityProblems(db);
        if (afterProblems.isNotEmpty) {
          await closeDb(a.uuid);
          try {
            await f.delete();
          } catch (_) {}
          throw FormatException(
            'Embedded data failed its integrity check after migration (${afterProblems.first})',
          );
        }
        a.schemaVersion = manifest.schemaVersion;
      } else {
        a.schemaVersion = embeddedSchema;
      }
      return;
    }
    if (await f.exists()) await f.delete();
    final db = await dbFor(a);
    // A schemaVersion of 0 WITH migrations present almost always means
    // the value failed to parse as an int ("1.0" -> 0): fail loudly
    // instead of silently installing with no tables.
    if (manifest != null &&
        manifest.schemaVersion == 0 &&
        manifest.migrations.isNotEmpty) {
      throw const FormatException(
        'Manifest schema version must be the highest migration number as a bare integer (got 0 with migrations present)',
      );
    }
    if (manifest != null && manifest.schemaVersion > 0) {
      if (!chainComplete(manifest.migrations, 0, manifest.schemaVersion)) {
        throw FormatException(
          'Migration chain must be complete from version 0 to ${manifest.schemaVersion}',
        );
      }
      await runChain(
        db,
        planMigrations(manifest.migrations, 0, manifest.schemaVersion),
      );
      a.schemaVersion = manifest.schemaVersion;
    }
  }

  /// Schema-only dump (types, PK, NOT NULL, DEFAULT, FK, indexes,
  /// plus view and trigger definitions) for Improve and console
  /// prompts. The host-internal `_monofile_kv` table is excluded: it
  /// is not part of the app schema and its rows are host settings.
  /// See [schemaAndRows] for optional sample rows.
  Future<String> sampleSchemaAndRows(
    AppMeta a, {
    bool includeRows = false,
  }) async => (await schemaAndRows(a, includeRows: includeRows)).schema;

  /// One-call schema (+ optional sample rows) so the Improve flow
  /// never dumps twice. Rows are capped at 3/table, values
  /// truncated at 40 chars, as before.
  Future<({String schema, String rows})> schemaAndRows(
    AppMeta a, {
    bool includeRows = false,
  }) async {
    final db = await dbFor(a);
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name <> '_monofile_kv' ORDER BY name",
    );
    final buf = StringBuffer();
    final rowsBuf = StringBuffer();
    for (final t in tables) {
      final name = t['name'].toString();
      final cols = await db.rawQuery('PRAGMA table_xinfo("$name")');
      final defs = cols
          .map((c) {
            final b = StringBuffer('${c['name']}');
            final type = '${c['type'] ?? ''}'.trim();
            if (type.isNotEmpty) b.write(' $type');
            if (((c['pk'] as num?)?.toInt() ?? 0) > 0) {
              b.write(' PRIMARY KEY');
            }
            if ((c['notnull'] as num?)?.toInt() == 1) b.write(' NOT NULL');
            if (c['dflt_value'] != null) b.write(' DEFAULT ${c['dflt_value']}');
            return b.toString();
          })
          .join(', ');
      buf.writeln('TABLE $name ($defs)');
      final fks = await db.rawQuery('PRAGMA foreign_key_list("$name")');
      for (final fk in fks) {
        buf.writeln(
          '  FOREIGN KEY (${fk['from']}) REFERENCES ${fk['table']}(${fk['to']})',
        );
      }
      final idxs = await db.rawQuery('PRAGMA index_list("$name")');
      for (final ix in idxs) {
        final iname = '${ix['name']}';
        if (iname.startsWith('sqlite_autoindex')) continue;
        final uniq = (ix['unique'] as num?)?.toInt() == 1 ? ' UNIQUE' : '';
        final icols = await db
            .rawQuery('PRAGMA index_xinfo("$iname")')
            .then((rs) => rs.map((r) => '${r['name']}').join(', '));
        buf.writeln('  INDEX $iname$uniq ($icols)');
      }
      if (includeRows) {
        try {
          final rows = await db.rawQuery('SELECT * FROM "$name" LIMIT 3');
          for (final r in rows) {
            final cells = r.entries
                .map((e) {
                  var v = '${e.value}';
                  if (v.length > 40) v = '${v.substring(0, 40)}…';
                  return '${e.key}=$v';
                })
                .join(' ');
            rowsBuf.writeln('TABLE $name ROW: $cells');
          }
        } catch (_) {}
      }
    }
    final others = await db.rawQuery(
      "SELECT type, name, sql FROM sqlite_master WHERE type IN ('view', 'trigger') ORDER BY type, name",
    );
    for (final o in others) {
      final sql = '${o['sql'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      buf.writeln('${o['type'].toString().toUpperCase()} ${o['name']}: $sql');
    }
    return (schema: buf.toString(), rows: rowsBuf.toString());
  }

  // --- Crash-safe upgrade journal ---
  // Written BEFORE the swap of db/code files, cleared after metadata
  // save. A leftover journal at startup means the swap died midway;
  // reconcileUpgradeIntents rolls back from the recorded snapshot.

  File intentFile(AppMeta a) =>
      File('${appDir(a.uuid).path}/upgrade-intent.json');

  /// Atomically (and durably) replace an app's code file: the single
  /// code-swap primitive for upgrade, rollback and reconcile.
  Future<void> writeCodeAtomically(AppMeta a, String code) =>
      _writeFileAtomic(codeFile(a), code);

  /// Atomic, durable file write: temp file + flush (fsync-class sync
  /// to media) + rename. Plain writeAsString can leave a truncated or
  /// reordered intent file after power loss: exactly the window the
  /// journal exists to cover.
  Future<void> _writeFileAtomic(File dest, String contents) async {
    final tmp = File('${dest.path}.tmp');
    final raf = await tmp.open(mode: FileMode.write);
    try {
      await raf.writeString(contents);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(dest.path);
  }

  /// Journal v2 (Visual Git restore): kind='restore' rolls FORWARD to
  /// the verified target on reconcile; absent kind = legacy upgrade
  /// semantics (roll back to snapshot). `meta` is always the PRE-op
  /// metadata, `targetMeta` the intended post-restore metadata.

  // --- Visual Git history (per-app history/ dir) ---

  final Map<String, Future<void>> _historyLocks = {};
  Future<T> _withHistoryLock<T>(String uuid, Future<T> Function() fn) {
    final prev = _historyLocks[uuid] ?? Future<void>.value();
    final completer = Completer<T>();
    _historyLocks[uuid] = prev.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  File historyHeadFile(AppMeta a) => File('${historyDir(a).path}/head.json');
  File historyNodeJson(AppMeta a, String id) =>
      File('${historyDir(a).path}/$id.json');
  File historyNodeCode(AppMeta a, String id) =>
      File('${historyDir(a).path}/$id.html');
  File historyNodeDb(AppMeta a, String id) =>
      File('${historyDir(a).path}/$id.db');

  String _newNodeId() {
    final r = Random.secure();
    final hex = List<int>.generate(
      4,
      (_) => r.nextInt(256),
    ).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return 'n${DateTime.now().millisecondsSinceEpoch}-$hex';
  }

  Future<String> _hashFile(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  /// Complete nodes only (record parses + blobs exist), ascending by
  /// (createdAt, id). Corrupt entries are skipped like library load.
  Future<List<HistoryNode>> loadHistory(AppMeta a) async {
    final dir = historyDir(a);
    if (!await dir.exists()) return const [];
    final out = <HistoryNode>[];
    await for (final e in dir.list()) {
      if (e is! File || !e.path.endsWith('.json')) continue;
      if (e.path.endsWith('head.json')) continue;
      try {
        final j = jsonDecode(await e.readAsString());
        if (j is! Map) continue;
        final node = HistoryNode.fromJson(j.cast<String, dynamic>());
        if (!await historyNodeCode(a, node.id).exists()) continue;
        if (node.hasDb && !await historyNodeDb(a, node.id).exists()) continue;
        out.add(node);
      } catch (_) {}
    }
    out.sort((x, y) {
      final byTime = x.createdAt.compareTo(y.createdAt);
      return byTime != 0 ? byTime : x.id.compareTo(y.id);
    });
    return out;
  }

  Future<HistoryNode?> loadHeadNode(AppMeta a) async {
    try {
      final f = historyHeadFile(a);
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      final id = j['nodeId']?.toString();
      if (id == null) return null;
      final nodes = await loadHistory(a);
      for (final n in nodes) {
        if (n.id == id) return n;
      }
    } catch (_) {}
    return null;
  }

  Future<int> historyDiskBytes(AppMeta a) async {
    final dir = historyDir(a);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final e in dir.list()) {
      if (e is File) {
        try {
          total += await e.length();
        } catch (_) {}
      }
    }
    return total;
  }

  String _defaultHistoryLabel(HistoryReason r) => switch (r) {
    HistoryReason.install => 'First installed',
    HistoryReason.upgrade => 'After upgrade',
    HistoryReason.rollback => 'Rolled back',
    HistoryReason.restore => 'Restored copy',
    HistoryReason.restoreCodeOnly => 'Restored code only',
    HistoryReason.duplicate => 'Duplicated',
    HistoryReason.import => 'Imported',
    HistoryReason.bootstrap => 'Earliest saved version',
  };

  /// Records current live state as a new node. Caller guarantees the
  /// app is quiesced or not running (install/upgrade/rollback paths
  /// already are). Does NOT quiesce itself (see restoreNode).
  Future<HistoryNode> recordCurrentState(
    AppMeta a, {
    required HistoryReason reason,
    String label = '',
    String? detail,
    String? parentId,
    String? restoredFromId,
  }) {
    return _withHistoryLock(
      a.uuid,
      () => _recordLocked(
        a,
        reason: reason,
        label: label,
        detail: detail,
        parentId: parentId,
        restoredFromId: restoredFromId,
      ),
    );
  }

  Future<HistoryNode> _recordLocked(
    AppMeta a, {
    required HistoryReason reason,
    String label = '',
    String? detail,
    String? parentId,
    String? restoredFromId,
  }) async {
    await pruneHistory(a);
    final dir = historyDir(a);
    await dir.create(recursive: true);
    final id = _newNodeId();
    final tmpDb = File('${dir.path}/$id.db.tmp');
    final tmpHtml = File('${dir.path}/$id.html.tmp');
    final destDb = historyNodeDb(a, id);
    final destHtml = historyNodeCode(a, id);
    var hasDb = false;
    try {
      await closeDb(a.uuid);
      final srcDb = dbFile(a);
      hasDb = await srcDb.exists();
      if (hasDb) {
        await snapshotDb(srcDb, tmpDb);
        final problems = await fileIntegrityProblems(tmpDb);
        if (problems.isNotEmpty) {
          throw StateError(
            'Saved copy failed its integrity check (${problems.first})',
          );
        }
      }
      await codeFile(a).copy(tmpHtml.path);
      if (hasDb) await tmpDb.rename(destDb.path);
      await tmpHtml.rename(destHtml.path);
    } catch (_) {
      for (final f in [tmpDb, tmpHtml, if (hasDb) destDb, destHtml]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      rethrow;
    }
    final head = await loadHeadNode(a);
    final codeText = await destHtml.readAsString();
    final manifest = parseManifest(codeText);
    final node = HistoryNode(
      id: id,
      parentId: parentId ?? head?.id,
      prevHeadId: head?.id,
      restoredFromId: restoredFromId,
      createdAt: DateTime.now().toUtc(),
      reason: reason,
      label: label.isEmpty ? _defaultHistoryLabel(reason) : label,
      detail: detail,
      source: a.source,
      version: manifest?.version ?? a.version,
      manifestId: manifest?.id ?? a.manifestId,
      format: a.format,
      schemaVersion: a.schemaVersion,
      codeSchemaVersion: manifest?.schemaVersion ?? 0,
      codeHash: await _hashFile(destHtml),
      dbHash: hasDb ? await _hashFile(destDb) : null,
      codeBytes: await destHtml.length(),
      dbBytes: hasDb ? await destDb.length() : 0,
      hasDb: hasDb,
    );
    try {
      await _writeFileAtomic(historyNodeJson(a, id), jsonEncode(node.toJson()));
      await _writeFileAtomic(
        historyHeadFile(a),
        jsonEncode({'nodeId': id, 'at': DateTime.now().toIso8601String()}),
      );
    } catch (_) {
      for (final f in [destHtml, if (hasDb) destDb, historyNodeJson(a, id)]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      rethrow;
    }
    await pruneHistory(a);
    return node;
  }

  /// Retention: newest [kHistoryKeepNodes] and at most
  /// [kHistoryMaxBytes] per app, whichever binds first. Head, genesis
  /// and head's ancestors are protected until only they remain.
  Future<void> pruneHistory(AppMeta a) async {
    try {
      final nodes = await loadHistory(a);
      if (nodes.isEmpty) return;
      final head = await loadHeadNode(a);
      final byId = {for (final n in nodes) n.id: n};
      final protectedIds = <String>{};
      if (nodes.isNotEmpty) {
        // Genesis (oldest node; loadHistory sorts ascending).
        protectedIds.add(nodes.first.id);
      }
      var cur = head;
      while (cur != null) {
        protectedIds.add(cur.id);
        cur = cur.parentId == null ? null : byId[cur.parentId];
      }
      var remaining = [...nodes];
      int bytesOf(HistoryNode n) => n.codeBytes + n.dbBytes;
      Future<void> deleteNode(HistoryNode n) async {
        for (final f in [
          historyNodeJson(a, n.id),
          historyNodeDb(a, n.id),
          historyNodeCode(a, n.id),
        ]) {
          try {
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }

      while (remaining.length > kHistoryKeepNodes ||
          remaining.fold<int>(0, (s, n) => s + bytesOf(n)) > kHistoryMaxBytes) {
        final victimIndex = remaining.indexWhere(
          (n) => !protectedIds.contains(n.id),
        );
        if (victimIndex < 0) break;
        final victim = remaining.removeAt(victimIndex);
        await deleteNode(victim);
      }
    } catch (_) {}
  }

  /// Idempotent genesis: bootstrap from legacy preupgrade snapshots
  /// (copied, never moved) plus the current live state, parent-chained.
  Future<void> ensureGenesis(AppMeta a) async {
    try {
      final existing = await loadHistory(a);
      final head = await loadHeadNode(a);
      if (existing.isNotEmpty && head != null) return;
      await _withHistoryLock(a.uuid, () async {
        final dir = historyDir(a);
        await dir.create(recursive: true);
        String? lastId;
        final sdir = snapshotsDir(a);
        if (await sdir.exists()) {
          final pairs = <({File db, File html})>[];
          await for (final e in sdir.list()) {
            if (e is File &&
                e.path.endsWith('.db') &&
                e.path.split('/').last.startsWith('preupgrade-')) {
              final html = File(e.path.replaceAll(RegExp(r'\.db$'), '.html'));
              if (await html.exists()) pairs.add((db: e, html: html));
            }
          }
          pairs.sort((x, y) => x.db.path.compareTo(y.db.path));
          for (final pair in pairs.skip(
            pairs.length > 5 ? pairs.length - 5 : 0,
          )) {
            if ((await fileIntegrityProblems(pair.db)).isNotEmpty) continue;
            final id = _newNodeId();
            final destDb = historyNodeDb(a, id);
            final destHtml = historyNodeCode(a, id);
            await pair.db.copy(destDb.path);
            await pair.html.copy(destHtml.path);
            final code = await destHtml.readAsString();
            final manifest = parseManifest(code);
            final tsMs =
                int.tryParse(
                  pair.db.path.split('/').last.split('-').elementAtOrNull(1) ??
                      '',
                ) ??
                DateTime.now().millisecondsSinceEpoch;
            final node = HistoryNode(
              id: id,
              parentId: lastId,
              createdAt: DateTime.fromMillisecondsSinceEpoch(tsMs, isUtc: true),
              reason: HistoryReason.bootstrap,
              label: 'Saved before an upgrade',
              detail: pair.db.path.split('/').last,
              source: a.source,
              version: manifest?.version ?? a.version,
              manifestId: manifest?.id ?? a.manifestId,
              format: detectFormat(code).name,
              schemaVersion: snapshotSchema(pair.db),
              codeSchemaVersion: manifest?.schemaVersion ?? 0,
              codeHash: await _hashFile(destHtml),
              dbHash: await _hashFile(destDb),
              codeBytes: await destHtml.length(),
              dbBytes: await destDb.length(),
              hasDb: true,
            );
            await _writeFileAtomic(
              historyNodeJson(a, id),
              jsonEncode(node.toJson()),
            );
            lastId = id;
          }
        }
        await _recordLocked(
          a,
          reason: HistoryReason.bootstrap,
          label: existing.isEmpty && lastId == null
              ? 'Earliest saved version'
              : 'Current version when history began',
          parentId: lastId,
        );
      });
    } catch (e) {
      debugPrint('monofile: history genesis for ${a.uuid} failed: $e');
    }
  }

  /// Restore a history node: verified preflight, safety snapshot,
  /// journal v2, swap, record the restore as a new node. Owns quiesce.
  Future<HistoryNode> restoreNode(
    AppMeta a,
    String nodeId, {
    required bool includeData,
  }) {
    return _withHistoryLock(a.uuid, () async {
      final nodes = await loadHistory(a);
      HistoryNode? target;
      for (final n in nodes) {
        if (n.id == nodeId) target = n;
      }
      if (target == null) {
        throw StateError('This saved copy is no longer available.');
      }
      final t = target;
      final nodeDb = historyNodeDb(a, t.id);
      final nodeCode = historyNodeCode(a, t.id);
      // Preflight BEFORE any mutation (hashes + integrity).
      if (await _hashFile(nodeCode) != t.codeHash) {
        throw StateError('This saved copy is damaged and cannot be restored.');
      }
      if (includeData && t.hasDb) {
        if (await _hashFile(nodeDb) != t.dbHash ||
            (await fileIntegrityProblems(nodeDb)).isNotEmpty) {
          throw StateError(
            'This saved copy failed its integrity check and cannot be restored.',
          );
        }
      }
      final prevHead = await loadHeadNode(a);
      final preVersion = a.version;
      final preSchema = a.schemaVersion;
      final preManifestId = a.manifestId;
      final preFormat = a.format;
      final prePerms = List<String>.of(a.approvedPermissions);
      final preHosts = List<String>.of(a.approvedHosts);
      await quiesceApp(a.uuid);
      File? safety;
      try {
        safety = await takeSnapshot(a, 'preupgrade');
        await writeUpgradeIntent(
          a,
          safety.path,
          kind: 'restore',
          target: {
            'nodeId': t.id,
            'db': nodeDb.path,
            'html': nodeCode.path,
            'includeData': includeData,
          },
          targetMeta: {
            'version': t.version,
            'schemaVersion': includeData ? t.schemaVersion : a.schemaVersion,
            'manifestId': t.manifestId,
            'format': t.format,
          },
          prevHeadId: prevHead?.id,
        );
        await closeDb(a.uuid);
        if (includeData && t.hasDb) await replaceDbFile(nodeDb, a);
        final code = await nodeCode.readAsString();
        await writeCodeAtomically(a, code);
        final parsed = parseManifest(code);
        a
          ..version = parsed?.version ?? t.version
          ..manifestId = parsed?.id ?? t.manifestId
          ..format = t.format;
        if (includeData) a.schemaVersion = t.schemaVersion;
        if (parsed != null) {
          a.approvedPermissions = a.approvedPermissions
              .where(parsed.declaredPermissions.contains)
              .toList();
          a.approvedHosts = a.approvedHosts
              .where(parsed.declaredHosts.contains)
              .toList();
        }
        await save();
        await clearUpgradeIntent(a);
      } catch (e) {
        // In-session restore from the safety snapshot; if that fails
        // the journal remains and reconcile rolls forward to target.
        try {
          if (safety != null) {
            await closeDb(a.uuid);
            await replaceDbFile(safety, a);
            final companion = File(
              safety.path.replaceAll(RegExp(r'\.db$'), '.html'),
            );
            if (await companion.exists()) {
              await writeCodeAtomically(a, await companion.readAsString());
            }
            a
              ..version = preVersion
              ..schemaVersion = preSchema
              ..manifestId = preManifestId
              ..format = preFormat
              ..approvedPermissions = prePerms
              ..approvedHosts = preHosts;
            try {
              await save();
            } catch (_) {}
            await clearUpgradeIntent(a);
          }
        } catch (_) {}
        rethrow;
      } finally {
        unquiesceApp(a.uuid);
      }
      final recorded = await _recordLocked(
        a,
        reason: includeData
            ? HistoryReason.restore
            : HistoryReason.restoreCodeOnly,
        label: 'Restored from ${t.label}',
        parentId: t.id,
        restoredFromId: t.id,
      );
      return recorded;
    });
  }

  Future<void> writeUpgradeIntent(
    AppMeta a,
    String snapshotPath, {
    String kind = 'upgrade',
    Map<String, dynamic>? target,
    Map<String, dynamic>? targetMeta,
    String? prevHeadId,
  }) async {
    // Record the pre-swap metadata: reconcile restores these exact
    // fields, so a half-swapped app can be put back field-for-field
    // even when the snapshot companion's manifest derivation differs
    // (no-manifest old code): see reconcileUpgradeIntents.
    await _writeFileAtomic(
      intentFile(a),
      jsonEncode({
        'v': 2,
        'kind': kind,
        'snapshot': snapshotPath,
        'at': DateTime.now().toIso8601String(),
        'prevHeadId': prevHeadId,
        'target': ?target,
        'targetMeta': ?targetMeta,
        'meta': {
          'version': a.version,
          'schemaVersion': a.schemaVersion,
          'manifestId': a.manifestId,
          'format': a.format,
        },
      }),
    );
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
      // The journal is deleted ONLY after a verified, complete
      // rollback. The former code deleted it unconditionally
      // including on parse failure or a missing snapshot, stranding
      // a half-swapped app with no recovery record.
      var done = false;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        // Journal v2 restore: roll FORWARD to the verified target
        // (user intent was recorded before the swap); fall back to the
        // safety snapshot only when the target is unusable.
        if (j['kind'] == 'restore' && j['target'] is Map) {
          final target = (j['target'] as Map).cast<String, dynamic>();
          final includeData = target['includeData'] == true;
          final tDb = File(target['db']?.toString() ?? '');
          final tHtml = File(target['html']?.toString() ?? '');
          final tProblems = includeData && await tDb.exists()
              ? await fileIntegrityProblems(tDb)
              : <String>[];
          if (await tHtml.exists() &&
              (!includeData || (await tDb.exists() && tProblems.isEmpty))) {
            await closeDb(a.uuid);
            if (includeData) await replaceDbFile(tDb, a);
            final code = await tHtml.readAsString();
            await _writeFileAtomic(codeFile(a), code);
            final tm = (j['targetMeta'] as Map?)?.cast<String, dynamic>();
            final pm = (j['meta'] as Map?)?.cast<String, dynamic>();
            a.version = tm?['version']?.toString() ?? a.version;
            a.manifestId = tm?['manifestId']?.toString();
            a.format = tm?['format']?.toString() ?? a.format;
            if (includeData) {
              a.schemaVersion =
                  (tm?['schemaVersion'] as num?)?.toInt() ??
                  (pm?['schemaVersion'] as num?)?.toInt() ??
                  a.schemaVersion;
            } else {
              a.schemaVersion =
                  (pm?['schemaVersion'] as num?)?.toInt() ?? a.schemaVersion;
            }
            final parsed = parseManifest(code);
            if (parsed != null) {
              a.approvedPermissions = a.approvedPermissions
                  .where(parsed.declaredPermissions.contains)
                  .toList();
              a.approvedHosts = a.approvedHosts
                  .where(parsed.declaredHosts.contains)
                  .toList();
            }
            done = true;
            reconciled = true;
            debugPrint('monofile: completed interrupted restore for ${a.uuid}');
            try {
              final nodes = await loadHistory(a);
              final exists = nodes.any(
                (n) =>
                    n.restoredFromId == target['nodeId']?.toString() &&
                    n.prevHeadId == j['prevHeadId']?.toString(),
              );
              if (!exists) {
                await recordCurrentState(
                  a,
                  reason: includeData
                      ? HistoryReason.restore
                      : HistoryReason.restoreCodeOnly,
                  label: 'Restored from an earlier version',
                  parentId: target['nodeId']?.toString(),
                  restoredFromId: target['nodeId']?.toString(),
                );
              }
            } catch (_) {}
          }
        }
        if (!done) {
          final snap = File(j['snapshot'].toString());
          final companion = File(
            snap.path.replaceAll(RegExp(r'\.db$'), '.html'),
          );
          if (!await snap.exists() || !await companion.exists()) {
            debugPrint(
              'monofile: upgrade intent for ${a.uuid} kept '
              '(snapshot/companion missing); app may need manual recovery',
            );
            continue;
          }
          // Never roll back onto a corrupt snapshot (same pre-validation
          // the UI rollback performs).
          final problems = await fileIntegrityProblems(snap);
          if (problems.isNotEmpty) {
            debugPrint(
              'monofile: upgrade intent for ${a.uuid} kept '
              '(snapshot failed integrity check: ${problems.first})',
            );
            continue;
          }
          await closeDb(a.uuid);
          await replaceDbFile(snap, a);
          final code = await companion.readAsString();
          await _writeFileAtomic(codeFile(a), code);
          final meta = j['meta'];
          if (meta is Map) {
            final m = meta.cast<String, dynamic>();
            a.schemaVersion =
                (m['schemaVersion'] as num?)?.toInt() ?? snapshotSchema(snap);
            a.version = m['version']?.toString() ?? a.version;
            a.manifestId = m['manifestId']?.toString();
            a.format = m['format']?.toString() ?? a.format;
          } else {
            // Pre-D99 journals: derive from the snapshot companion.
            a.schemaVersion = snapshotSchema(snap);
            final m = parseManifest(code);
            if (m != null) {
              a.version = m.version;
              a.manifestId = m.id;
            }
            a.format = detectFormat(code).name;
          }
          done = true;
          reconciled = true;
          debugPrint('monofile: rolled back interrupted upgrade for ${a.uuid}');
        }
      } catch (e) {
        debugPrint('monofile: upgrade-intent reconcile failed: $e');
      }
      if (done) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    if (reconciled) await save();
  }

  /// Staged delete: metadata removed now, files kept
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
