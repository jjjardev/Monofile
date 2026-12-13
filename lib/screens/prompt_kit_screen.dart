import 'dart:convert';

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
          width: 560,
          child: SingleChildScrollView(
            child: SelectableText(text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => SharePlus.instance.share(ShareParams(text: text, subject: title)),
            child: const Text('Share'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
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
        children: widget.store.apps
            .map((a) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, a),
                  child: Text('${a.name} (schema ${a.schemaVersion})'),
                ))
            .toList(),
      ),
    );
    if (app == null || !mounted) return;
    // Ask what should change BEFORE generating, so the prompt ends with
    // the user's own description (standard format for every prompt).
    final changeController = TextEditingController();
    final changeRequest = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Improve ${app.name}'),
        content: SizedBox(
          width: 460,
          height: 180,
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
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, changeController.text),
              child: const Text('Create prompt')),
        ],
      ),
    );
    if (changeRequest == null || !mounted) return;
    final code = await widget.store.codeFile(app).readAsString();
    final schemaText = await widget.store
        .sampleSchemaAndRows(app, includeRows: _includeRows);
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
      sampleRowsText: schemaText,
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
          width: 520,
          height: MediaQuery.of(context).size.height * 0.65,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'Paste the complete existing .html, .py or hybrid file. It goes into the prompt for the AI, which rewrites it in Monofile format.'),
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
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create prompt')),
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
          Card(
            child: SwitchListTile(
              title: const Text('Include sample rows in Improve prompt'),
              subtitle: const Text(
                  'Off by default. Sample rows can contain personal data and are sent to the external AI when you copy the prompt.'),
              value: _includeRows,
              onChanged: (v) async {
                if (!v) {
                  setState(() => _includeRows = false);
                  return;
                }
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Include sample rows?'),
                    content: const Text(
                        'Rows from the app you pick will be included in the prompt you copy and sent to an external AI. Only turn this on if you are comfortable sharing that data.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Keep off')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Include rows')),
                    ],
                  ),
                );
                if (ok == true && mounted) setState(() => _includeRows = true);
              },
            ),
          ),
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: 'Fix, extend or redesign an installed app. Sends its real code and database schema, with your requested change at the end. Sample rows are included only if you opted in above.',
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
