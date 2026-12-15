import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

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

  String _designThemeSubtitle(String? id) {
    if (id == null || id == 'none') return 'No theme - let the AI decide';
    if (id == 'custom') return 'Custom (last used)';
    return designThemeById(id)?.label ?? 'No theme - let the AI decide';
  }
}
