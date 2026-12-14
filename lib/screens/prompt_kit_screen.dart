import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

  Future<void> _showPrompt(String title, String text, {String? warning}) async {
    // Placeholder warning (P8-05): ANY of the three default user slots
    // shipping verbatim must be flagged here, in the copy snackbar,
    // and in the share subject - not discovered abroad.
    final placeholder = [
      '<describe your app here>',
      '<describe the change you want here>',
      '<describe anything to preserve or change',
    ].where(text.contains).firstOrNull;
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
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
                if (placeholder != null) ...[
                  Text(
                    'This prompt still contains a placeholder ($placeholder). Replace it with your words before sending.',
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                if (warning != null) ...[
                  Text(
                    warning,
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
                const SizedBox(height: AppSpacing.md),
                // Length expectation (P8-12): Improve/Convert prompts
                // embed whole files and have no in-app size signal.
                Text(
                  'About $words words · ${text.length} characters',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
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
            onPressed: () async {
              // Bounded wait: sharing back into Monofile itself may
              // never return a result (device-verified on export).
              ShareResult result;
              try {
                result = await SharePlus.instance
                    .share(
                      ShareParams(
                        text: text,
                        subject: placeholder == null
                            ? title
                            : '$title - replace placeholder before sending',
                      ),
                    )
                    .timeout(const Duration(seconds: 20));
              } on TimeoutException {
                if (ctx.mounted) Navigator.pop(ctx);
                return;
              }
              if (!ctx.mounted) return;
              if (result.status == ShareResultStatus.success) {
                Navigator.pop(ctx);
              } else if (mounted) {
                // P8-06: a cancelled share keeps the preview (and the
                // entered idea/change) alive with feedback.
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Share cancelled - your prompt is still here.',
                    ),
                  ),
                );
              }
            },
            child: const Text('Share'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: text));
              } catch (_) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Copy failed - clipboard unavailable. Use Share instead.',
                      ),
                    ),
                  );
                }
                return;
              }
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      placeholder == null
                          ? 'Prompt copied. Paste it into any AI chat and send.'
                          : 'Copied - replace the placeholder line with your words before sending.',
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
                        'Off by default. Up to 3 sample rows per table (values shortened) can contain personal data and go to the external AI if you copy OR share the prompt. The database schema is always included.',
                      ),
                      value: includeRowsLocal,
                      onChanged: (v) async {
                        if (v) {
                          final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (dctx) => AlertDialog(
                              title: const Text('Include sample rows?'),
                              content: const Text(
                                'Up to 3 sample rows per table (values shortened) from this app will be included if you copy OR share the prompt, and sent to an external AI. Only turn this on if you are comfortable sharing that data.',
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
    // One dump call (P6-04): schema always; rows only when opted in.
    final dump = await widget.store.schemaAndRows(
      app,
      includeRows: _includeRows,
    );
    final schemaText = dump.schema;
    final rowsText = dump.rows;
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
    await _showPrompt(
      'Improve ${app.name}',
      prompt,
      warning: _includeRows
          ? 'Includes up to 3 sample rows per table (values shortened) - anyone you copy or share this prompt to will see them.'
          : null,
    );
  }

  /// Convert source overwrite confirmation (P6-12): Paste/Choose must
  /// never silently discard a source the user already entered.
  Future<bool> _confirmReplaceSource(
    BuildContext ctx,
    TextEditingController controller,
  ) async {
    if (controller.text.trim().isEmpty) return true;
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: const Text('Replace the current source?'),
        content: const Text(
          'The source box already has text. Replacing it cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Keep current'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    return ok == true;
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
                  'Paste the complete existing .html/.htm, .py, .txt or hybrid file, choose it from your files, or paste from the clipboard. It goes into the prompt for the AI, which rewrites it in Monofile format. Some features can’t carry over (local servers, sockets, remote fonts/images); the AI must list anything it drops or reshapes in its CHECK notes. Existing saved data does not transfer - the converted app starts empty.',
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
                        if (picked.isEmpty || !ctx.mounted) return;
                        final messenger = ScaffoldMessenger.of(ctx);
                        final f = picked.single;
                        // Streamed 32 MiB cap, counted during the read
                        // (P6-12) - same bound as every intake path.
                        final Uint8List bytes;
                        if (f.path != null) {
                          final out = BytesBuilder(copy: false);
                          var total = 0;
                          await for (final chunk in File(f.path!).openRead()) {
                            total += chunk.length;
                            if (total > kMaxIntakeBytes) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'That file is larger than the 32 MB intake cap.',
                                  ),
                                ),
                              );
                              return;
                            }
                            out.add(chunk);
                          }
                          bytes = out.takeBytes();
                        } else {
                          bytes = await f.readAsBytes();
                          if (bytes.length > kMaxIntakeBytes) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'That file is larger than the 32 MB intake cap.',
                                ),
                              ),
                            );
                            return;
                          }
                        }
                        final String text;
                        try {
                          text = utf8.decode(bytes);
                        } catch (_) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text(
                                'That file is not valid UTF-8 text, so it cannot be used as source.',
                              ),
                            ),
                          );
                          return;
                        }
                        if (!ctx.mounted) return;
                        if (!await _confirmReplaceSource(
                          ctx,
                          sourceController,
                        )) {
                          return;
                        }
                        sourceController.text = text;
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              'Loaded ${f.name} (${bytes.length} bytes).',
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.paste),
                      label: const Text('Paste'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(ctx);
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text == null || data!.text!.isEmpty) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Clipboard has no text to paste.'),
                            ),
                          );
                          return;
                        }
                        if (!ctx.mounted) return;
                        if (!await _confirmReplaceSource(
                          ctx,
                          sourceController,
                        )) {
                          return;
                        }
                        sourceController.text = data.text!;
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              'Pasted ${data.text!.length} characters.',
                            ),
                          ),
                        );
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
                        : '${utf8.encode(v.text).length} bytes of source (the final prompt is longer)',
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
            'In the setup, add your idea (New), your requested change (Improve) or notes (Convert) - it goes at the end of the prompt. Or pick “Write it in the AI instead” and replace the placeholder line there.',
          ),
          _step(
            3,
            'Paste it into any AI (ChatGPT, Claude, Gemini, …) and send.',
          ),
          _step(
            4,
            'Copy the AI\'s file back into Monofile (paste or share): it runs on this device with its own private database and no Monofile servers; it can only contact hosts the app declares and you approve (none, if network is denied).',
          ),
          const SizedBox(height: AppSpacing.lg),
          // Start-here first (Stage-2 F-2): the first-run path is New;
          // Improve/Convert need an existing file and come last.
          _tile(
            icon: Icons.web,
            title: 'New HTML app',
            subtitle:
                'Start here - create a web app in one HTML file: page, styles and logic inline, with private saved data in its own database built in',
            onTap: () => _newApp('New HTML app', variantNewHtml),
          ),
          _tile(
            icon: Icons.terminal,
            title: 'New Python app',
            subtitle:
                'Choose Python for command-line tools, calculations, or simple built-in input dialogs: one Python file with database access and a run console. First opening takes ~10 s on the test phone to load bundled Python; runs while the app stays open are fast. A run with no progress for 10 s is stopped - keep work chunked',
            onTap: () => _newApp('New Python app', variantNewPython),
          ),
          _tile(
            icon: Icons.merge_type,
            title: 'New hybrid app',
            subtitle:
                'Choose this when the interface is a web page but the working-out is Python: one file whose page and Python code call each other. First Python call may take ~10 s loading; a call with no progress for 10 s is stopped - keep Python functions chunked',
            onTap: () => _newApp('New hybrid app', variantHybrid),
          ),
          _tile(
            icon: Icons.transform,
            title: 'Convert a file to Monofile',
            subtitle:
                'Ask an AI to turn an existing .html, .py or hybrid file into a Monofile app: it adds the header, translates browser-storage code to the private database, and declares exactly which network hosts it uses. Existing saved values don’t transfer - the converted app starts with an empty database. Paste the source file and we build the prompt.',
            onTap: _convert,
          ),
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: widget.store.apps.isEmpty
                ? 'Fix, extend or redesign an installed app. Install one first: build a prompt above, get the file from the AI, bring it back and install it - then this tile works.'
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
        // tappable while onTap was null - a dead tap.
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
