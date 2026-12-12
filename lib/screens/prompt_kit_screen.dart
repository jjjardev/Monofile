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
              if (ctx.mounted) Navigator.pop(ctx);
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Monofile Builder')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'How to use:\n'
            '1. Tap a prompt below and copy it.\n'
            '2. Replace the <describe your app here> placeholder at the '
            'end with your app idea.\n'
            '3. Paste it into any AI (ChatGPT, Claude, Gemini, …) and send.\n'
            '4. Copy the AI\'s file back into Monofile (paste or share) — '
            'it runs offline with its own private database.',
          ),
          const SizedBox(height: 8),
          Text('Prompt stamp: $promptVersionStamp',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          _tile(
            icon: Icons.web,
            title: 'New HTML app',
            subtitle:
                '${wordCount(variantNewHtml())} words · ready now',
            onTap: () => _showPrompt('New HTML app', variantNewHtml()),
          ),
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: 'Sends current code + real schema; '
                'sample rows only if you opt in below',
            onTap: _improve,
          ),
          SwitchListTile(
            title: const Text('Include sample rows in Improve prompt'),
            subtitle: const Text(
                'Off by default (D32). Rows may contain personal data sent to an external AI.'),
            value: _includeRows,
            onChanged: (v) => setState(() => _includeRows = v),
          ),
          _tile(
            icon: Icons.terminal,
            title: 'New Python app',
            subtitle: 'Ready — stdlib CLI tools run offline on this phone',
            onTap: () => _showPrompt('New Python app', variantNewPython()),
          ),
          _tile(
            icon: Icons.merge_type,
            title: 'New hybrid app',
            subtitle: 'Coming after Python apps — HTML interface + Python logic',
            onTap: () => _showPrompt('New hybrid app', variantHybrid()),
          ),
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
        trailing: const Icon(Icons.open_in_new),
        onTap: onTap,
      ),
    );
  }
}
