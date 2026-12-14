import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../prompt_kit.dart';
import '../step_row.dart';
import '../storage.dart';
import '../theme/app_tokens.dart';

class PromptKitScreen extends StatefulWidget {
  final MonofileStore store;
  const PromptKitScreen({super.key, required this.store});

  @override
  State<PromptKitScreen> createState() => _PromptKitScreenState();
}

class _PromptKitScreenState extends State<PromptKitScreen> {
  bool _includeRows = false;

  Future<void> _showPrompt(String title, String text) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: dialogWidth(ctx),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Placeholder warning (UX4-09): the "Write it in the AI
                // instead" path ships the literal placeholder — say so
                // here instead of letting the user discover it abroad.
                if (text.contains('<describe your app here>')) ...[
                  Text(
                    'Your idea is not included — add it in the AI chat before sending (replace the <describe your app here> line).',
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                SelectableText(
                  text,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            // Consistent with Copy: action first, dialog closes after.
            onPressed: () async {
              await SharePlus.instance.share(
                ShareParams(text: text, subject: title),
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Share'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Prompt copied. Paste it into any AI chat and send.',
                    ),
                  ),
                );
              }
            },
            child: const Text('Copy prompt'),
          ),
        ],
      ),
    );
  }

  Future<void> _improve() async {
    if (widget.store.apps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Install an app first, then improve it.')),
      );
      return;
    }
    final app = await showDialog<dynamic>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Improve which app?'),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: widget.store.apps
                    .map(
                      (a) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, a),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.name),
                            Text(
                              '${formatLabel(a.format)} · v${a.version} · saved-data version ${a.schemaVersion}',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ],
      ),
    );
    if (app == null || !mounted) return;
    // Sample-rows opt-in never carries across apps (Stage-2 F-12).
    _includeRows = false;
    // Ask what should change BEFORE generating, so the prompt ends with
    // the user's own description (standard format for every prompt).
    final changeController = TextEditingController();
    final includeRowsNotifier = ValueNotifier<bool>(_includeRows);
    final changeRequest = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Improve ${app.name}'),
        // Scrollable, grows to content (A5-3): fixed 300dp overflowed
        // at large text scales with the long switch subtitle.
        content: SizedBox(
          width: dialogWidth(ctx),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.6,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Describe the change you want (it goes at the end of the prompt for the AI):',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 140,
                    child: TextField(
                      controller: changeController,
                      maxLines: null,
                      expands: true,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Change you want',
                        hintText:
                            'e.g. Add a search box and a dark mode toggle…',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: includeRowsNotifier,
                    builder: (context, includeRowsLocal, child) => SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Include sample rows'),
                      subtitle: const Text(
                        'Off by default. Sample rows can contain personal data and are sent to the external AI when you copy the prompt. The database schema (table shapes only) is always included.',
                      ),
                      value: includeRowsLocal,
                      onChanged: (v) async {
                        if (v) {
                          final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (dctx) => AlertDialog(
                              title: const Text('Include sample rows?'),
                              content: const Text(
                                'Rows from this app will be included in the prompt you copy and sent to an external AI. Only turn this on if you are comfortable sharing that data.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dctx, false),
                                  child: const Text('Keep off'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(dctx, true),
                                  child: const Text('Include rows'),
                                ),
                              ],
                            ),
                          );
                          if (ok != true) return;
                        }
                        includeRowsNotifier.value = v;
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: changeController,
            builder: (context, val, child) => FilledButton(
              onPressed: val.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, changeController.text),
              child: const Text('Create prompt'),
            ),
          ),
        ],
      ),
    );
    if (changeRequest == null || !mounted) return;
    _includeRows = includeRowsNotifier.value;
    final code = await widget.store.codeFile(app).readAsString();
    // Schema shape always; sample rows only when opted in (F-01).
    final schemaText = await widget.store.sampleSchemaAndRows(app);
    final rowsText = _includeRows
        ? await widget.store.sampleSchemaAndRows(app, includeRows: true)
        : '';
    // The REAL manifest (Stage-2 F-4): parse the stored file and use
    // the one canonical serialization, so Improve embeds id/minHost/
    // permissions/network/migrations exactly as the runner path does.
    final parsed = parseManifest(code);
    final manifestJson = jsonEncode(
      (parsed ?? syntheticManifestFor(app)).toJson(),
    );
    final prompt = buildImprovePrompt(
      code: code,
      manifestJson: manifestJson,
      schemaVersion: app.schemaVersion,
      includeSampleRows: _includeRows,
      sampleRowsText: rowsText,
      schemaText: schemaText,
      changeRequest: changeRequest,
      runtime: app.format,
    );
    if (!mounted) return;
    await _showPrompt('Improve ${app.name}', prompt);
  }

  Future<void> _convert() async {
    if (!mounted) return;
    final sourceController = TextEditingController();
    final notesController = TextEditingController();
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Convert a file to Monofile'),
        content: SizedBox(
          width: dialogWidth(ctx),
          height: MediaQuery.of(context).size.height * 0.65,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Paste the complete existing .html, .py or hybrid file, choose it from your files, or paste from the clipboard. It goes into the prompt for the AI, which rewrites it in Monofile format.',
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Choose file'),
                      onPressed: () async {
                        final picked = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['html', 'htm', 'py', 'txt'],
                        );
                        if (picked.isEmpty) return;
                        final bytes = await picked.single.readAsBytes();
                        sourceController.text = utf8.decode(
                          bytes,
                          allowMalformed: true,
                        );
                      },
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.paste),
                      label: const Text('Paste'),
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text != null && data!.text!.isNotEmpty) {
                          sourceController.text = data.text!;
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                SizedBox(
                  height: 190,
                  child: TextField(
                    controller: sourceController,
                    maxLines: null,
                    expands: true,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Paste the existing file here...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: sourceController,
                  builder: (context, v, child) => Text(
                    v.text.trim().isEmpty
                        ? 'No source file yet'
                        : '${v.text.length} characters',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: notesController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Notes for the AI (optional)',
                    hintText:
                        'e.g. Keep the dark theme; the sync button must stay',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: sourceController,
            builder: (context, v, child) => FilledButton(
              onPressed: v.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Create prompt'),
            ),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    await _showPrompt(
      'Convert to Monofile',
      buildConverterPrompt(
        sourceCode: sourceController.text,
        notes: notesController.text,
      ),
    );
  }

  /// New-app flow (Stage-2 F-1): describe the app HERE, in Monofile,
  /// so the copied prompt already ends with the user's idea instead
  /// of a placeholder to edit inside the AI chat.
  Future<void> _newApp(
    String title,
    String Function({String idea}) build,
  ) async {
    final ideaController = TextEditingController();
    final idea = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: dialogWidth(ctx),
          // Scrollable so the actions row can never be squeezed over
          // the field when the keyboard is up (Stage-2 device find).
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'What should this app do? 1-3 sentences: what it does, who it is for, and what it must save or show.',
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: ideaController,
                  maxLines: 4,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Your app idea',
                    hintText:
                        'e.g. A checklist for my workshop inspections, with photos notes saved per job',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Write it in the AI instead'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: ideaController,
            builder: (context, val, child) => FilledButton(
              onPressed: val.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, ideaController.text),
              child: const Text('Create prompt'),
            ),
          ),
        ],
      ),
    );
    if (idea == null || !mounted) return;
    await _showPrompt(title, build(idea: idea));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Monofile Builder')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'How to use',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.md),
          _step(1, 'Tap a prompt below and copy it.'),
          _step(
            2,
            'Describe your app right in the prompt setup; it goes at the end of the copied prompt for the AI.',
          ),
          _step(
            3,
            'Paste it into any AI (ChatGPT, Claude, Gemini, …) and send.',
          ),
          _step(
            4,
            'Copy the AI\'s file back into Monofile (paste or share): it runs offline with its own private database.',
          ),
          const SizedBox(height: AppSpacing.lg),
          // Start-here first (Stage-2 F-2): the first-run path is New;
          // Improve/Convert need an existing file and come last.
          _tile(
            icon: Icons.web,
            title: 'New HTML app',
            subtitle:
                'Start here — create a web app in one HTML file: page, styles and logic inline, with private saved data in its own database built in',
            onTap: () => _newApp('New HTML app', variantNewHtml),
          ),
          _tile(
            icon: Icons.terminal,
            title: 'New Python app',
            subtitle:
                'Choose Python only for command-line tools or logic-heavy apps: one Python file with database access and a run console. First run loads the bundled runtime (a few seconds), then it is instant',
            onTap: () => _newApp('New Python app', variantNewPython),
          ),
          _tile(
            icon: Icons.merge_type,
            title: 'New hybrid app',
            subtitle:
                'Choose this when the interface is a web page but the working-out is Python: one file whose page and Python code can call each other',
            onTap: () => _newApp('New hybrid app', variantHybrid),
          ),
          _tile(
            icon: Icons.transform,
            title: 'Convert a file to Monofile',
            subtitle:
                'Turn an existing .html, .py or hybrid file into a Monofile app: we add Monofile\'s file header, move browser-saved data into the private database, and list exactly which network hosts it uses. Paste the source file and we build the prompt.',
            onTap: _convert,
          ),
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: widget.store.apps.isEmpty
                ? 'Fix, extend or redesign an installed app. Install or build an app first, then Improve appears here.'
                : 'Fix, extend or redesign an installed app. Sends its real code and saved-data layout, with your requested change at the end. Sample rows only if you opt in during setup.',
            onTap: widget.store.apps.isEmpty ? null : _improve,
          ),
        ],
      ),
    );
  }

  Widget _step(int n, String text) => StepRow(n: n, text: text);

  Widget _tile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
        ),
        title: Text(title),
        subtitle: Text(subtitle),
        // No chevron on the disabled Improve tile (UX4-09): it looked
        // tappable while onTap was null — a dead tap.
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
