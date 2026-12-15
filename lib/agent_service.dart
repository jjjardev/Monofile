import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'storage.dart';

/// BYOK in-app agent pilot (D108, rev1): the host calls an external
/// model provider with the user's own key at the user's direction,
/// reusing the Builder prompt kit assembly verbatim, then verifies
/// the candidate deterministically (format, manifest, migration
/// dry-run on a copy, trust scan) with up to [kAgentMaxRepairs]
/// repair rounds. No Monofile server, no account, no auto-install:
/// the UI presents the verified candidate and the user installs it
/// through the normal store paths with approvals denied by default.
/// The prototype keeps keys in memory only; persisted Keystore
/// storage is a production slice gated by D108.
const int kAgentMaxRepairs = 2;
const int kAgentMaxResponseChars = 4000000;

typedef AgentMessage = ({String role, String content});

class AgentRequest {
  final String baseUrl;
  final String apiKey;
  final String model;
  final List<AgentMessage> messages;
  final int maxTokens;
  // Provider-specific top-level JSON fields (for example DeepSeek's
  // thinking toggle). Standard OpenAI fields always win on conflict.
  final Map<String, dynamic> extraBody;
  const AgentRequest({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.messages,
    required this.maxTokens,
    this.extraBody = const {},
  });
}

/// Provider presets for the prototype dialog (rev1 + DeepSeek):
/// OpenAI-compatible endpoints reshaped only by base URL, default
/// model, and at most a small extra-body hint. Custom has no base
/// URL and takes whatever the user typed.
class AgentProviderPreset {
  final String id;
  final String label;
  final String baseUrl;
  final String defaultModel;
  final Map<String, dynamic> extraBody;
  const AgentProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    this.extraBody = const {},
  });
}

const List<AgentProviderPreset> kAgentProviderPresets = [
  AgentProviderPreset(
    id: 'openai',
    label: 'OpenAI compatible',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
  ),
  AgentProviderPreset(
    id: 'deepseek',
    label: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    defaultModel: 'deepseek-flash',
    // DeepSeek thinking mode is on by default (docs, 2026-12-15):
    // reasoning would spend the output budget before the file.
    // The preset turns it off so replies are the file only.
    extraBody: {
      'thinking': {'type': 'disabled'},
    },
  ),
  AgentProviderPreset(
    id: 'custom',
    label: 'Custom base URL',
    baseUrl: '',
    defaultModel: '',
  ),
];

typedef AgentTransport =
    Future<({String content, int? totalTokens})> Function(AgentRequest request);

class AgentException implements Exception {
  final String message;
  const AgentException(this.message);
  @override
  String toString() => 'AgentException: $message';
}

class AgentResult {
  final String? code;
  final String formatLabel;
  final AppFormat format;
  final List<String> failures;
  final List<String> warnings;
  final int attempts;
  final int? tokensUsed;
  final String? transportError;

  const AgentResult({
    required this.code,
    required this.formatLabel,
    required this.format,
    required this.failures,
    required this.warnings,
    required this.attempts,
    required this.tokensUsed,
    required this.transportError,
  });

  bool get success =>
      code != null && failures.isEmpty && transportError == null;
}

String _formatLabel(AppFormat f) => switch (f) {
  AppFormat.html => 'html',
  AppFormat.python => 'python',
  AppFormat.hybrid => 'hybrid',
};

