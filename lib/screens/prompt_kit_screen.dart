import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../agent_service.dart';
import '../models.dart';
import '../prefs.dart';
import '../prompt_kit.dart';
import '../step_row.dart';
import '../storage.dart';
import '../theme/app_tokens.dart';

Future<void> showPromptPreview(
  BuildContext hostContext,
  String title,
  String text, {
  String? warning,
}) async {
  // Placeholder warning: ANY of the three default user slots
  // shipping verbatim must be flagged here, in the copy snackbar,
  // and in the share subject: not discovered abroad.
  final placeholder = [
    '<describe your app here>',
    '<describe the change you want here>',
    '<describe anything to preserve or change',
  ].where(text.contains).firstOrNull;
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  await showDialog<void>(
    context: hostContext,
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
              // Length expectation: Improve/Convert prompts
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
            } else if (hostContext.mounted) {
              // a cancelled share keeps the preview (and the
              // entered idea/change) alive with feedback.
              ScaffoldMessenger.of(hostContext).showSnackBar(
                const SnackBar(
                  content: Text('Share cancelled - your prompt is still here.'),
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
              if (hostContext.mounted) {
                ScaffoldMessenger.of(hostContext).showSnackBar(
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
            if (hostContext.mounted) {
              ScaffoldMessenger.of(hostContext).showSnackBar(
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

bool _agentUrlValid(String raw) {
  try {
    validateAgentBaseUrl(raw);
    return true;
  } catch (_) {
    return false;
  }
}

String _agentPreviewTruncate(String s) {
  if (s.length <= 200000) return s;
  return '${s.substring(0, 50000)}\n'
      '[preview truncated; counts above are exact]\n'
      '${s.substring(s.length - 50000)}';
}

// Payload preview before every send (D108, coh3 F2/F3/F6):
// destination, model, attempt, header lines with the key hidden,
// per-message counts, and the exact text on request. A message
// containing the key itself hard-blocks the send.
Future<bool> showAgentPayloadPreview(
  BuildContext context,
  AgentRequest request, {
  required int attempt,
  String? warningLine,
}) async {
  if (request.apiKey.isNotEmpty &&
      request.messages.any((m) => m.content.contains(request.apiKey))) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove your key from the text'),
        content: const Text(
          'Remove your key from the text before sending. It looks like the key itself is in the message.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return false;
  }
  var origin = request.baseUrl;
  var host = request.baseUrl;
  try {
    final validated = validateAgentBaseUrl(request.baseUrl);
    origin = validated.origin;
    host = validated.uri.host;
  } catch (_) {}
  var showFull = false;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Send to provider?'),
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
                  Text('Destination: $origin'),
                  Text('Model: ${request.model}'),
                  Text('Attempt $attempt of 3'),
                  const Text('Authorization: Bearer [hidden]'),
                  const Text('Content-Type: application/json'),
                  if (request.extraBody.isNotEmpty)
                    Text(
                      'Extra settings: ${request.extraBody.keys.join(', ')}',
                    ),
                  for (var i = 0; i < request.messages.length; i++)
                    Text(
                      'Message ${i + 1} (${request.messages[i].role}): '
                      '${request.messages[i].content.length} characters, '
                      '${utf8.encode(request.messages[i].content).length} bytes',
                    ),
                  if (warningLine != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        warningLine,
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.only(top: AppSpacing.sm),
                    child: Text(
                      'Your key is sent only in the Authorization header. The text below shows exactly what is sent.',
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setLocal(() => showFull = !showFull),
                      child: Text(
                        showFull ? 'Hide full prompt' : 'Read full prompt',
                      ),
                    ),
                  ),
                  if (showFull)
                    for (final m in request.messages) ...[
                      Text(m.role, style: Theme.of(ctx).textTheme.titleSmall),
                      SelectableText(_agentPreviewTruncate(m.content)),
                      const SizedBox(height: AppSpacing.sm),
                    ],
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
            child: Text('Send to $host'),
          ),
        ],
      ),
    ),
  );
  return result ?? false;
}

Future<void> showAgentCreationFlow(
  BuildContext context,
  MonofileStore store, {
  String? promptTextOverride,
  AppFormat? expectedFormat,
  String sourceLabel = 'Created with AI on this phone (prototype)',
  Future<void> Function()? onCopyPromptInstead,
  Future<(List<String>, List<String>)> Function(String code)? verifyOverride,
  Future<void> Function(String code)? installOverride,
  String applyLabel = 'Install app',
  String createLabel = 'Create app',
  AppMeta? targetApp,
  Future<AgentResult> Function(
    Future<bool> Function(AgentRequest request) confirmSend,
  )?
  buildOverride,
  String? previewWarningLine,
}) async {
  // DeepSeek is the default preset (D110); the last used provider
  // and model are remembered in prefs, keys in the Keystore.
  final savedProvider = store.prefs.agentProvider;
  var provider = kAgentProviderPresets.any((p) => p.id == savedProvider)
      ? savedProvider!
      : 'deepseek';
  final initialPreset = kAgentProviderPresets.firstWhere(
    (p) => p.id == provider,
  );
  final modelController = TextEditingController(
    text: store.prefs.agentModel ?? initialPreset.defaultModel,
  );
  final keyController = TextEditingController();
  var hasSavedKey = false;
  var keyForgetFailed = false;
  if (provider == 'custom') {
    // Custom keys are session-only (coh3 C2/C3): never load one,
    // and wipe any legacy custom slot once per dialog open.
    final wiped = await deleteAgentKey(agentKeySlot('custom'));
    if (!wiped) keyForgetFailed = true;
  } else {
    final savedKey = await loadAgentKey(agentKeySlot(provider));
    if (savedKey != null) {
      keyController.text = savedKey;
      hasSavedKey = true;
    }
  }
  var remember = true;
  var thinkingOn = store.prefs.agentThinking;
  var effort = store.prefs.agentEffort;
  var timeoutSecs =
      const {60, 120, 180, 300, 600}.contains(store.prefs.agentTimeoutSeconds)
      ? store.prefs.agentTimeoutSeconds
      : 180;
  final maxTokensController = TextEditingController(
    text: store.prefs.agentMaxTokens.toString(),
  );
  var keySaveFailed = false;
  var loadTicket = 0;
  final ideaController = TextEditingController();
  final urlController = TextEditingController(
    text: store.prefs.agentBaseUrl ?? '',
  );
  if (!context.mounted) {
    modelController.dispose();
    keyController.dispose();
    ideaController.dispose();
    urlController.dispose();
    maxTokensController.dispose();
    return;
  }
  final form = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Create with AI on this phone'),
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
                  const Text(
                    'Your key is encrypted on this phone when Remember is on, and is sent only to the provider you choose. It is never put in app files. Nothing installs until the host checks pass and you tap Install.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<String>(
                    initialValue: provider,
                    decoration: const InputDecoration(
                      labelText: 'Provider',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final preset in kAgentProviderPresets)
                        DropdownMenuItem(
                          value: preset.id,
                          child: Text(preset.label),
                        ),
                    ],
                    onChanged: (v) async {
                      final ticket = ++loadTicket;
                      provider = v ?? 'deepseek';
                      modelController.text = kAgentProviderPresets
                          .firstWhere((p) => p.id == provider)
                          .defaultModel;
                      if (provider == 'custom') {
                        keyController.clear();
                        hasSavedKey = false;
                        if (ctx.mounted) setLocal(() {});
                        return;
                      }
                      final saved = await loadAgentKey(agentKeySlot(provider));
                      if (ticket != loadTicket || !ctx.mounted) return;
                      keyController.text = saved ?? '';
                      hasSavedKey = saved != null;
                      setLocal(() {});
                    },
                  ),
                  if (provider == 'openai')
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        'Thinking and reasoning effort are not sent to this preset. Use DeepSeek or Custom for those controls.',
                      ),
                    )
                  else ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Thinking mode'),
                      subtitle: Text(
                        provider == 'deepseek'
                            ? 'On by default. Replies may take longer and use more tokens.'
                            : 'Sends reasoning_effort to your endpoint. Turn off if your endpoint rejects it.',
                      ),
                      value: thinkingOn,
                      onChanged: (v) => setLocal(() => thinkingOn = v),
                    ),
                    if (thinkingOn)
                      DropdownButtonFormField<String>(
                        initialValue: effort,
                        decoration: const InputDecoration(
                          labelText: 'Reasoning effort',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'low', child: Text('Low')),
                          DropdownMenuItem(
                            value: 'high',
                            child: Text('High (default)'),
                          ),
                          DropdownMenuItem(value: 'max', child: Text('Max')),
                        ],
                        onChanged: (v) => setLocal(() => effort = v ?? 'high'),
                      ),
                  ],
                  if (provider == 'custom') ...[
                    const SizedBox(height: AppSpacing.md),
                    TextField(
                      controller: urlController,
                      decoration: const InputDecoration(
                        labelText: 'Base URL',
                        hintText: 'https://your-endpoint.example/v1',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setLocal(() {}),
                    ),
                    if (urlController.text.trim().isNotEmpty &&
                        !_agentUrlValid(urlController.text))
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Text(
                          'That provider address is not valid.',
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: modelController,
                    decoration: const InputDecoration(
                      labelText: 'Model',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  if (provider == 'deepseek')
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        'DeepSeek models: deepseek-flash (fast) or deepseek-v4-pro.',
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: maxTokensController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Max tokens per reply',
                      hintText: '8192',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  if (thinkingOn &&
                      (int.tryParse(maxTokensController.text.trim()) ?? 8192) <
                          16384)
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Thinking on: replies may need 16384 or more max tokens to finish the file.',
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<int>(
                    initialValue: timeoutSecs,
                    decoration: const InputDecoration(
                      labelText: 'Reply timeout',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 60, child: Text('60 seconds')),
                      DropdownMenuItem(value: 120, child: Text('120 seconds')),
                      DropdownMenuItem(
                        value: 180,
                        child: Text('180 seconds (default)'),
                      ),
                      DropdownMenuItem(value: 300, child: Text('300 seconds')),
                      DropdownMenuItem(value: 600, child: Text('600 seconds')),
                    ],
                    onChanged: (v) => setLocal(() => timeoutSecs = v ?? 180),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: keyController,
                    obscureText: true,
                    enableInteractiveSelection: false,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Your provider API key',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Remember key on this phone'),
                    subtitle: Text(
                      provider == 'custom'
                          ? 'Custom endpoints keep the key for this session only.'
                          : 'Stored encrypted in the Android Keystore.',
                    ),
                    value: remember && provider != 'custom',
                    onChanged: provider == 'custom'
                        ? null
                        : (v) => setLocal(() => remember = v),
                  ),
                  if (hasSavedKey)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(ctx);
                          final ok = await deleteAgentKey(
                            agentKeySlot(provider),
                          );
                          if (!ok) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not forget the saved key. Try again.',
                                ),
                              ),
                            );
                            return;
                          }
                          keyController.clear();
                          hasSavedKey = false;
                          remember = false;
                          if (ctx.mounted) setLocal(() {});
                        },
                        child: const Text('Forget saved key'),
                      ),
                    ),
                  if (hasSavedKey)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(ctx);
                          var allOk = true;
                          for (final id in ['deepseek', 'openai', 'custom']) {
                            final ok = await deleteAgentKey(agentKeySlot(id));
                            if (!ok) allOk = false;
                          }
                          if (!allOk) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not forget all saved keys. Try again.',
                                ),
                              ),
                            );
                            return;
                          }
                          keyController.clear();
                          hasSavedKey = false;
                          remember = false;
                          if (ctx.mounted) setLocal(() {});
                        },
                        child: const Text('Forget all saved keys'),
                      ),
                    ),
                  if (promptTextOverride == null) ...[
                    const SizedBox(height: AppSpacing.md),
                    TextField(
                      controller: ideaController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Your app idea',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setLocal(() {}),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  const Text(
                    'Up to 3 attempts per creation, including repairs. Each reply can use up to the max tokens above.',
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
            onPressed:
                keyController.text.trim().isNotEmpty &&
                    modelController.text.trim().isNotEmpty &&
                    modelController.text.trim().length <= 128 &&
                    (promptTextOverride != null ||
                        ideaController.text.trim().isNotEmpty) &&
                    ideaController.text.trim().length <= 20000 &&
                    (provider != 'custom' ||
                        (urlController.text.trim().isNotEmpty &&
                            _agentUrlValid(urlController.text))) &&
                    (int.tryParse(maxTokensController.text.trim()) ?? 0) >=
                        256 &&
                    (int.tryParse(maxTokensController.text.trim()) ?? 0) <=
                        65536
                ? () async {
                    if (remember && provider != 'custom') {
                      final ok = await saveAgentKey(
                        agentKeySlot(provider),
                        keyController.text.trim(),
                      );
                      if (!ok) keySaveFailed = true;
                    } else if (provider != 'custom') {
                      final ok = await deleteAgentKey(agentKeySlot(provider));
                      if (!ok) keyForgetFailed = true;
                    }
                    await store.setAgentDefaults(
                      provider,
                      modelController.text.trim(),
                      thinking: thinkingOn,
                      effort: effort,
                      maxTokens:
                          int.tryParse(maxTokensController.text.trim()) ?? 8192,
                      baseUrl: urlController.text.trim().isEmpty
                          ? null
                          : urlController.text.trim(),
                      timeoutSeconds: timeoutSecs,
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  }
                : null,
            child: Text(createLabel),
          ),
        ],
      ),
    ),
  );
  final apiKey = keyController.text.trim();
  final model = modelController.text.trim();
  final idea = ideaController.text.trim();
  final preset = kAgentProviderPresets.firstWhere((p) => p.id == provider);
  final usedPromptText = promptTextOverride ?? variantNewHtml(idea: idea);
  final baseUrl = provider == 'custom'
      ? urlController.text.trim()
      : preset.baseUrl;
  final parsedMaxTokens = int.tryParse(maxTokensController.text.trim()) ?? 8192;
  final extraBody = agentRequestExtraBody(
    providerId: provider,
    thinking: thinkingOn,
    effort: effort,
  );
  modelController.dispose();
  keyController.dispose();
  ideaController.dispose();
  urlController.dispose();
  maxTokensController.dispose();
  if (form != true || !context.mounted) return;
  if (keySaveFailed) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not save the key on this device. It will be used for this attempt only.',
        ),
      ),
    );
  }

  BuildContext? busyCtx;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dctx) {
        busyCtx = dctx;
        return const AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(semanticsLabel: 'Creating your app'),
              SizedBox(height: AppSpacing.lg),
              Text('Creating your app...'),
            ],
          ),
        );
      },
    ),
  );
  AgentResult result;
  var sendAttempt = 0;
  try {
    Future<bool> confirmSend(AgentRequest req) async {
      sendAttempt++;
      return showAgentPayloadPreview(
        context,
        req,
        attempt: sendAttempt,
        warningLine:
            [
              previewWarningLine,
              if (keySaveFailed)
                'Could not save the key on this device. It will be used for this attempt only.',
              if (keyForgetFailed)
                'Could not forget the saved key on this device. The previously saved key may still be present.',
            ].whereType<String>().join('\n').isEmpty
            ? null
            : [
                previewWarningLine,
                if (keySaveFailed)
                  'Could not save the key on this device. It will be used for this attempt only.',
                if (keyForgetFailed)
                  'Could not forget the saved key on this device. The previously saved key may still be present.',
              ].whereType<String>().join('\n'),
      );
    }

    result = buildOverride != null
        ? await buildOverride(confirmSend)
        : await buildAgentCandidate(
            store: store,
            transport: httpAgentTransport,
            baseUrl: baseUrl,
            apiKey: apiKey,
            model: model,
            promptText: usedPromptText,
            expectedFormat: expectedFormat,
            verifyOverride: verifyOverride,
            maxTokensPerCall: parsedMaxTokens,
            timeoutSeconds: timeoutSecs,
            extraBody: extraBody,
            confirmSend: confirmSend,
          );
  } finally {
    if (busyCtx != null && busyCtx!.mounted) {
      Navigator.of(busyCtx!).pop();
    }
  }
  if (!context.mounted) return;
  await showAgentResultDialog(
    context,
    store,
    result,
    sourceLabel: sourceLabel,
    installOverride: installOverride,
    applyLabel: applyLabel,
    targetApp: targetApp,
    onCopyPromptInstead:
        onCopyPromptInstead ??
        () async {
          await showPromptPreview(context, 'New HTML app', usedPromptText);
        },
  );
}

