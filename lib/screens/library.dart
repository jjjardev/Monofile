import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../export_block.dart';
import '../models.dart';
import '../storage.dart';
import 'prompt_kit_screen.dart';
import 'runner.dart';

class IntakePayload {
  final String text;
  final String source;
  const IntakePayload(this.text, this.source);
}

String newUuid() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class LibraryScreen extends StatefulWidget {
  final MonofileStore store;
  final ValueNotifier<IntakePayload?> intake;
  const LibraryScreen({super.key, required this.store, required this.intake});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _search = TextEditingController();
  String _query = '';
  bool _busy = false;

  MonofileStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    widget.intake.addListener(_onIntake);
  }

  @override
  void dispose() {
    widget.intake.removeListener(_onIntake);
    _search.dispose();
    super.dispose();
  }

  final List<IntakePayload> _intakeQueue = [];
  bool _draining = false;

  void _onIntake() {
    final p = widget.intake.value;
    if (p == null || p.text.trim().isEmpty) return;
    widget.intake.value = null;
    _intakeQueue.add(p);
    _drainIntake();
  }

  // Sequential queue: a second delivery while one import is open waits
  // its turn instead of being dropped by the busy guard (F3 follow-up).
  Future<void> _drainIntake() async {
    if (_draining) return;
    _draining = true;
    while (_intakeQueue.isNotEmpty) {
      final p = _intakeQueue.removeAt(0);
      await _importText(p.text, p.source);
    }
    _draining = false;
  }

  List<AppMeta> get _visible {
    final q = _query.trim().toLowerCase();
    final list = store.apps.where((a) {
      if (q.isEmpty) return true;
      return a.name.toLowerCase().contains(q) ||
          a.tags.any((t) => t.toLowerCase().contains(q));
    }).toList()
      ..sort((a, b) {
        final byOpened = b.lastOpenedAt.compareTo(a.lastOpenedAt);
        if (byOpened != 0) return byOpened;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return list;
  }

  Future<void> _importFromFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['html', 'htm', 'py', 'txt'],
    );
    final f = files.isEmpty ? null : files.single;
    if (f == null || !mounted) return;
    String text;
    final bytes = await f.readAsBytes();
    text = utf8.decode(bytes, allowMalformed: true);
    await _importText(text, 'file: ${f.name}');
  }

  Future<void> _importFromPaste() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste AI output'),
        content: SizedBox(
          width: 520,
          height: MediaQuery.of(context).size.height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Paste the AI\'s whole reply here. Monofile cleans it '
                  'automatically — its self-check notes, markdown fences, '
                  'and any words before or after the file are removed. '
                  'Only the app file is installed.'),
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  controller: controller,
                  maxLines: null,
                  expands: true,
                  autofocus: true,
                  decoration: const InputDecoration(
                      hintText: 'Paste the complete app file from your AI…',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, v, _) => FilledButton(
                onPressed: v.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx, controller.text),
                child: const Text('Install app')),
          ),
        ],
      ),
    );
    if (text != null && text.trim().isNotEmpty && mounted) {
      await _importText(text, 'pasted');
    }
  }

  Future<void> _importText(String rawText, String source) async {
    if (_busy) return;
    setState(() => _busy = true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Installing…', style: TextStyle(color: Colors.white)),
          ],
        ),
      ),
    );
    try {
      ExportData? embedded;
      var code = rawText;
      try {
        embedded = decodeExport(rawText);
        if (embedded != null) code = stripExportBlock(rawText);
      } on FormatException catch (e) {
        if (mounted) {
          Navigator.pop(context);
          await _errorDialog('This file\'s embedded data is corrupt.',
              '${e.message}\nThe app was not installed. Ask the sender to re-export it.');
        }
        return;
      }
      var detected = detectFormat(code);
      if (detected == AppFormat.html || detected == AppFormat.hybrid) {
        code = sanitizeHtmlDocument(code);
      } else if (detected == AppFormat.python) {
        code = sanitizePythonDocument(code);
        detected = detectFormat(code);
      }
      final format = detected;
      final manifest = parseManifest(code);
      final header = parseHeader(code);
      if (manifest != null && !minHostAllowed(manifest.minHost, hostVersion)) {
        if (mounted) {
          Navigator.pop(context);
          await _errorDialog('This app needs a newer Monofile.',
              'It requires host version ${manifest.minHost} or newer; you have $hostVersion. Update Monofile, then share the file again.');
        }
        return;
      }
      final name = manifest?.name ??
          header['Intent']?.split('—').first.trim() ??
          titleOf(code) ??
          'Untitled app';
      final hash = sha256.convert(utf8.encode(code)).toString();
      AppMeta? existing;
      for (final a in store.apps) {
        final idMatch = manifest?.id != null &&
            manifest!.id!.isNotEmpty &&
            a.manifestId != null &&
            a.manifestId == manifest.id;
        final nameMatch = a.name.toLowerCase() == name.toLowerCase();
        if (idMatch || nameMatch) {
          existing = a;
          break;
        }
      }
      if (!mounted) return;
      Navigator.pop(context); // progress
      if (existing != null) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('An app like this already exists'),
            content: Text(
                'Existing: ${existing!.name} v${existing.version}\n'
                'Source: ${existing.source} · first hash ${existing.contentHash.substring(0, 12)}…\n\n'
                'New file from: $source\n'
                'Hash: ${hash.substring(0, 12)}…\n\n'
                'Upgrade replaces the code but keeps (and migrates) the existing database. Install as copy creates a separate app with its own database.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'cancel'),
                  child: const Text('Cancel')),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'copy'),
                  child: const Text('Install as copy')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, 'upgrade'),
                  child: const Text('Upgrade existing')),
            ],
          ),
        );
        if (choice == null || choice == 'cancel') return;
        if (choice == 'upgrade') {
          await _upgrade(existing, code, manifest, source);
          return;
        }
      }
      // Confirm-and-run sheet before first install (F3/G2, D36/D8):
      // nothing runs or persists until the user confirms what arrived.
      if (!mounted) return;
      final perms = manifest?.permissions ?? const <String>[];
      final hosts = manifest?.networkAllowlist ?? const <String>[];
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Install $name?'),
          content: Text(
              'Source: $source\n'
              'Type: ${format.name} · Version ${manifest?.version ?? '1.0'}\n'
              'Hash: ${hash.substring(0, 16)}…\n'
              '${embedded != null ? 'Includes saved data from the sender.\n' : ''}'
              '${perms.isEmpty && hosts.isEmpty ? 'Permissions: none · Network: denied' : 'Asks for — permissions: ${perms.isEmpty ? 'none' : perms.join(', ')}; network hosts: ${hosts.isEmpty ? 'none' : hosts.join(', ')}'}\n\n'
              'It runs fully offline in its own sandbox with a private database.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Install')),
          ],
        ),
      );
      if (confirmed != true) return;
      await _installFresh(code, format, manifest, embedded, name, hash, source);
    } catch (e) {
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      if (mounted) {
        await _errorDialog('Install failed',
            'This file could not be installed. It may be incomplete or not a Monofile app. Nothing was changed.\n\nDetails: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installFresh(String code, AppFormat format, Manifest? manifest,
      ExportData? embedded, String name, String hash, String source) async {
    final meta = AppMeta(
      uuid: newUuid(),
      manifestId: manifest?.id,
      name: name,
      version: manifest?.version ?? '1.0',
      format: format.name,
      source: source,
      contentHash: hash,
      createdAt: DateTime.now(),
      lastOpenedAt: DateTime.now(),
    );
    await store.appDir(meta.uuid).create(recursive: true);
    await store.codeFile(meta).writeAsString(code);
    await store.installFreshDb(
        meta, manifest, embedded?.bytes, embedded?.schemaVersion ?? 0);
    store.apps.add(meta);
    await store.save();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${meta.name} installed. Tap it to run.')));
    }
  }

  Future<void> _upgrade(AppMeta meta, String code, Manifest? manifest,
      String source) async {
    final newSchema = manifest?.schemaVersion ?? meta.schemaVersion;
    if (newSchema < meta.schemaVersion) {
      await _errorDialog('Upgrade blocked',
          'This file uses an older database version ($newSchema) than the installed app (${meta.schemaVersion}). Downgrades are not applied; your app is unchanged.');
      return;
    }
    final plan = manifest == null
        ? <Migration>[]
        : planMigrations(manifest.migrations, meta.schemaVersion, newSchema);
    if (manifest != null &&
        newSchema > meta.schemaVersion &&
        !chainComplete(manifest.migrations, meta.schemaVersion, newSchema)) {
      await _errorDialog('Upgrade blocked',
          'The new file\'s migration chain is incomplete (must go from version ${meta.schemaVersion} to $newSchema without gaps). Your current app is unchanged.');
      return;
    }
    final snapshot = await store.takeSnapshot(meta, 'preupgrade');
    final summary = migrationSummary(plan);
    if (plan.isNotEmpty) {
      final problems = await store.dryRun(snapshot, plan);
      if (problems.isNotEmpty) {
        if (!mounted) return;
        await _errorDialog('Upgrade refused — nothing changed',
            'A trial run of the migration failed:\n${problems.join('\n')}\nYour app and data are untouched. A rollback snapshot was kept.');
        return;
      }
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Upgrade ${meta.name}?'),
        content: Text(plan.isEmpty
            ? 'Only the code changes. Your data stays as-is.'
            : 'What will change:\n${summary.map((s) => '• $s').join('\n')}\n\nA snapshot was taken; you can roll back from the app menu.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply upgrade')),
        ],
      ),
    );
    if (ok != true) return;
    // Apply order with restore-on-failure (F5): DB first, then code via
    // temp+rename, then metadata. Any failure restores the snapshot DB
    // and leaves old code/meta untouched.
    await store.closeDb(meta.uuid);
    try {
      if (plan.isNotEmpty) {
        final db = await store.dbFor(meta);
        await store.runChain(db, plan);
        await store.closeDb(meta.uuid);
      }
      final tmpCode = File('${store.codeFile(meta).path}.tmp');
      await tmpCode.writeAsString(code);
      await tmpCode.rename(store.codeFile(meta).path);
    } catch (e) {
      await store.closeDb(meta.uuid);
      await snapshot.copy(store.dbFile(meta).path);
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('${store.dbFile(meta).path}$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      if (mounted) {
        await _errorDialog('Upgrade failed — restored',
            'The upgrade hit a problem and was rolled back. Your app and data are as they were.\n\nDetails: $e');
      }
      return;
    }
    meta
      ..version = manifest?.version ?? meta.version
      ..schemaVersion = newSchema
      ..manifestId = manifest?.id ?? meta.manifestId
      ..lastOpenedAt = DateTime.now();
    await store.save();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${meta.name} upgraded. Data preserved.')));
    }
  }

  Future<void> _errorDialog(String title, String body) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK'))
        ],
      ),
    );
  }

  Future<void> _export(AppMeta meta, {required bool withData}) async {
    final code = await store.codeFile(meta).readAsString();
    String out;
    var mime = 'text/html';
    if (withData) {
      final snap = await store.takeSnapshot(meta, 'export');
      final bytes = await snap.readAsBytes();
      out = encodeExport(
        code: stripExportBlock(code),
        dbBytes: bytes,
        schemaVersion: meta.schemaVersion,
        isHtml: meta.format == 'html' || meta.format == 'hybrid',
      );
      mime = meta.format == 'python' ? 'text/x-python' : 'text/html';
    } else {
      out = stripExportBlock(code);
    }
    final dir = Directory('${store.root.path}/exports');
    await dir.create(recursive: true);
    final safe = meta.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final ext = meta.format == 'python' ? 'py' : 'html';
    final file = File('${dir.path}/$safe.$ext');
    await file.writeAsString(out);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mime)], text: '${meta.name} (Monofile export${withData ? ', with data' : ''})'));
  }

  Future<void> _editTags(AppMeta meta) async {
    final controller = TextEditingController(text: meta.tags.join(', '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Tags for ${meta.name}'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
              hintText: 'Separate tags with commas, e.g. health, work',
              border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    meta.tags = controller.text
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    await store.save();
    if (mounted) setState(() {});
  }

  Future<void> _rollback(AppMeta meta) async {
    final snap = await store.latestPreUpgradeSnapshot(meta);
    if (snap == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No snapshot to roll back to.')));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Roll back ${meta.name}?'),
        content: const Text(
            'This restores the most recent database snapshot (taken before the last upgrade or export). Changes since then will be lost.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Roll back')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await store.closeDb(meta.uuid);
    await snap.copy(store.dbFile(meta).path);
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('${store.dbFile(meta).path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    // Restore code + schema version from the snapshot companion (F5).
    final companion =
        File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
    if (await companion.exists()) {
      await companion.copy(store.codeFile(meta).path);
    }
    meta.schemaVersion = store.snapshotSchema(snap);
    await store.save();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${meta.name} rolled back.')));
    }
  }

  /// Revocable permissions (D8/F12/G5): shows approved permissions and
  /// network hosts with switches; revoking takes effect immediately.
  Future<void> _permissions(AppMeta meta) async {
    if (!mounted) return;
    final perms = {...meta.approvedPermissions};
    final hosts = {...meta.approvedHosts};
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${meta.name} permissions'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (perms.isEmpty && hosts.isEmpty)
                  const Text('No permissions granted. This app runs fully offline.'),
                ...perms.map((p) => SwitchListTile(
                      title: Text(p),
                      value: true,
                      onChanged: (_) async {
                        perms.remove(p);
                        meta.approvedPermissions = perms.toList();
                        await store.save();
                        setLocal(() {});
                      },
                    )),
                ...hosts.map((h) => SwitchListTile(
                      title: Text('Network: $h'),
                      value: true,
                      onChanged: (_) async {
                        hosts.remove(h);
                        meta.approvedHosts = hosts.toList();
                        await store.save();
                        setLocal(() {});
                      },
                    )),
                const SizedBox(height: 8),
                const Text(
                    'Turn off to revoke. The app keeps running; denied features simply stop working.',
                    style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Done')),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _delete(AppMeta meta) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${meta.name}?'),
        content: const Text(
            'This deletes the app, its database, and all snapshots. This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await store.deleteApp(meta);
    if (mounted) setState(() {});
  }

  Widget _thumb(AppMeta a) {
    // Real captured thumbnail from first run when available (D38).
    final thumb = store.thumbFile(a);
    if (thumb.existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(thumb,
            width: 52, height: 52, fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _initialTile(a)),
      );
    }
    return _initialTile(a);
  }

  Widget _initialTile(AppMeta a) {
    final hue = (a.contentHash.hashCode % 360).abs();
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: [
            HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.45).toColor(),
            HSLColor.fromAHSL(1, (hue + 60) % 360, 0.55, 0.35).toColor(),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        a.name.isEmpty ? '?' : a.name.characters.first.toUpperCase(),
        style: const TextStyle(
            color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Monofile'),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_fix_high),
            tooltip: 'Monofile Builder prompts',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => PromptKitScreen(store: store)),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SearchBar(
              hintText: 'Search apps and tags',
              leading: const Icon(Icons.search),
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (store.apps.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    'New app? Tap + → Paste AI output, or share a file to Monofile.',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: store.apps.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.folder_open, size: 64),
                          const SizedBox(height: 16),
                          const Text('No apps yet',
                              style: TextStyle(fontSize: 20)),
                          const SizedBox(height: 8),
                          const Text(
                              '1. Copy a Monofile Builder prompt and replace '
                              'the idea placeholder at its end.\n'
                              '2. Paste it into any AI and send.\n'
                              '3. Paste the AI\'s reply back here — Monofile '
                              'cleans it and installs only the app file.',
                              textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            icon: const Icon(Icons.auto_fix_high),
                            label: const Text('Copy a Builder prompt'),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      PromptKitScreen(store: store)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            icon: const Icon(Icons.paste),
                            label: const Text('Paste AI output'),
                            onPressed: _importFromPaste,
                          ),
                        ],
                      ),
                    ),
                  )
                : visible.isEmpty
                    ? const Center(child: Text('Nothing matches your search.'))
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (ctx, i) {
                          final a = visible[i];
                          return ListTile(
                            leading: ExcludeSemantics(child: _thumb(a)),
                            title: Text(a.name),
                            subtitle: Text(
                                'v${a.version} · ${a.format == 'python' ? 'Python app' : a.format == 'hybrid' ? 'Hybrid app' : 'Web app'} · opened ${a.lastOpenedAt.toIso8601String().substring(0, 10)}'
                                '${a.tags.isEmpty ? '' : '\n${a.tags.join(', ')}'}'),
                            trailing: PopupMenuButton<String>(
                              tooltip: 'App options',
                              onSelected: (v) async {
                                switch (v) {
                                  case 'export_data':
                                    await _export(a, withData: true);
                                  case 'export_code':
                                    await _export(a, withData: false);
                                  case 'permissions':
                                    await _permissions(a);
                                  case 'tags':
                                    await _editTags(a);
                                  case 'rollback':
                                    await _rollback(a);
                                  case 'delete':
                                    await _delete(a);
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                    value: 'export_data',
                                    child: Row(children: [
                                      Icon(Icons.upload_file),
                                      SizedBox(width: 12),
                                      Text('Export with data')
                                    ])),
                                const PopupMenuItem(
                                    value: 'export_code',
                                    child: Row(children: [
                                      Icon(Icons.code),
                                      SizedBox(width: 12),
                                      Text('Export code only')
                                    ])),
                                const PopupMenuItem(
                                    value: 'permissions',
                                    child: Row(children: [
                                      Icon(Icons.shield_outlined),
                                      SizedBox(width: 12),
                                      Text('Permissions')
                                    ])),
                                const PopupMenuItem(
                                    value: 'tags',
                                    child: Row(children: [
                                      Icon(Icons.sell_outlined),
                                      SizedBox(width: 12),
                                      Text('Edit tags')
                                    ])),
                                const PopupMenuItem(
                                    value: 'rollback',
                                    child: Row(children: [
                                      Icon(Icons.history),
                                      SizedBox(width: 12),
                                      Text('Roll back database')
                                    ])),
                                PopupMenuItem(
                                    value: 'delete',
                                    child: Row(children: [
                                      Icon(Icons.delete_outline,
                                          color: Colors.red.shade700),
                                      const SizedBox(width: 12),
                                      Text('Delete app',
                                          style: TextStyle(
                                              color: Colors.red.shade700))
                                    ])),
                              ],
                            ),
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => RunnerScreen(
                                        store: store, app: a)),
                              );
                              if (mounted) setState(() {});
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
      floatingActionButton: PopupMenuButton<String>(
        tooltip: 'Add an app',
        onSelected: (v) {
          if (v == 'file') _importFromFile();
          if (v == 'paste') _importFromPaste();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'file', child: Text('Open .html/.py file')),
          PopupMenuItem(value: 'paste', child: Text('Paste AI output')),
        ],
        child: const SizedBox(
          width: 56,
          height: 56,
          child: Card(
            shape: CircleBorder(),
            color: Colors.teal,
            child: Icon(Icons.add, color: Colors.white, size: 28),
          ),
        ),
      ),
    );
  }
}
