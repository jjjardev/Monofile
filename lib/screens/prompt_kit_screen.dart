import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../prompt_kit.dart';
import '../storage.dart';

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
          width: MediaQuery.of(ctx).size.width > 592
              ? 560
              : MediaQuery.of(ctx).size.width - 48,
          child: SingleChildScrollView(
            child: SelectableText(text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => SharePlus.instance.share(ShareParams(text: text, subject: title)),
            child: const Text('Share'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Prompt copied.')));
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
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Install an app first, then improve it.')));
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
                    .map((a) => SimpleDialogOption(
                          onPressed: () => Navigator.pop(ctx, a),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.name),
                              Text(
                                '${a.format} · v${a.version} · schema ${a.schemaVersion}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ))
                    .toList(),
              ),
            ),
          ),
        ],
      ),
    );
    if (app == null || !mounted) return;
    // Ask what should change BEFORE generating, so the prompt ends with
    // the user's own description (standard format for every prompt).
    final changeController = TextEditingController();
    final includeRowsNotifier = ValueNotifier<bool>(_includeRows);
    final changeRequest = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Improve ${app.name}'),
        content: SizedBox(
          width: MediaQuery.of(ctx).size.width > 492
              ? 460
              : MediaQuery.of(ctx).size.width - 48,
          height: 300,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Describe the change you want (it goes at the end of the prompt for the AI):'),
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  controller: changeController,
                  maxLines: null,
                  expands: true,
                  autofocus: true,
                  decoration: const InputDecoration(
                      hintText: 'e.g. Add a search box and a dark mode toggle…',
                      border: OutlineInputBorder()),
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: includeRowsNotifier,
                builder: (context, includeRowsLocal, child) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include sample rows'),
                subtitle: const Text(
                    'Off by default. Sample rows can contain personal data and are sent to the external AI when you copy the prompt. The database schema (table shapes only) is always included.'),
                value: includeRowsLocal,
                onChanged: (v) async {
                  if (v) {
                    final ok = await showDialog<bool>(
                      context: ctx,
                      builder: (dctx) => AlertDialog(
                        title: const Text('Include sample rows?'),
                        content: const Text(
                            'Rows from this app will be included in the prompt you copy and sent to an external AI. Only turn this on if you are comfortable sharing that data.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(dctx, false),
                              child: const Text('Keep off')),
                          FilledButton(
                              onPressed: () => Navigator.pop(dctx, true),
                              child: const Text('Include rows')),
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
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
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
    final manifestJson = jsonEncode({
      'name': app.name,
      'version': app.version,
      'schemaVersion': app.schemaVersion,
      'manifestId': app.manifestId,
    });
    final prompt = buildImprovePrompt(
      code: code,
      manifestJson: manifestJson,
      schemaVersion: app.schemaVersion,
      includeSampleRows: _includeRows,
      sampleRowsText: rowsText,
      schemaText: schemaText,
      changeRequest: changeRequest,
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
          width: MediaQuery.of(ctx).size.width > 552
              ? 520
              : MediaQuery.of(ctx).size.width - 48,
          height: MediaQuery.of(context).size.height * 0.65,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'Paste the complete existing .html, .py or hybrid file, choose it from your files, or paste from the clipboard. It goes into the prompt for the AI, which rewrites it in Monofile format.'),
                const SizedBox(height: 12),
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
                        sourceController.text =
                            utf8.decode(bytes, allowMalformed: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.paste),
                      label: const Text('Paste'),
                      onPressed: () async {
                        final data =
                            await Clipboard.getData('text/plain');
                        if (data?.text != null && data!.text!.isNotEmpty) {
                          sourceController.text = data.text!;
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 190,
                  child: TextField(
                    controller: sourceController,
                    maxLines: null,
                    expands: true,
                    autofocus: true,
                    decoration: const InputDecoration(
                        hintText: 'Paste the existing file here...',
                        border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(height: 4),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: sourceController,
                  builder: (context, v, child) => Text(
                    v.text.trim().isEmpty
                        ? 'No source file yet'
                        : '${v.text.length} characters',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                      labelText: 'Notes for the AI (optional)',
                      hintText:
                          'e.g. Keep the dark theme; the sync button must stay',
                      border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: sourceController,
            builder: (context, v, child) => FilledButton(
              onPressed:
                  v.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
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
          notes: notesController.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Monofile Builder')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('How to use',
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _step(1, 'Tap a prompt below and copy it.'),
          _step(2,
              'Replace the <describe your app here> placeholder at the end with your app idea.'),
          _step(3, 'Paste it into any AI (ChatGPT, Claude, Gemini, …) and send.'),
          _step(4,
              'Copy the AI\'s file back into Monofile (paste or share): it runs offline with its own private database.'),
          const SizedBox(height: 8),
          Text('Prompt stamp: $promptVersionStamp',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          // Sample-rows opt-in lives inside the Improve dialog now
          // (scoped to that prompt, with its privacy warning). UX-30.
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: 'Fix, extend or redesign an installed app. Sends its real code and database schema, with your requested change at the end. Sample rows only if you opt in during setup.',
            onTap: _improve,
          ),
          _tile(
            icon: Icons.transform,
            title: 'Convert a file to Monofile',
            subtitle: 'Turn an existing .html, .py or hybrid file into Monofile format: header and manifest added, localStorage or file storage moved to the private database, network hosts declared, remote scripts inlined. Paste the source file and we build the prompt.',
            onTap: _convert,
          ),
          _tile(
            icon: Icons.web,
            title: 'New HTML app',
            subtitle: 'Create a web app in one HTML file: page, styles and logic inline, with private saved data in its own database built in',
            onTap: () => _showPrompt('New HTML app', variantNewHtml()),
          ),
          _tile(
            icon: Icons.terminal,
            title: 'New Python app',
            subtitle: 'Create a Python app or command-line tool: standard library only, with database access, UI helpers and a run console built in',
            onTap: () => _showPrompt('New Python app', variantNewPython()),
          ),
          _tile(
            icon: Icons.merge_type,
            title: 'New hybrid app',
            subtitle: 'Create one file with an HTML interface and Python logic: the page and the Python code can call each other',
            onTap: () => _showPrompt('New hybrid app', variantHybrid()),
          ),
        ],
      ),
    );
  }

  Widget _step(int n, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            child: Text('$n', style: const TextStyle(fontSize: 12)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