String _agentChecksScopeText(AppFormat f) => switch (f) {
  AppFormat.python =>
    'Monofile did not run this Python file. The checks cover the file format, manifest, saved-data setup on a test copy, and the trust scan only, so Python syntax or runtime errors can still appear when you open the app.',
  AppFormat.hybrid =>
    'Monofile did not run this page or its Python code. The checks cover the file format, manifest, saved-data setup on a test copy, and the trust scan only, so JavaScript or Python errors can still appear when you open the app.',
  AppFormat.html =>
    'Monofile did not run this page. The checks cover the file format, manifest, saved-data setup on a test copy, and the trust scan only, so JavaScript errors can still appear when you open the app.',
};

Future<void> showAgentResultDialog(
  BuildContext context,
  MonofileStore store,
  AgentResult result, {
  String sourceLabel = 'Created with AI on this phone (prototype)',
  Future<void> Function()? onCopyPromptInstead,
  Future<void> Function(String code)? installOverride,
  String applyLabel = 'Install app',
  AppMeta? targetApp,
}) async {
  if (!context.mounted) return;
  if (result.transportError != null) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Could not reach the provider'),
        content: Text(result.transportError!),
        actions: [
          if (onCopyPromptInstead != null)
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await onCopyPromptInstead();
              },
              child: const Text('Copy prompt instead'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return;
  }
  if (!result.success) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Checks did not pass'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final f in result.failures)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text('- $f'),
                ),
              if (result.notes.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Notes from the AI',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                SelectableText(scrubAgentSecrets(result.notes)),
              ],
              const SizedBox(height: AppSpacing.md),
              const Text('No app was installed.'),
            ],
          ),
        ),
        actions: [
          if (onCopyPromptInstead != null)
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await onCopyPromptInstead();
              },
              child: const Text('Copy prompt instead'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return;
  }
  final appName = parseManifest(result.code!)?.name ?? 'New app';
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Checks passed'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$appName (${result.formatLabel}) passed Monofile checks in ${result.attempts} attempt(s).',
            ),
            for (final w in result.warnings)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(w),
              ),
            if (result.notes.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Notes from the AI',
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              SelectableText(scrubAgentSecrets(result.notes)),
            ],
            if (targetApp != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'What will change',
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              for (final line in migrationSummary(
                planCodeUpgrade(targetApp, parseManifest(result.code!)).plan,
              ))
                Text('• $line'),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'Your saved data stays in place. Permissions and network access declared by this update start turned off.',
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(_agentChecksScopeText(result.format)),
            ),
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Installs with no permissions or network granted. You can change them later in your library: app menu, then Permissions.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            try {
              if (installOverride != null) {
                await installOverride(result.code!);
              } else {
                await installAgentCandidate(
                  store,
                  code: result.code!,
                  sourceLabel: sourceLabel,
                  formatLabel: result.formatLabel,
                );
              }
            } catch (e) {
              if (!ctx.mounted) return;
              await showDialog<void>(
                context: ctx,
                builder: (dctx) => AlertDialog(
                  title: const Text('Could not install this app'),
                  content: Text(
                    'Nothing was changed. ${scrubAgentSecrets('$e')}',
                  ),
                  actions: [
                    FilledButton(
                      onPressed: () => Navigator.pop(dctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
              return;
            }
            // Pop to the library root after every successful apply.
            // Console Fix's override already popped there (this
            // dialog's context is then unmounted and this is
            // skipped); Improve's override only applies, so it
            // pops here. Device-caught on VC4026: without this the
            // dialog stayed open with Update still tappable.
            if (ctx.mounted) {
              Navigator.of(ctx).popUntil((r) => r.isFirst);
            }
          },
          child: Text(applyLabel),
        ),
      ],
    ),
  );
}