/// Default transport: OpenAI-compatible chat completions over HTTPS
/// (HTTP only for loopback or private-LAN custom endpoints, where
/// the user explicitly pointed the agent at their own machine).
Future<({String content, int? totalTokens})> httpAgentTransport(
  AgentRequest request,
) async {
  final base = request.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final endpoint = base.endsWith('/chat/completions')
      ? base
      : '$base/chat/completions';
  final uri = Uri.tryParse(endpoint);
  if (uri == null || uri.host.isEmpty) {
    throw const AgentException('That provider address is not valid.');
  }
  final isPrivateHost =
      uri.host == 'localhost' ||
      uri.host.startsWith('127.') ||
      uri.host.startsWith('192.168.') ||
      uri.host.startsWith('10.') ||
      uri.host.endsWith('.local');
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && isPrivateHost)) {
    throw const AgentException(
      'The provider address must use https (http is allowed only for a local or home-network model).',
    );
  }
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'Monofile/$kHostVersion agent-prototype';
  try {
    final httpRequest = await client.postUrl(uri);
    httpRequest.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer ${request.apiKey}')
      ..set(HttpHeaders.contentTypeHeader, 'application/json');
    httpRequest.add(
      utf8.encode(
        jsonEncode({
          ...request.extraBody,
          'model': request.model,
          'messages': [
            for (final m in request.messages)
              {'role': m.role, 'content': m.content},
          ],
          'max_tokens': request.maxTokens,
        }),
      ),
    );
    final response = await httpRequest.close().timeout(
      const Duration(seconds: 150),
      onTimeout: () => throw const AgentException(
        'The provider took too long to reply. Nothing was installed.',
      ),
    );
    final buffer = StringBuffer();
    await for (final chunk in response.transform(utf8.decoder)) {
      buffer.write(chunk);
      if (buffer.length > kAgentMaxResponseChars) {
        throw const AgentException('The provider reply was too large.');
      }
    }
    final body = buffer.toString();
    if (response.statusCode != 200) {
      final snippet = body.length > 200 ? body.substring(0, 200) : body;
      throw AgentException(
        'The provider returned HTTP ${response.statusCode}: $snippet',
      );
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw const AgentException('The provider reply was not valid JSON.');
    }
    if (decoded is! Map) {
      throw const AgentException('The provider reply was not valid JSON.');
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const AgentException('The provider reply had no answer.');
    }
    final message = (choices.first as Map?)?['message'];
    final contentRaw = message is Map ? message['content'] : null;
    final String content;
    if (contentRaw is String) {
      content = contentRaw;
    } else if (contentRaw is List) {
      final parts = <String>[];
      for (final part in contentRaw) {
        if (part is Map && part['text'] is String) {
          parts.add(part['text'] as String);
        }
      }
      content = parts.join();
    } else {
      content = '';
    }
    final usage = decoded['usage'];
    final tokens = usage is Map && usage['total_tokens'] is num
        ? (usage['total_tokens'] as num).toInt()
        : null;
    return (content: content, totalTokens: tokens);
  } on AgentException {
    rethrow;
  } on TimeoutException {
    throw const AgentException(
      'The provider took too long to reply. Nothing was installed.',
    );
  } catch (e) {
    throw AgentException('Could not reach the provider: $e');
  } finally {
    client.close(force: true);
  }
}

