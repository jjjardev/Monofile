import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../encrypted_backup.dart';
import '../encrypted_library.dart';
import '../models.dart';
import '../prompt_kit.dart';
import '../storage.dart';
import '../theme/app_tokens.dart';
import 'prompt_kit_screen.dart';

/// Settings surface: appearance, design theme, custom
/// prompts, and the About section. Replaces the old About dialog;
/// the AppBar gear icon replaced the info icon.
class SettingsScreen extends StatefulWidget {
  final MonofileStore store;
  final VoidCallback onShowWelcome;
  const SettingsScreen({
    super.key,
    required this.store,
    required this.onShowWelcome,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late bool _libraryGrid;

  MonofileStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _libraryGrid = store.prefs.libraryGrid;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text('Appearance', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: store.themeModeNotifier,
            builder: (context, mode, _) => SegmentedButton<ThemeMode>(
              style: SegmentedButton.styleFrom(minimumSize: const Size(64, 48)),
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('System')),
                ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
              ],
              selected: {mode},
              onSelectionChanged: (s) => unawaited(store.setThemeMode(s.first)),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'System follows the Light or Dark setting on your phone.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.xxl),
          Text('Library display', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          SegmentedButton<bool>(
            style: SegmentedButton.styleFrom(minimumSize: const Size(64, 48)),
            segments: const [
              ButtonSegment(value: false, label: Text('List')),
              ButtonSegment(value: true, label: Text('Grid')),
            ],
            selected: {_libraryGrid},
            onSelectionChanged: (s) {
              setState(() => _libraryGrid = s.first);
              unawaited(store.setLibraryGrid(s.first));
            },
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Grid shows app cards with their screenshots. The same switch is on the library search bar. Pinned apps always stay at the top of either view.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.xxl),
          Text('Monofile Builder', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Design theme'),
            subtitle: Text(_designThemeSubtitle(store.prefs.lastDesignThemeId)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final picked = await showDesignThemeDialog(
                context,
                initialId: store.prefs.lastDesignThemeId ?? 'none',
              );
              if (picked == null) return;
              await store.setLastDesignThemeId(picked);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Custom prompts'),
            subtitle: const Text('Prompts you saved in Monofile Builder'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CustomPromptsScreen(store: store),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xxl),
          Text('Move my apps', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Move every app and its saved data to another phone in one encrypted file. Nothing uploads anywhere unless you share the file yourself. Moving never deletes apps on this phone.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            icon: const Icon(Icons.upload_file),
            label: const Text('Create move file'),
            onPressed: () => unawaited(_createMoveFile()),
          ),
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Receive a move file'),
            onPressed: () => unawaited(_receiveMoveFile()),
          ),
          const SizedBox(height: AppSpacing.xxl),
          Text('About', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          Text('Monofile $kHostVersion'),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'Runs your single-file apps fully offline - no account, no servers. Each app keeps its own private database on this device.',
          ),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'Permissions: apps ask before using notifications or the network. Change them anytime via the menu beside an app in your library, then Permissions.',
          ),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'Backups: use Export with data or Export encrypted backup from an app menu. That exported file is your backup copy - keep it somewhere safe.',
          ),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'Version history: every upgrade, restore and import keeps a snapshot you can return to from the menu beside an app.',
          ),
          const SizedBox(height: AppSpacing.lg),
          OutlinedButton.icon(
            icon: const Icon(Icons.auto_fix_high),
            label: const Text('Show the welcome guide'),
            onPressed: widget.onShowWelcome,
          ),
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            icon: const Icon(Icons.feedback_outlined),
            label: const Text('Send feedback'),
            onPressed: () {
              unawaited(
                SharePlus.instance.share(
                  ShareParams(
                    text:
                        'Monofile $kHostVersion feedback\n\n'
                        'What were you trying to do? What happened instead?\n',
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // Move-my-apps flows (rev2). Both directions stream through temp
  // files; the whole library is never held in memory.
  Future<String?> _askMovePassword({required bool confirm}) async {
    final pw = TextEditingController();
    final pw2 = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
            confirm ? 'Protect the move file' : 'Unlock the move file',
          ),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  confirm
                      ? 'Set a password for this move file. If you forget it, this file cannot be opened. Monofile does not keep a copy of it.'
                      : 'Only unlock move files you created. Enter the password set on the other phone.',
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: pw,
                  autofocus: true,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  textInputAction: confirm
                      ? TextInputAction.next
                      : TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setLocal(() {}),
                ),
                if (confirm) ...[
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: pw2,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Confirm password',
                      border: const OutlineInputBorder(),
                      errorText: pw2.text.isNotEmpty && pw2.text != pw.text
                          ? 'Those passwords do not match'
                          : null,
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: pw.text.isNotEmpty && (!confirm || pw.text == pw2.text)
                  ? () => Navigator.pop(ctx, pw.text)
                  : null,
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    final value = result;
    pw.dispose();
    pw2.dispose();
    return value;
  }

  Future<T> _withBusy<T>(String label, Future<T> Function() run) async {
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
                CircularProgressIndicator(semanticsLabel: label),
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: label,
                  child: Text(label),
                ),
              ],
            ),
          );
        },
      ),
    );
    try {
      return await run();
    } finally {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
    }
  }

  void _moveSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _createMoveFile() async {
    if (store.apps.isEmpty) {
      _moveSnack('No apps to move yet. Install an app first.');
      return;
    }
    final password = await _askMovePassword(confirm: true);
    if (password == null || !mounted) return;
    try {
      final count = await _withBusy('${store.apps.length} apps', () async {
        final dir = await getTemporaryDirectory();
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final file = File('${dir.path}/monofile-move-$stamp.monofilelib');
        final n = await createLibraryBundle(
          store,
          password: password,
          output: file,
        );
        return (n, file);
      });
      final file = count.$2;
      final shared = await SharePlus.instance
          .share(
            ShareParams(
              files: [XFile(file.path, mimeType: 'application/octet-stream')],
              text:
                  'Monofile move file (${count.$1} apps). Keep the password safe: without it this file cannot be opened.',
            ),
          )
          .then((r) => r.status == ShareResultStatus.success)
          .timeout(const Duration(seconds: 20), onTimeout: () => true);
      _moveSnack(
        shared
            ? 'Move file ready. Pick where to save it in the share sheet.'
            : 'Share cancelled: no move file was saved outside the app.',
      );
    } catch (e) {
      _moveSnack(
        isOutOfSpaceError(e)
            ? 'Creating the move file failed: not enough free space on this device.'
            : 'Creating the move file failed: ${logSafeLine(e)}',
      );
    }
  }

  Future<void> _receiveMoveFile() async {
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked.isEmpty || !mounted) return;
    final pickedFile = picked.single;
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final bundleFile = File('${dir.path}/move-in-$stamp.monofilelib');
    try {
      if (pickedFile.path != null) {
        await File(pickedFile.path!).copy(bundleFile.path);
      } else {
        _moveSnack('Could not open that file.');
        return;
      }
    } catch (e) {
      _moveSnack('Could not open that file: ${logSafeLine(e)}');
      return;
    }
    final password = await _askMovePassword(confirm: false);
    if (password == null || !mounted) return;
    final staging = Directory('${dir.path}/move-staging-$stamp');
    try {
      final plain = await _withBusy('Opening move file', () async {
        return decryptLibraryBundle(
          bundleFile,
          password: password,
          stagingDir: staging,
        );
      });
      final (manifest, payloadStart) = await readLibraryPlainManifest(plain);
      if (manifest.apps.isEmpty) {
        _moveSnack('That move file has no apps in it.');
        return;
      }
      final plan = planLibraryMove(store.apps, manifest);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Move these apps?'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in plan)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.entry.name),
                        subtitle: Text(
                          [
                            '${item.actionLabel}. ${item.reason}.',
                            if (item.entry.approvedPermissions.isNotEmpty)
                              'Asks for: ${item.entry.approvedPermissions.join(', ')}',
                            if (item.entry.approvedHosts.isNotEmpty)
                              'Network: ${item.entry.approvedHosts.join(', ')}',
                          ].join('\n'),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.md),
                    const Text(
                      'Permissions and network hosts in the file are requests only. Nothing runs until you confirm here, and moving never deletes apps on this phone.',
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Move these apps'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final (moved, failures) = await _withBusy('Moving apps', () async {
        return applyLibraryMove(
          store,
          plainFile: plain,
          manifest: manifest,
          payloadStart: payloadStart,
          plan: plan,
        );
      });
      if (mounted) setState(() {});
      _moveSnack(
        failures.isEmpty
            ? 'Moved $moved ${moved == 1 ? 'app' : 'apps'} to this phone.'
            : 'Moved $moved app(s). ${failures.length} need attention: ${failures.join('; ')}',
      );
    } on BakAuthException {
      _moveSnack(
        'That password did not unlock this move file, or the file is damaged.',
      );
    } on FormatException catch (e) {
      _moveSnack('That file cannot be opened: ${logSafeLine(e)}');
    } catch (e) {
      _moveSnack(
        isOutOfSpaceError(e)
            ? 'Moving failed: not enough free space on this device.'
            : 'Moving failed: ${logSafeLine(e)}',
      );
    } finally {
      try {
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
      } catch (_) {}
      try {
        if (await bundleFile.exists()) await bundleFile.delete();
      } catch (_) {}
    }
  }

  String _designThemeSubtitle(String? id) {
    if (id == null || id == 'none') return 'No theme - let the AI decide';
    if (id == 'custom') return 'Custom (last used)';
    return designThemeById(id)?.label ?? 'No theme - let the AI decide';
  }
}