enum _NewAppRoute { copy, agent }

class PromptKitScreen extends StatefulWidget {
  final MonofileStore store;
  const PromptKitScreen({super.key, required this.store});

  @override
  State<PromptKitScreen> createState() => _PromptKitScreenState();
}

class _PromptKitScreenState extends State<PromptKitScreen> {
  Future<void> _showPrompt(String title, String text, {String? warning}) =>
      showPromptPreview(context, title, text, warning: warning);

  Future<AppMeta?> _pickApp(String title, {bool restylableOnly = false}) async {
    final apps = restylableOnly
        ? widget.store.apps.where((a) => a.format != 'python').toList()
        : widget.store.apps;
    final picked = await showDialog<dynamic>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: apps
                    .map(
                      (a) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, a),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.name),
                            Text(
                              '${formatLabel(a.format)} - v${a.version} - saved-data version ${a.schemaVersion}',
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
    return picked as AppMeta?;
  }

  Future<DesignTheme?> _pickTheme() async {
    final picked = await showDialog<dynamic>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Restyle with which design?'),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final theme in [kPolishTheme, ...designThemes])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, theme),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(theme.label),
                          Text(
                            theme.description,
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return picked as DesignTheme?;
  }

  Future<void> _improveFlow({
    required AppMeta app,
    required String title,
    String presetChangeRequest = '',
    bool offerDesign = false,
  }) => showImproveFlow(
    context,
    widget.store,
    app: app,
    title: title,
    presetChangeRequest: presetChangeRequest,
    offerDesign: offerDesign,
  );

  Future<void> _improve() async {
    if (widget.store.apps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Install an app first, then improve it.')),
      );
      return;
    }
    final app = await _pickApp('Improve which app?');
    if (app == null || !mounted) return;
    await _improveFlow(app: app, title: 'Improve', offerDesign: true);
  }