/// Pulls the file out of a model reply: a fenced block wins when
/// present, then format sanitizers strip prose around the file.
({String code, AppFormat format}) extractAgentCandidate(String raw) {
  var text = raw.trim();
  final fence = RegExp(
    r'```(?:html|python|py)?\s*\n(.*?)```',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(text);
  if (fence != null) text = fence.group(1)!.trim();
  final format = detectFormat(text);
  final code = format == AppFormat.python
      ? sanitizePythonDocument(text)
      : sanitizeHtmlDocument(text);
  return (code: code, format: format);
}

/// Deterministic host verification. Returns (failures, warnings):
/// failures must be fixed before install; warnings are shown but
/// do not block. A dry-run executes migrations on a throwaway copy
/// only; no candidate code runs here.
Future<(List<String>, List<String>)> verifyAgentCandidate(
  MonofileStore store, {
  required String code,
}) async {
  final failures = <String>[];
  final warnings = <String>[];
  final manifest = parseManifest(code);
  if (manifest != null) {
    if (!minHostAllowed(manifest.minHost, kHostVersion)) {
      failures.add(
        'This file needs a newer Monofile version (needs $kHostVersion or later host version ${manifest.minHost}).',
      );
    }
    if (manifest.schemaVersion > 0 &&
        !chainComplete(manifest.migrations, 0, manifest.schemaVersion)) {
      failures.add(
        'Saved data setup is incomplete: migrations must run from 1 to ${manifest.schemaVersion} with no gaps.',
      );
    }
    if (manifest.migrations.isNotEmpty &&
        chainComplete(manifest.migrations, 0, manifest.schemaVersion)) {
      final dir = Directory(
        '${store.root.path}/agent-verify-${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await dir.create(recursive: true);
        final emptyDb = File('${dir.path}/empty.db');
        final seedDb = await openDatabase(emptyDb.path);
        await seedDb.close();
        final problems = await store.applyMigrationsToCopy(
          emptyDb,
          manifest.migrations,
          File('${dir.path}/copy.db'),
        );
        for (final p in problems.take(3)) {
          failures.add('Saved data setup failed on a test copy: $p');
        }
      } catch (e) {
        failures.add('Saved data setup failed on a test copy: $e');
      } finally {
        try {
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }
  final trust = scanForTrust(code: code, manifest: manifest);
  for (final h in trust.undeclaredHosts) {
    failures.add('It contacts $h, which is not declared in the file.');
  }
  if (trust.hasRemoteScript) {
    failures.add(
      'It loads a remote script or stylesheet, which Monofile blocks.',
    );
  }
  if (trust.hasBuiltSql) {
    failures.add(
      'It builds database queries by joining text instead of using placeholders.',
    );
  }
  if (trust.notifyUndeclared) {
    failures.add('It tries notifications without declaring that permission.');
  }
  for (final w in trust.destructiveWarnings) {
    failures.add(w);
  }
  if (trust.cannotTell) {
    warnings.add(
      'Monofile could not fully check this file: it contains encoded or dynamically built code.',
    );
  }
  return (failures, warnings);
}

/// The create loop: generate, verify, repair with plain failure
/// text, at most [kAgentMaxRepairs] repairs. Transport failures
/// stop immediately with [AgentResult.transportError] set.
Future<AgentResult> buildAgentCandidate({
  required MonofileStore store,
  required AgentTransport transport,
  required String baseUrl,
  required String apiKey,
  required String model,
  required String promptText,
  int maxTokensPerCall = 8192,
  Map<String, dynamic> extraBody = const {},
}) async {
  final messages = <AgentMessage>[(role: 'user', content: promptText)];
  int? tokensUsed;
  var lastFormat = AppFormat.html;
  List<String> lastFailures = const [];
  List<String> lastWarnings = const [];
  var attempts = 0;
  for (var round = 0; round <= kAgentMaxRepairs; round++) {
    attempts = round + 1;
    final ({String content, int? totalTokens}) reply;
    try {
      reply = await transport(
        AgentRequest(
          baseUrl: baseUrl,
          apiKey: apiKey,
          model: model,
          messages: List.unmodifiable(messages),
          maxTokens: maxTokensPerCall,
          extraBody: extraBody,
        ),
      );
    } on AgentException catch (e) {
      return AgentResult(
        code: null,
        formatLabel: _formatLabel(lastFormat),
        format: lastFormat,
        failures: lastFailures,
        warnings: lastWarnings,
        attempts: attempts,
        tokensUsed: tokensUsed,
        transportError: e.message,
      );
    }
    if (reply.totalTokens != null) {
      tokensUsed = (tokensUsed ?? 0) + reply.totalTokens!;
    }
    if (reply.content.trim().isEmpty) {
      lastFailures = ['The provider returned an empty answer.'];
      break;
    }
    final extracted = extractAgentCandidate(reply.content);
    lastFormat = extracted.format;
    final (failures, warnings) = await verifyAgentCandidate(
      store,
      code: extracted.code,
    );
    lastFailures = failures;
    lastWarnings = warnings;
    if (failures.isEmpty) {
      return AgentResult(
        code: extracted.code,
        formatLabel: _formatLabel(extracted.format),
        format: extracted.format,
        failures: const [],
        warnings: warnings,
        attempts: attempts,
        tokensUsed: tokensUsed,
        transportError: null,
      );
    }
    if (round == kAgentMaxRepairs) break;
    messages.add((role: 'assistant', content: extracted.code));
    messages.add((
      role: 'user',
      content:
          'Fix these problems and output only the complete corrected file:\n'
          '${failures.map((f) => '- $f').join('\n')}',
    ));
  }
  return AgentResult(
    code: null,
    formatLabel: _formatLabel(lastFormat),
    format: lastFormat,
    failures: lastFailures.isEmpty
        ? ['The provider returned an empty answer.']
        : lastFailures,
    warnings: lastWarnings,
    attempts: attempts,
    tokensUsed: tokensUsed,
    transportError: null,
  );
}

String _agentUuid() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(20)}';
}

/// Installs a verified candidate with approvals denied by default:
/// the user grants permissions later from the app menu, exactly
/// like an import approved with "Run without permissions".
Future<AppMeta> installAgentCandidate(
  MonofileStore store, {
  required String code,
  required String formatLabel,
}) async {
  final manifest = parseManifest(code);
  final declaredP = manifest?.declaredPermissions ?? const <String>[];
  final declaredH = manifest?.declaredHosts ?? const <String>[];
  final meta = AppMeta(
    uuid: _agentUuid(),
    manifestId: manifest?.id,
    name: (manifest?.name.trim().isNotEmpty ?? false)
        ? manifest!.name
        : 'New app',
    version: manifest?.version ?? '1.0',
    format: formatLabel,
    source: 'Created with AI on this phone (prototype)',
    contentHash: sha256.convert(utf8.encode(code)).toString(),
    createdAt: DateTime.now(),
    lastOpenedAt: DateTime.now(),
    schemaVersion: manifest?.schemaVersion ?? 0,
    deniedPermissions: List<String>.of(declaredP),
    deniedHosts: List<String>.of(declaredH),
  );
  var added = false;
  try {
    await store.appDir(meta.uuid).create(recursive: true);
    await store.writeCodeAtomically(meta, code);
    await store.installFreshDb(meta, manifest, null, 0);
    store.apps.add(meta);
    added = true;
    await store.save();
  } catch (_) {
    if (added) store.apps.remove(meta);
    try {
      await store.closeDb(meta.uuid);
    } catch (_) {}
    try {
      await store.appDir(meta.uuid).delete(recursive: true);
    } catch (_) {}
    rethrow;
  }
  try {
    await store.recordCurrentState(
      meta,
      reason: HistoryReason.install,
      label: 'Created with AI on this phone',
    );
  } catch (e) {
    debugPrint('agent install history record failed: $e');
  }
  return meta;
}
