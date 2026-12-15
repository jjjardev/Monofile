import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../models.dart';
import '../storage.dart';
import '../theme/app_tokens.dart';

/// Visual Git timeline: newest-first restore points.
/// Restoring APPENDS a new node copied from the target: newer
/// versions stay listed below and remain restorable. No git jargon
/// in user copy: "version", "restore point", "copied from".
class HistoryScreen extends StatefulWidget {
  final MonofileStore store;
  final AppMeta app;
  const HistoryScreen({super.key, required this.store, required this.app});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<HistoryNode> _nodes = const [];
  bool _loaded = false;
  bool _busy = false;
  final _scroll = ScrollController();

  AppMeta get app => widget.app;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await widget.store.ensureGenesis(app);
    final nodes = await widget.store.loadHistory(app);
    if (!mounted) return;
    setState(() {
      _nodes = nodes.reversed.toList();
      _loaded = true;
    });
  }

  String _fmtDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}, '
        '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  Future<String> _hashFile(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  Future<bool> _verify(HistoryNode node, {required bool includeData}) async {
    final codeF = widget.store.historyNodeCode(app, node.id);
    if (!await codeF.exists() || await _hashFile(codeF) != node.codeHash) {
      return false;
    }
    if (includeData && node.hasDb) {
      final dbF = widget.store.historyNodeDb(app, node.id);
      if (!await dbF.exists() || await _hashFile(dbF) != node.dbHash) {
        return false;
      }
      if ((await widget.store.fileIntegrityProblems(dbF)).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  Future<void> _restore(HistoryNode node, {required bool includeData}) async {
    if (_busy) return;
    // Preflight: hashes + integrity before offering the restore.
    final ok = await _verify(node, includeData: includeData);
    if (!mounted) return;
    if (!ok) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore unavailable'),
          content: Text(
            'This version cannot be restored because its saved copy is damaged. Your app is unchanged.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    // Permission/host disclosure from the node's manifest.
    final nodeCode = await widget.store
        .historyNodeCode(app, node.id)
        .readAsString();
    final nodeManifest = parseManifest(nodeCode);
    final turnedOffPerms = nodeManifest == null
        ? const <String>[]
        : app.approvedPermissions
              .where((p) => !nodeManifest.declaredPermissions.contains(p))
              .toList();
    final turnedOffHosts = nodeManifest == null
        ? const <String>[]
        : app.approvedHosts
              .where((h) => !nodeManifest.declaredHosts.contains(h))
              .toList();
    final disclosure = (turnedOffPerms.isEmpty && turnedOffHosts.isEmpty)
        ? ''
        : '\n\nPermissions this version did not ask for will be turned off: '
              '${[...turnedOffPerms.map(permissionLabel), ...turnedOffHosts].join(', ')}.';
    final schemaMismatch =
        !includeData && node.codeSchemaVersion != app.schemaVersion;
    if (!mounted) return;
    final String title;
    final String body;
    final String confirmLabel;
    if (includeData && node.schemaVersion > app.schemaVersion) {
      title = 'Restore this version?';
      body =
          'This version is newer than the one running now '
          '(${schemaLabel(node.schemaVersion)} vs ${schemaLabel(app.schemaVersion)}) '
          'because it was copied from an older version. Restoring it adds it as a '
          'new version on top; the current version stays below.$disclosure';
      confirmLabel = 'Restore code + saved data';
    } else if (schemaMismatch) {
      title = 'Restore older code with newer saved data?';
      body =
          'Warning: this code expects ${schemaLabel(node.codeSchemaVersion)}, '
          'but the app now has ${schemaLabel(app.schemaVersion)}. The older code '
          'may fail to start or misread newer saved data. Restoring code + '
          'saved data together is the safe option. Saved data itself is not '
          'changed by this choice.$disclosure';
      confirmLabel = 'Restore code only anyway';
    } else if (includeData) {
      title = 'Restore this version?';
      body =
          'App code and saved data return to ${node.label}, ${_fmtDate(node.createdAt)} '
          '(app v${node.version}, ${schemaLabel(node.schemaVersion)}). Changes made '
          'since then stop being the live version - but nothing is deleted: the '
          'version you have now stays in the list as a new restore point, and you '
          'can restore it again any time.$disclosure';
      confirmLabel = 'Restore code + saved data';
    } else {
      title = 'Restore code only?';
      body =
          'Only the code returns to ${node.label} (app v${node.version}). '
          'Saved data stays exactly as it is (${schemaLabel(app.schemaVersion)}).'
          '$disclosure';
      confirmLabel = 'Restore code only';
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          if (schemaMismatch)
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Restore code + saved data instead'),
            ),
          FilledButton(
            style: schemaMismatch
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed == null && schemaMismatch) {
      return _restore(node, includeData: true);
    }
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final stage = ValueNotifier<String>('Saving the current version...');
    BuildContext? busyCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) {
          busyCtx = dctx;
          return AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(
                  semanticsLabel: 'Restoring ${app.name}',
                ),
                const SizedBox(height: AppSpacing.lg),
                ValueListenableBuilder<String>(
                  valueListenable: stage,
                  builder: (_, v, _) => Semantics(
                    container: true,
                    liveRegion: true,
                    label: v,
                    child: Text(v),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    try {
      stage.value = 'Restoring...';
      await widget.store.restoreNode(app, node.id, includeData: includeData);
      stage.value = 'Checking the restored version...';
    } catch (e) {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              isOutOfSpaceError(e) ? 'Not enough free space' : 'Restore failed',
            ),
            content: Text(
              isOutOfSpaceError(e)
                  ? 'There is not enough free space to restore safely. Free up some space, then try again. Your app is unchanged.'
                  : e is StateError
                  ? e.message
                  : 'The restore hit a problem. Reopen Monofile and it will finish from the saved copy; the app may be temporarily unavailable until then.\n\nDetails: ${logSafeLine(e)}',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    } finally {
      stage.dispose();
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) setState(() => _busy = false);
    }
    await _load();
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${node.label}. Added as a new current version - the previous version is still in the list below.',
          ),
        ),
      );
    }
  }

  Widget _badge(String label, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: error ? scheme.errorContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: error ? scheme.onErrorContainer : scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _metaRow(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byId = {for (final n in _nodes) n.id: n};
    final totalBytes = _nodes.fold<int>(
      0,
      (s, n) => s + n.codeBytes + n.dbBytes,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Version history')),
      body: !_loaded
          ? const Center(
              child: CircularProgressIndicator(
                semanticsLabel: 'Loading version history',
              ),
            )
          : ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        const Text(
                          'Every upgrade saves a restore point first. Restoring adds a new version copied from an older one - your newer versions stay below and can be restored later.',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                // Current live pseudo-node (never stored separately).
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _badge('Current'),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'Running now',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _metaRow(
                          Icons.new_releases_outlined,
                          'App v${app.version} - ${schemaLabel(app.schemaVersion)}',
                        ),
                        FutureBuilder(
                          future: widget.store.appSizes(app),
                          builder: (context, snap) {
                            if (!snap.hasData) {
                              return _metaRow(
                                Icons.sd_storage_outlined,
                                'Measuring...',
                              );
                            }
                            final s = snap.data!;
                            return _metaRow(
                              Icons.sd_storage_outlined,
                              'Code ${formatBytes(s.codeBytes)} - Saved data ${formatBytes(s.dbBytes + s.walBytes + s.shmBytes)}',
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                if (_nodes.isEmpty) ...[
                  const SizedBox(height: AppSpacing.xxl),
                  Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Icon(
                        Icons.history,
                        size: 40,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'No restore points yet',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  const Text(
                    'When you upgrade this app, Monofile first saves the current code and saved data here, so you can return to it.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Center(
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              setState(() => _busy = true);
                              try {
                                await widget.store.recordCurrentState(
                                  app,
                                  reason: HistoryReason.bootstrap,
                                  label: 'Saved manually',
                                );
                              } catch (_) {}
                              if (mounted) setState(() => _busy = false);
                              await _load();
                            },
                      child: const Text('Save current version'),
                    ),
                  ),
                ],
                for (final node in _nodes) ...[
                  const SizedBox(height: AppSpacing.md),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.xs,
                            children: [
                              if (node.parentId == null)
                                _badge('First version'),
                              if (node.restoredFromId != null)
                                _badge('Restored copy'),
                            ],
                          ),
                          if (node.parentId == null ||
                              node.restoredFromId != null)
                            const SizedBox(height: AppSpacing.sm),
                          Text(
                            node.label,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          MergeSemantics(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _metaRow(
                                  Icons.schedule,
                                  '${_fmtDate(node.createdAt)} - app v${node.version} - ${schemaLabel(node.schemaVersion)}',
                                ),
                                _metaRow(
                                  Icons.sd_storage_outlined,
                                  'Code ${formatBytes(node.codeBytes)} - Saved data ${formatBytes(node.dbBytes)}',
                                ),
                                _metaRow(
                                  Icons.tag,
                                  'File ${node.codeHash.substring(0, node.codeHash.length > 12 ? 12 : node.codeHash.length)}...',
                                ),
                                if (node.parentId == null)
                                  _metaRow(
                                    Icons.flag_outlined,
                                    'First version - nothing before this.',
                                  )
                                else
                                  _metaRow(
                                    Icons.call_merge,
                                    'After: ${byId[node.parentId]?.label ?? 'an earlier version'}',
                                  ),
                                if (node.restoredFromId != null)
                                  _metaRow(
                                    Icons.content_copy,
                                    'Copied from ${byId[node.restoredFromId]?.label ?? 'an earlier version'}',
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              Semantics(
                                container: true,
                                button: true,
                                enabled: !(_busy || !node.hasDb),
                                label:
                                    'Restore code + saved data for ${node.label}',
                                child: ExcludeSemantics(
                                  child: FilledButton(
                                    onPressed: _busy || !node.hasDb
                                        ? null
                                        : () =>
                                              _restore(node, includeData: true),
                                    child: const Text(
                                      'Restore code + saved data',
                                    ),
                                  ),
                                ),
                              ),
                              Semantics(
                                container: true,
                                button: true,
                                enabled: !_busy,
                                label: 'Restore code only for ${node.label}',
                                child: ExcludeSemantics(
                                  child: OutlinedButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _restore(
                                            node,
                                            includeData: false,
                                          ),
                                    child: const Text('Restore code only'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (!node.hasDb)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppSpacing.sm,
                              ),
                              child: Text(
                                'No saved-data copy in this version, so only its code can be restored.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          Semantics(
                            container: true,
                            label: 'Details for ${node.label}',
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              childrenPadding: EdgeInsets.zero,
                              title: const Text('Details'),
                              children: [
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: SelectableText(
                                    'Code file ID: ${node.codeHash}\n'
                                    '${node.dbHash != null ? 'Saved-data file ID: ${node.dbHash}\n' : ''}'
                                    'Saved version ID: ${node.id}\n'
                                    'Source: ${node.source}\n'
                                    'Code: ${node.codeBytes} bytes - Saved data: ${node.dbBytes} bytes',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'Keeps the newest $kHistoryKeepNodes versions and up to ${formatBytes(kHistoryMaxBytes)} per app; older versions may be removed to save space. History here: ${formatBytes(totalBytes)}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
    );
  }
}