  Future<void> _optimize() async {
    if (widget.store.apps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Install an app first, then optimize it.'),
        ),
      );
      return;
    }
    final app = await _pickApp('Optimize which app?');
    if (app == null || !mounted) return;
    await _improveFlow(
      app: app,
      title: 'Optimize',
      presetChangeRequest: kOptimizeChangeRequest,
    );
  }

  Future<void> _restyle() async {
    if (!widget.store.apps.any((a) => a.format != 'python')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Install an HTML or hybrid app first, then restyle it.',
          ),
        ),
      );
      return;
    }
    final app = await _pickApp('Restyle which app?', restylableOnly: true);
    if (app == null || !mounted) return;
    final theme = await _pickTheme();
    if (theme == null || !mounted) return;
    await _improveFlow(
      app: app,
      title: 'Restyle',
      presetChangeRequest: buildRestyleChangeRequest(theme.fragment),
    );
  }

  /// Convert source overwrite confirmation: Paste/Choose must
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
    final qnaNotifier = ValueNotifier<bool>(widget.store.prefs.qnaMode);
    final sourceController = TextEditingController();
    final notesController = TextEditingController();
    var route = _NewAppRoute.copy;
    final proceedResult = await showDialog<({bool proceed, bool useAgent})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Convert a file to Monofile'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Paste the complete existing .html/.htm, .py, .txt or hybrid file, choose it from your files, or paste from the clipboard. It goes into the prompt for the AI, which rewrites it in Monofile format. Some features cannot carry over (local servers, sockets, remote fonts/images); the AI must list anything it drops or reshapes in its CHECK notes. Existing saved data does not transfer - the converted app starts empty.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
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
                            // Same bound as every intake path.
                            final Uint8List bytes;
                            if (f.path != null) {
                              final out = BytesBuilder(copy: false);
                              var total = 0;
                              await for (final chunk in File(
                                f.path!,
                              ).openRead()) {
                                total += chunk.length;
                                if (total > kMaxIntakeBytes) {
                                  messenger.showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'That file is larger than the 32 MB limit.',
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
                                      'That file is larger than the 32 MB limit.',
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
                                    'That file is not readable text, so it cannot be used as the source file.',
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
                        OutlinedButton.icon(
                          icon: const Icon(Icons.paste),
                          label: const Text('Paste'),
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(ctx);
                            final data = await Clipboard.getData('text/plain');
                            if (data?.text == null || data!.text!.isEmpty) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Clipboard has no text to paste.',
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
                          labelText: 'Source file',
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
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'How do you want to convert it?',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    SegmentedButton<_NewAppRoute>(
                      style: SegmentedButton.styleFrom(
                        minimumSize: const Size(64, 48),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: _NewAppRoute.copy,
                          icon: Icon(Icons.copy),
                          label: Text('Copy prompt'),
                        ),
                        ButtonSegment(
                          value: _NewAppRoute.agent,
                          icon: Icon(Icons.auto_fix_high),
                          label: Text('Convert with AI here'),
                        ),
                      ],
                      selected: {route},
                      onSelectionChanged: (s) =>
                          setDialogState(() => route = s.first),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      route == _NewAppRoute.copy
                          ? 'Default. You copy the prompt and paste it into any AI chat yourself.'
                          : 'Your source file is sent to the provider below. You see exactly what will be sent before every send.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    ValueListenableBuilder<bool>(
                      valueListenable: qnaNotifier,
                      builder: (context, qnaOn, child) => SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('QnA first'),
                        subtitle: Text(
                          route == _NewAppRoute.agent
                              ? 'Questions work only with the copy-prompt route. On-phone conversion builds straight away.'
                              : 'The AI first checks whether this file can be converted to Monofile, then asks a few multiple-choice questions (recommended answers marked) and waits for your replies instead of converting straight away.',
                        ),
                        value: qnaOn,
                        onChanged: route == _NewAppRoute.agent
                            ? null
                            : (v) {
                                qnaNotifier.value = v;
                                unawaited(widget.store.setQnaMode(v));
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
              onPressed: () =>
                  Navigator.pop(ctx, (proceed: false, useAgent: false)),
              child: const Text('Cancel'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: sourceController,
              builder: (context, v, child) => FilledButton(
                onPressed: v.text.trim().isEmpty
                    ? null
                    : () async {
                        if (route == _NewAppRoute.copy) {
                          Navigator.pop(ctx, (proceed: true, useAgent: false));
                          return;
                        }
                        final detected = detectFormat(
                          sourceController.text.trim(),
                        );
                        if (detected != AppFormat.html) {
                          final useCopy = await showDialog<bool>(
                            context: ctx,
                            builder: (dctx) => AlertDialog(
                              title: const Text(
                                'On-phone conversion is HTML-only',
                              ),
                              content: Text(
                                detected == AppFormat.hybrid
                                    ? 'This source looks hybrid (HTML plus embedded Python). On-phone conversion supports HTML only in this version. Copy-prompt Convert supports it.'
                                    : 'This source looks like Python or plain text, not HTML. On-phone conversion supports HTML only in this version. Copy-prompt Convert supports it.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dctx, false),
                                  child: const Text('Keep editing'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(dctx, true),
                                  child: const Text('Use copy-prompt Convert'),
                                ),
                              ],
                            ),
                          );
                          if (useCopy == true) {
                            setDialogState(() => route = _NewAppRoute.copy);
                          }
                          return;
                        }
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx, (proceed: true, useAgent: true));
                      },
                child: Text(
                  route == _NewAppRoute.copy
                      ? 'Create prompt'
                      : 'Convert with AI here',
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final capturedSource = sourceController.text;
    final capturedNotes = notesController.text;
    final capturedQna = qnaNotifier.value;
    qnaNotifier.dispose();
    sourceController.dispose();
    notesController.dispose();
    final pr = proceedResult;
    if (pr == null || !pr.proceed || !mounted) return;
    if (!pr.useAgent) {
      await _showPrompt(
        'Convert a file to Monofile',
        buildConverterPrompt(
          sourceCode: capturedSource,
          notes: capturedNotes,
          qna: capturedQna,
        ),
      );
      return;
    }
    final effectiveNotes = capturedNotes.trim().isEmpty
        ? 'Convert faithfully: preserve the source name, layout, colours and features as closely as the Monofile contract allows. List every feature you drop or reshape, and any source data that cannot carry over, in CHECK note lines.'
        : capturedNotes.trim();
    final agentPrompt = buildConverterPrompt(
      sourceCode: capturedSource,
      notes: effectiveNotes,
      qna: false,
    );
    if (agentPrompt.length > 90000) {
      final useCopy = await showDialog<bool>(
        context: context,
        builder: (dctx) => AlertDialog(
          title: const Text('Too large to send here'),
          content: Text(
            'That prompt is ${agentPrompt.length} characters. On-phone conversion can send up to 90000 characters here. Use copy-prompt Convert instead.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('Use copy-prompt Convert'),
            ),
          ],
        ),
      );
      if (useCopy != true || !mounted) return;
      await _showPrompt(
        'Convert a file to Monofile',
        buildConverterPrompt(
          sourceCode: capturedSource,
          notes: capturedNotes,
          qna: capturedQna,
        ),
      );
      return;
    }
    await _showAgentPrototype(
      promptTextOverride: agentPrompt,
      expectedFormat: AppFormat.html,
      sourceLabel: 'Converted with AI on this phone (prototype)',
      onCopyPromptInstead: () async {
        await _showPrompt(
          'Convert a file to Monofile',
          buildConverterPrompt(
            sourceCode: capturedSource,
            notes: capturedNotes,
            qna: capturedQna,
          ),
        );
      },
    );
  }

  /// Starts the builder a guidebook card points at.
  void _guideAction(String? id) {
    switch (id) {
      case 'newHtml':
        _newApp('New HTML app', variantNewHtml);
        break;
      case 'newPython':
        _newApp('New Python app', variantNewPython, offerDesign: false);
        break;
      case 'newHybrid':
        _newApp('New Hybrid app', variantHybrid);
        break;
      case 'convert':
        _convert();
        break;
      case 'improve':
        _improve();
        break;
      case 'optimize':
        _optimize();
        break;
      case 'restyle':
        _restyle();
        break;
    }
  }

  Future<void> _showAgentPrototype({
    String? promptTextOverride,
    AppFormat? expectedFormat,
    String sourceLabel = 'Created with AI on this phone (prototype)',
    Future<void> Function()? onCopyPromptInstead,
  }) async {
    await showAgentCreationFlow(
      context,
      widget.store,
      promptTextOverride: promptTextOverride,
      expectedFormat: expectedFormat,
      sourceLabel: sourceLabel,
      onCopyPromptInstead: onCopyPromptInstead,
    );
  }

  /// New-app flow: describe the app
  /// HERE, in Monofile, so the copied prompt already ends with the
  /// user's idea instead of a placeholder to edit inside the AI chat.
  /// HTML/Hybrid also offer an optional design theme; the
  /// choice persists as lastDesignThemeId.
  Future<void> _newApp(
    String title,
    String Function({String idea, String designTheme, bool qna}) build, {
    bool offerDesign = true,
  }) async {
    final ideaController = TextEditingController();
    final customDesignController = TextEditingController();
    var designId = widget.store.prefs.lastDesignThemeId ?? 'none';
    if (designThemeById(designId) == null && designId != 'custom') {
      designId = 'none';
    }
    var qna = widget.store.prefs.qnaMode;
    var route = _NewAppRoute.copy;
    final result = await showDialog<({String idea, String design, bool qna, bool useAgent})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: dialogMaxHeight(ctx)),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How do you want to create it?',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    SegmentedButton<_NewAppRoute>(
                      style: SegmentedButton.styleFrom(
                        minimumSize: const Size(64, 48),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: _NewAppRoute.copy,
                          icon: Icon(Icons.copy),
                          label: Text('Copy prompt'),
                        ),
                        ButtonSegment(
                          value: _NewAppRoute.agent,
                          icon: Icon(Icons.auto_fix_high),
                          label: Text('Create with AI here'),
                        ),
                      ],
                      selected: {route},
                      onSelectionChanged: (s) =>
                          setDialogState(() => route = s.first),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      route == _NewAppRoute.copy
                          ? 'Default. You copy the prompt and paste it into any AI chat yourself.'
                          : 'Your idea is sent to the provider below. You see exactly what will be sent before every send.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    const Text(
                      'What should this app do? 1-3 sentences: what it does, who it is for, and what it must save or show.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    TextField(
                      controller: ideaController,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Your app idea',
                        hintText:
                            'e.g. A checklist for my workshop inspections, with photos notes saved per job',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (route == _NewAppRoute.agent)
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: ideaController,
                        builder: (context, val, child) {
                          if (val.text.trim().length <= 20000) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.xs),
                            child: Text(
                              'That idea is over 20,000 characters. Shorten it for Create with AI here, or switch to Copy prompt.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                            ),
                          );
                        },
                      ),
                    if (route == _NewAppRoute.copy)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('QnA first'),
                        subtitle: const Text(
                          'The AI first checks whether this can be built in Monofile, then asks a few multiple-choice questions (recommended answers marked) and waits for your replies instead of writing code straight away.',
                        ),
                        value: qna,
                        onChanged: (v) {
                          setDialogState(() => qna = v);
                          unawaited(widget.store.setQnaMode(v));
                        },
                      ),
                    if (offerDesign) ...[
                      const SizedBox(height: AppSpacing.md),
                      DesignThemePicker(
                        value: designId,
                        customController: customDesignController,
                        onIdChanged: (v) => setDialogState(() => designId = v),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Styling only - Monofile layout and safety rules still apply.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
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
            if (route == _NewAppRoute.copy)
              TextButton(
                onPressed: () => Navigator.pop(ctx, (
                  idea: '',
                  qna: qna,
                  design: offerDesign
                      ? designFragmentForId(
                          designId,
                          custom: customDesignController.text,
                        )
                      : '',
                  useAgent: false,
                )),
                child: const Text('Write it in the AI instead'),
              ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: ideaController,
              builder: (context, val, child) {
                final canCreate =
                    val.text.trim().isNotEmpty &&
                    (route == _NewAppRoute.copy ||
                        val.text.trim().length <= 20000);
                return FilledButton(
                  onPressed: canCreate
                      ? () => Navigator.pop(ctx, (
                          idea: ideaController.text,
                          qna: route == _NewAppRoute.copy ? qna : false,
                          design: offerDesign
                              ? designFragmentForId(
                                  designId,
                                  custom: customDesignController.text,
                                )
                              : '',
                          useAgent: route == _NewAppRoute.agent,
                        ))
                      : null,
                  child: Text(
                    route == _NewAppRoute.copy
                        ? 'Create prompt'
                        : 'Create with AI here',
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
    ideaController.dispose();
    customDesignController.dispose();
    if (result == null || !mounted) return;
    if (offerDesign) {
      unawaited(widget.store.setLastDesignThemeId(designId));
    }
    if (!result.useAgent) {
      await _showPrompt(
        title,
        build(idea: result.idea, designTheme: result.design, qna: result.qna),
      );
      return;
    }
    final agentPrompt = build(
      idea: result.idea.trim(),
      designTheme: result.design,
      qna: false,
    );
    await _showAgentPrototype(
      promptTextOverride: agentPrompt,
      onCopyPromptInstead: () async {
        await _showPrompt(title, agentPrompt);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Monofile Builder')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Semantics(
            header: true,
            child: Text(
              'How to use',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _step(1, 'Tap a prompt below and copy it.'),
          _step(
            2,
            'In the setup, add your idea (New), your requested change (Improve) or notes (Convert) - it goes at the end of the prompt. Or pick "Write it in the AI instead" and replace the placeholder line there. In the setup, pick Copy a prompt (default) or Create with AI here with your own provider key.',
          ),
          _step(
            3,
            'Paste it into any AI (ChatGPT, Claude, Gemini, DeepSeek, …) and send.',
          ),
          _step(
            4,
            'Copy the AI\'s file back into Monofile (paste or share): it runs on this device with its own private database and no Monofile servers; it can only contact hosts the app declares and you approve (none, if network is denied). Copy only the file itself, from its first line to its last line, not any reasoning or notes around it.',
          ),
          const SizedBox(height: AppSpacing.lg),
          const SizedBox(height: AppSpacing.xxl),
          const SizedBox(height: AppSpacing.xxl),
          Semantics(
            header: true,
            child: Text(
              'Which builder should I pick?',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Starting from scratch, bringing a file, or changing an installed app? Find the card for your situation. Expanding it shows when to avoid it and gives an example. Its button starts that builder.',
          ),
          const SizedBox(height: AppSpacing.md),
          for (final entry in kBuilderGuide)
            Card(
              child: ExpansionTile(
                title: Text(entry.name),
                subtitle: Text(entry.pickBecause),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Avoid when: ${entry.avoidWhen}'),
                        const SizedBox(height: AppSpacing.sm),
                        Text('Example: "${entry.example}"'),
                        if (entry.actionId != null) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () => _guideAction(entry.actionId),
                              child: Text('Start: ${entry.name}'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          // Start-here first: the first-run path is New;
          // Improve/Convert need an existing file and come last.
          _tile(
            icon: Icons.web,
            title: 'New HTML app',
            subtitle:
                'Create a web app in one HTML file. The page, styles, and logic are in the file. Saved data is kept in its own private database.',
            onTap: () => _newApp('New HTML app', variantNewHtml),
          ),
          _tile(
            icon: Icons.terminal,
            title: 'New Python app',
            subtitle:
                'Choose Python for command-line tools, calculations, or simple built-in input dialogs: one Python file with database access and a run console. Python loads in the background when the app opens; the first run may wait a few seconds, later runs are fast. A run with no progress for 10 s is stopped - split long work into smaller steps',
            onTap: () =>
                _newApp('New Python app', variantNewPython, offerDesign: false),
          ),
          _tile(
            icon: Icons.merge_type,
            title: 'New Hybrid app',
            subtitle:
                'Choose this when the screen is a web page but the calculations are Python: one file whose page and Python code call each other. Python loads in the background; the first Python call may wait a few seconds; a call with no progress for 10 s is stopped - split long Python functions into smaller steps',
            onTap: () => _newApp('New Hybrid app', variantHybrid),
          ),
          _tile(
            icon: Icons.transform,
            title: 'Convert a file to Monofile',
            subtitle:
                'Ask an AI to turn an existing .html, .py or hybrid file into a Monofile app: it adds the header, translates browser-storage code to the private database, and declares exactly which network hosts it uses. Existing saved values do not transfer - the converted app starts with an empty database. Paste the source file and we build the prompt.',
            onTap: _convert,
          ),
          _tile(
            icon: Icons.upgrade,
            title: 'Improve this app',
            subtitle: widget.store.apps.isEmpty
                ? 'Fix, extend or redesign an installed app. Install one first: build a prompt above, get the file from the AI, bring it back and install it - then you can use this option.'
                : 'Fix, extend or redesign an installed app. Sends its real code and saved-data layout, with your requested change at the end. Sample rows only if you opt in during setup.',
            onTap: widget.store.apps.isEmpty ? null : _improve,
          ),
          _tile(
            icon: Icons.speed,
            title: 'Optimize this app',
            subtitle: widget.store.apps.isEmpty
                ? 'Install an app first, then optimize it: build a prompt above, get the file from the AI, bring it back and install it - then you can use this option.'
                : 'Same app, faster and steadier: long jobs split into smaller steps, big lists load in pages, looking up rows one at a time becomes looking up many rows together. Features and saved data stay exactly as they are.',
            onTap: widget.store.apps.isEmpty ? null : _optimize,
          ),
          _tile(
            icon: Icons.palette,
            title: 'Restyle design',
            subtitle: widget.store.apps.isEmpty
                ? 'Install an HTML or hybrid app first, then restyle it.'
                : widget.store.apps.any((a) => a.format != 'python')
                ? 'Same app, new look: keeps every feature and your saved data, changes how the screens look, using a design you choose. HTML and hybrid apps only - Python tools have no page to restyle.'
                : 'No HTML/hybrid app to restyle yet: this library only has Python apps, which have no page design.',
            onTap: widget.store.apps.any((a) => a.format != 'python')
                ? _restyle
                : null,
          ),
          const SizedBox(height: AppSpacing.xxl),
          Row(
            children: [
              Semantics(
                header: true,
                child: Text(
                  'My prompts',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: 'New custom prompt',
                onPressed:
                    widget.store.customPrompts.length >= CustomPrompt.maxPrompts
                    ? null
                    : () async {
                        final saved = await editCustomPromptDialog(
                          context,
                          widget.store,
                        );
                        if (saved && mounted) setState(() {});
                      },
              ),
            ],
          ),
          if (widget.store.customPrompts.isEmpty)
            Text(
              'No custom prompts yet. Tap + to save a prompt you use often, with your own words at the end.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final prompt in widget.store.customPrompts)
              CustomPromptRow(
                prompt: prompt,
                onTap: () => useCustomPrompt(context, widget.store, prompt),
                onEdit: () async {
                  final saved = await editCustomPromptDialog(
                    context,
                    widget.store,
                    existing: prompt,
                  );
                  if (saved && mounted) setState(() {});
                },
                onDelete: () async {
                  final deleted = await confirmDeleteCustomPrompt(
                    context,
                    prompt,
                  );
                  if (deleted && mounted) setState(() {});
                },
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
        // No chevron on the disabled Improve tile: it looked
        // tappable while onTap was null: a dead tap.
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

/// Controlled design-theme picker: dropdown + plain
/// description + optional custom text. Parent dialogs own the state
/// (StatefulBuilder) so this stays a dumb, testable widget.
class DesignThemePicker extends StatelessWidget {
  final String value;
  final TextEditingController customController;
  final ValueChanged<String> onIdChanged;
  const DesignThemePicker({
    super.key,
    required this.value,
    required this.customController,
    required this.onIdChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = value == 'custom'
        ? null
        : designThemes.where((t) => t.id == value).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: value,
          decoration: const InputDecoration(
            labelText: 'Design theme (optional)',
            border: OutlineInputBorder(),
          ),
          items: [
            const DropdownMenuItem(
              value: 'none',
              child: Text('No theme - let the AI decide'),
            ),
            const DropdownMenuItem(
              value: 'custom',
              child: Text('Custom - my own words'),
            ),
            for (final t in designThemes)
              DropdownMenuItem(value: t.id, child: Text(t.label)),
          ],
          onChanged: (v) => onIdChanged(v ?? 'none'),
        ),
        if (selected != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(selected.description, style: theme.textTheme.bodySmall),
        ],
        if (value == 'custom') ...[
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: customController,
            maxLength: 240,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Your design in your own words',
              hintText:
                  'e.g. Deep navy and gold, serif headings, square corners...',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }
}

/// Settings-row dialog: pick a preset (or custom marker) and persist
/// the ID. Returns the chosen id, or null on cancel.
Future<String?> showDesignThemeDialog(
  BuildContext context, {
  String initialId = 'none',
}) async {
  var selected = initialId;
  final customController = TextEditingController();
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: const Text('Design theme'),
        content: SizedBox(
          width: dialogWidth(ctx),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
            ),
            child: SingleChildScrollView(
              child: DesignThemePicker(
                value: selected,
                customController: customController,
                onIdChanged: (v) => setDialogState(() => selected = v),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, selected),
            child: const Text('Use this theme'),
          ),
        ],
      ),
    ),
  );
  customController.dispose();
  return picked;
}

/// Small idea-ask dialog for custom-prompt use: returns the typed
/// idea, '' for "send as-is" (token ships literally and warns), or
/// null on cancel.
Future<String?> askIdeaText(
  BuildContext context, {
  required String title,
  String label = 'Your idea (optional)',
  String hint = 'e.g. A checklist for my workshop inspections',
}) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: dialogWidth(ctx),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
          ),
          child: SingleChildScrollView(
            child: TextField(
              controller: controller,
              maxLines: 3,
              autofocus: true,
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                border: const OutlineInputBorder(),
              ),
            ),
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
          child: const Text('Send as-is'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, val, child) => FilledButton(
            onPressed: val.text.trim().isEmpty
                ? null
                : () => Navigator.pop(ctx, controller.text),
            child: const Text('Create prompt'),
          ),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// One saved custom prompt row (shared by Builder section + screen).
class CustomPromptRow extends StatelessWidget {
  final CustomPrompt prompt;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const CustomPromptRow({
    super.key,
    required this.prompt,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final firstLine = prompt.body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    return Card(
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Icon(
            Icons.edit_note,
            size: 20,
            color: scheme.onPrimaryContainer,
          ),
        ),
        title: Text(prompt.name),
        subtitle: Text(firstLine, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: PopupMenuButton<String>(
          tooltip: 'Prompt options for ${prompt.name}',
          onSelected: (v) {
            if (v == 'edit') onEdit();
            if (v == 'delete') onDelete();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

/// Use a saved prompt: substitute {idea} when asked, then preview.
Future<void> useCustomPrompt(
  BuildContext context,
  MonofileStore store,
  CustomPrompt prompt,
) async {
  var text = prompt.body;
  if (prompt.body.contains(kCustomPromptIdeaToken)) {
    final idea = await askIdeaText(
      context,
      title: prompt.name,
      label: 'Your idea for this prompt',
      hint: 'e.g. A checklist for my workshop inspections',
    );
    if (idea == null || !context.mounted) return;
    text = applyCustomPromptIdea(prompt.body, idea);
  }
  if (!context.mounted) return;
  await showPromptPreview(context, prompt.name, text);
}

/// Create/edit dialog for a custom prompt. Returns true when saved.
Future<bool> editCustomPromptDialog(
  BuildContext context,
  MonofileStore store, {
  CustomPrompt? existing,
}) async {
  final nameController = TextEditingController(text: existing?.name ?? '');
  final bodyController = TextEditingController(text: existing?.body ?? '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? 'New custom prompt' : 'Edit prompt'),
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
                TextField(
                  controller: nameController,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  maxLength: CustomPrompt.maxNameChars,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    hintText: 'For example, My morning checklist prompt',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SizedBox(
                  height: 180,
                  child: TextField(
                    controller: bodyController,
                    textInputAction: TextInputAction.done,
                    maxLines: null,
                    expands: true,
                    decoration: const InputDecoration(
                      labelText: 'Prompt text',
                      hintText: 'Write or paste the full prompt here...',
                      helperText:
                          'Tip: write {idea} anywhere and you will be asked to fill it in when you tap this prompt.',
                      border: OutlineInputBorder(),
                    ),
                  ),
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
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: bodyController,
          builder: (context, bodyVal, child) =>
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: nameController,
                builder: (context, nameVal, child) => FilledButton(
                  onPressed:
                      (nameVal.text.trim().isEmpty ||
                          bodyVal.text.trim().isEmpty)
                      ? null
                      : () => Navigator.pop(ctx, true),
                  child: const Text('Save prompt'),
                ),
              ),
        ),
      ],
    ),
  );
  if (saved != true) {
    nameController.dispose();
    bodyController.dispose();
    return false;
  }
  final now = DateTime.now().millisecondsSinceEpoch;
  final draft = CustomPrompt(
    id: existing?.id ?? MonofileStore.newCustomPromptId(),
    name: nameController.text.trim(),
    body: bodyController.text,
    createdAtMs: existing?.createdAtMs ?? now,
    updatedAtMs: now,
  );
  nameController.dispose();
  bodyController.dispose();
  final ok = await store.upsertCustomPrompt(draft);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Prompt saved.'
              : 'That prompt could not be saved. Please try again.',
        ),
      ),
    );
  }
  return ok;
}

Future<bool> confirmDeleteCustomPrompt(
  BuildContext context,
  CustomPrompt prompt,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "${prompt.name}"?'),
      content: const Text(
        'This prompt will be removed from this device. This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Keep prompt'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete prompt'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  return prompt.id.isNotEmpty;
}

/// Standalone custom-prompts manager (Settings entry point; the
/// Builder screen also lists them inline).
class CustomPromptsScreen extends StatefulWidget {
  final MonofileStore store;
  const CustomPromptsScreen({super.key, required this.store});

  @override
  State<CustomPromptsScreen> createState() => _CustomPromptsScreenState();
}

class _CustomPromptsScreenState extends State<CustomPromptsScreen> {
  @override
  Widget build(BuildContext context) {
    final prompts = widget.store.customPrompts;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Custom prompts'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'New custom prompt',
            onPressed: prompts.length >= CustomPrompt.maxPrompts
                ? null
                : () async {
                    final saved = await editCustomPromptDialog(
                      context,
                      widget.store,
                    );
                    if (saved && mounted) setState(() {});
                  },
          ),
        ],
      ),
      body: prompts.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xxl),
                child: Text(
                  'No saved prompts yet.\nSaved prompts you write yourself will appear here.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                for (final p in prompts)
                  CustomPromptRow(
                    prompt: p,
                    onTap: () async {
                      await useCustomPrompt(context, widget.store, p);
                      if (mounted) setState(() {});
                    },
                    onEdit: () async {
                      final saved = await editCustomPromptDialog(
                        context,
                        widget.store,
                        existing: p,
                      );
                      if (saved && mounted) setState(() {});
                    },
                    onDelete: () async {
                      final confirmed = await confirmDeleteCustomPrompt(
                        context,
                        p,
                      );
                      if (!confirmed || !mounted) return;
                      final ok = await widget.store.deleteCustomPrompt(p.id);
                      if (ok && mounted) setState(() {});
                    },
                  ),
              ],
            ),
    );
  }
}

/// Improve flow shared by the Builder tiles and the runner's
/// "Improve this app" action: dialog over the caller
/// (runner state/WebView survive beneath), sample-rows consent reset
/// per call, prompt preview at the end. Top-level so the runner can
/// call it without pushing the whole Builder screen.
Future<void> showImproveFlow(
  BuildContext context,
  MonofileStore store, {
  required AppMeta app,
  required String title,
  String presetChangeRequest = '',
  bool offerDesign = false,
}) async {
  // Sample-rows opt-in never carries across apps.
  var includeRows = false;
  final changeController = TextEditingController(text: presetChangeRequest);
  changeController.selection = TextSelection.collapsed(
    offset: changeController.text.length,
  );
  final includeRowsNotifier = ValueNotifier<bool>(includeRows);
  var designId = store.prefs.lastDesignThemeId ?? 'none';
  if (designThemeById(designId) == null && designId != 'custom') {
    designId = 'none';
  }
  final designCustomController = TextEditingController();
  final showDesign = offerDesign && app.format != 'python';
  var qna = store.prefs.qnaMode;
  var route = _NewAppRoute.copy;
  final result = await showDialog<({String change, String design, bool qna, bool useAgent})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('$title ${app.name}'),
        content: SizedBox(
          width: dialogWidth(ctx),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: dialogMaxHeight(ctx)),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'How do you want to improve it?',
                    style: Theme.of(ctx).textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SegmentedButton<_NewAppRoute>(
                    style: SegmentedButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: _NewAppRoute.copy,
                        icon: Icon(Icons.copy),
                        label: Text('Copy prompt'),
                      ),
                      ButtonSegment(
                        value: _NewAppRoute.agent,
                        icon: Icon(Icons.auto_fix_high),
                        label: Text('Improve with AI here'),
                      ),
                    ],
                    selected: {route},
                    onSelectionChanged: (s) =>
                        setDialogState(() => route = s.first),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    route == _NewAppRoute.copy
                        ? 'Default. You copy the prompt and paste it into any AI chat yourself.'
                        : 'Your app file and schema are sent to the provider below. You see exactly what will be sent before every send.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const Text(
                    'Describe the change you want (it goes at the end of the prompt for the AI):',
                  ),
                  if (presetChangeRequest.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'This is a ready-made request - edit it, or add your focus at the end.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 140,
                    child: TextField(
                      controller: changeController,
                      maxLines: null,
                      expands: true,
                      // No autofocus: it scrolls the route selector
                      // above this field out of view on open
                      // (device-caught on VC4025, same fix as _newApp).
                      decoration: const InputDecoration(
                        labelText: 'Change you want',
                        hintText:
                            'e.g. Add a search box and a dark mode toggle...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (showDesign && route == _NewAppRoute.copy) ...[
                    const SizedBox(height: AppSpacing.md),
                    DesignThemePicker(
                      value: designId,
                      customController: designCustomController,
                      onIdChanged: (v) => setDialogState(() => designId = v),
                    ),
                  ],
                  if (route == _NewAppRoute.copy)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('QnA first'),
                      subtitle: const Text(
                        'The AI first checks whether this change can be made in Monofile without losing saved data, then asks a few multiple-choice questions (recommended answers marked) and waits for your replies instead of editing straight away.',
                      ),
                      value: qna,
                      onChanged: (v) {
                        setDialogState(() => qna = v);
                        unawaited(store.setQnaMode(v));
                      },
                    ),
                  if (route == _NewAppRoute.copy)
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
          // Enabled by change text OR a chosen design (theme-only
          // restyle fills the slot with the restyle sentence).
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: changeController,
            builder: (context, val, child) {
              final designOk =
                  showDesign &&
                  (designId != 'none' &&
                      (designId != 'custom' ||
                          designCustomController.text.trim().isNotEmpty));
              final enabled = route == _NewAppRoute.copy
                  ? (val.text.trim().isNotEmpty || designOk)
                  : val.text.trim().isNotEmpty;
              return FilledButton(
                onPressed: enabled
                    ? () => Navigator.pop(ctx, (
                        change: changeController.text,
                        design: route == _NewAppRoute.copy
                            ? designFragmentForId(
                                designId,
                                custom: designCustomController.text,
                              )
                            : '',
                        qna: route == _NewAppRoute.copy ? qna : false,
                        useAgent: route == _NewAppRoute.agent,
                      ))
                    : null,
                child: Text(
                  route == _NewAppRoute.copy
                      ? 'Create prompt'
                      : 'Improve with AI here',
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
  designCustomController.dispose();
  if (result == null || !context.mounted) return;
  if (showDesign) {
    unawaited(store.setLastDesignThemeId(designId));
  }
  includeRows = includeRowsNotifier.value;
  final code = await store.codeFile(app).readAsString();
  // One dump call: schema always; rows only when opted in.
  final dump = await store.schemaAndRows(app, includeRows: includeRows);
  final schemaText = dump.schema;
  final rowsText = dump.rows;
  // The parsed manifest: parse the stored file and use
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
    includeSampleRows: includeRows,
    sampleRowsText: rowsText,
    schemaText: schemaText,
    changeRequest: result.change,
    runtime: app.format,
    designTheme: result.design,
    qna: result.qna,
  );
  if (!context.mounted) return;
  if (result.useAgent) {
    final schemaOnlyText = (await store.schemaAndRows(
      app,
      includeRows: false,
    )).schema;
    final agentPrompt = buildImprovePrompt(
      code: code,
      manifestJson: manifestJson,
      schemaVersion: app.schemaVersion,
      schemaText: schemaOnlyText,
      changeRequest: result.change,
      runtime: app.format,
    );
    if (!context.mounted) return;
    await showAgentCreationFlow(
      context,
      store,
      promptTextOverride: agentPrompt,
      expectedFormat: appFormatFromLabel(app.format),
      verifyOverride: (candidate) => verifyAgentImproveCandidate(
        store,
        app: app,
        currentCode: code,
        candidateCode: candidate,
      ),
      installOverride: (candidate) async {
        final applied = await installAgentUpgradeCandidate(
          store,
          app: app,
          code: candidate,
        );
        if (!applied.applied) {
          throw StateError(
            applied.problems.isEmpty
                ? 'Upgrade ${applied.status.name}'
                : applied.problems.join('\n'),
          );
        }
      },
      applyLabel: 'Update app',
      createLabel: 'Improve app',
      targetApp: app,
      onCopyPromptInstead: () async {
        if (!context.mounted) return;
        await showPromptPreview(
          context,
          '$title ${app.name}',
          prompt,
          warning: includeRows
              ? 'Includes up to 3 sample rows per table (values shortened) - anyone you copy or share this prompt to will see them.'
              : null,
        );
      },
    );
    return;
  }
  await showPromptPreview(
    context,
    '$title ${app.name}',
    prompt,
    warning: includeRows
        ? 'Includes up to 3 sample rows per table (values shortened) - anyone you copy or share this prompt to will see them.'
        : null,
  );
}
