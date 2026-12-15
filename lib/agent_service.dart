import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'export_block.dart';
import 'models.dart';
import 'prompt_kit.dart';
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
  final int timeoutSeconds;
  const AgentRequest({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.messages,
    required this.maxTokens,
    this.extraBody = const {},
    this.timeoutSeconds = 180,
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
  const AgentProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
  });
}

/// Builds provider-specific top-level JSON fields from the dialog
/// config (coh1): DeepSeek gets its thinking object plus effort,
/// Custom gets reasoning_effort only while thinking is on, OpenAI
/// gets nothing extra. Standard fields always win in transport.
Map<String, dynamic> agentRequestExtraBody({
  required String providerId,
  required bool thinking,
  required String effort,
}) {
  final validEffort = const {'low', 'high', 'max'}.contains(effort)
      ? effort
      : 'high';
  if (providerId == 'deepseek') {
    return thinking
        ? {
            'thinking': {'type': 'enabled'},
            'reasoning_effort': validEffort,
          }
        : {
            'thinking': {'type': 'disabled'},
          };
  }
  if (providerId == 'custom') {
    return thinking ? {'reasoning_effort': validEffort} : <String, dynamic>{};
  }
  return <String, dynamic>{};
}

const List<AgentProviderPreset> kAgentProviderPresets = [
  AgentProviderPreset(
    id: 'deepseek',
    label: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    defaultModel: 'deepseek-flash',
    // Thinking is caller-configured in the dialog (toggle plus
    // effort, persisted in Prefs), not baked into the preset: the
    // default shipped state is enabled at high effort. See the
    // dialog extra-body construction in prompt_kit_screen.dart.
  ),
  AgentProviderPreset(
    id: 'openai',
    label: 'OpenAI compatible',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
  ),
  AgentProviderPreset(
    id: 'custom',
    label: 'Custom base URL',
    baseUrl: '',
    defaultModel: '',
  ),
];

/// Android Keystore-backed key storage (D110): keys are encrypted
/// with an AndroidKeyStore-backed AES-GCM key (secure hardware
/// where available) and only ciphertext sits in
/// private preferences. Slots are per provider id. On platforms
/// without the channel (tests, desktop) every call is a safe no-op
/// returning null, so the prototype UI degrades to session-only.
const MethodChannel _agentKeyChannel = MethodChannel(
  'com.jjjardev.monofile/intake',
);

String agentKeySlot(String providerId) => 'agent_$providerId';

Future<bool> saveAgentKey(String slot, String value) async {
  try {
    return await _agentKeyChannel.invokeMethod<bool>('keyStorePut', {
          'slot': slot,
          'value': value,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}

Future<String?> loadAgentKey(String slot) async {
  try {
    final v = await _agentKeyChannel.invokeMethod<String>('keyStoreGet', {
      'slot': slot,
    });
    return (v == null || v.isEmpty) ? null : v;
  } catch (_) {
    return null;
  }
}

Future<bool> deleteAgentKey(String slot) async {
  try {
    return await _agentKeyChannel.invokeMethod<bool>('keyStoreDelete', {
          'slot': slot,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}

class AgentReply {
  final String content;
  final int? totalTokens;
  final String? finishReason;
  const AgentReply({
    required this.content,
    this.totalTokens,
    this.finishReason,
  });
}

typedef AgentTransport = Future<AgentReply> Function(AgentRequest request);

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

  /// Model prose around the file (diff summaries, CHECK notes),
  /// shown verbatim in the result dialog before install.
  final String notes;

  const AgentResult({
    required this.code,
    required this.formatLabel,
    required this.format,
    required this.failures,
    required this.warnings,
    required this.attempts,
    required this.tokensUsed,
    required this.transportError,
    this.notes = '',
  });

  bool get success =>
      code != null && failures.isEmpty && transportError == null;
}

String _formatLabel(AppFormat f) => switch (f) {
  AppFormat.html => 'html',
  AppFormat.python => 'python',
  AppFormat.hybrid => 'hybrid',
};

/// Validates a provider base URL (coherence security spec T1 to
/// T4): the single synchronous gate used by transport and dialog.
/// Returns the parsed URI and its display origin (no userinfo,
/// query, or fragment can exist past this gate). Throws
/// AgentException with static catalog text only.
({Uri uri, String origin}) validateAgentBaseUrl(String raw) {
  Never fail() =>
      throw const AgentException('That provider address is not valid.');
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      RegExp(r'\s|\\').hasMatch(trimmed) ||
      trimmed.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
    fail();
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) fail();
  if (uri.userInfo.isNotEmpty ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty) {
    fail();
  }
  if (uri.hasPort) {
    final int port;
    try {
      port = uri.port;
    } catch (_) {
      fail();
    }
    if (port < 1 || port > 65535) fail();
  }
  bool isCanonicalLoopback(String host) {
    var h = host.toLowerCase();
    if (h.endsWith('.')) h = h.substring(0, h.length - 1);
    if (h == 'localhost') return true;
    if (h.contains('%')) return false;
    if (h.contains(':')) {
      final ip = InternetAddress.tryParse(h);
      return ip != null && ip.isLoopback;
    }
    final parts = h.split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      if (part.isEmpty ||
          part.length > 3 ||
          !RegExp(r'^\d+$').hasMatch(part) ||
          (part.length > 1 && part.startsWith('0'))) {
        return false;
      }
      if (int.parse(part) > 255) return false;
    }
    return parts[0] == '127';
  }

  final scheme = uri.scheme.toLowerCase();
  final httpAllowed = scheme == 'http' && isCanonicalLoopback(uri.host);
  if (scheme != 'https' && !httpAllowed) {
    throw const AgentException(
      'The provider address must use https (http is allowed only for localhost or a loopback IP on this phone).',
    );
  }
  final origin =
      '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  return (uri: uri, origin: origin);
}

/// Scrubs credential-shaped text from strings that will be shown
/// to the user or sent back to the provider in repair rounds:
/// the exact API key, Bearer tokens, URL userinfo, and credential
/// query parameters. Single choke point in buildAgentCandidate.
String scrubAgentSecrets(String input, {String? apiKey}) {
  var out = input;
  if (apiKey != null && apiKey.isNotEmpty) {
    out = out.replaceAll(apiKey, '***');
  }
  out = out.replaceAll(
    RegExp(r'Bearer\s+\S+', caseSensitive: false),
    'Bearer ***',
  );
  out = out.replaceAll(RegExp(r'://[^/\s:@]+(?::[^/\s@]*)?@'), '://***@');
  out = out.replaceAllMapped(
    RegExp(
      r'\b(api_key|apikey|access_token|token|secret|password)=([^&\s]+)',
      caseSensitive: false,
    ),
    (m) => '${m[1]}=***',
  );
  return out;
}

String _providerStatusMessage(int code) {
  if (code >= 300 && code < 400) {
    return 'The provider redirected the request (HTTP $code), which Monofile does not follow. Check the provider address.';
  }
  return switch (code) {
    400 =>
      'The provider rejected the request (HTTP 400). Check the model name and try again.',
    401 || 403 =>
      'The provider rejected the key (HTTP $code). Check the key for this provider and try again.',
    404 =>
      'The provider endpoint or model was not found (HTTP 404). Check the address and model name.',
    429 =>
      'The provider rate limited the request (HTTP 429). Wait and try again.',
    _ => 'The provider returned HTTP $code. Try again later.',
  };
}

/// Default transport: OpenAI-compatible chat completions over HTTPS
/// (HTTP only for loopback endpoints on this phone; LAN and .local
/// endpoints must use https, for example a local https proxy).
Future<AgentReply> httpAgentTransport(AgentRequest request) async {
  if (request.apiKey.trim().isEmpty) {
    throw const AgentException('Add your provider API key first.');
  }
  if (request.model.trim().isEmpty) {
    throw const AgentException('Add a model name first.');
  }
  final validated = validateAgentBaseUrl(request.baseUrl);
  final baseUri = validated.uri;
  final basePath = baseUri.path.replaceAll(RegExp(r'/+$'), '');
  final endpointPath = basePath.endsWith('/chat/completions')
      ? basePath
      : '$basePath/chat/completions';
  final uri = baseUri.replace(path: endpointPath);
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'Monofile/$kHostVersion';
  try {
    final httpRequest = await client.postUrl(uri);
    httpRequest.followRedirects = false;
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
      Duration(seconds: request.timeoutSeconds),
      onTimeout: () => throw const AgentException(
        'The provider took too long to reply. Nothing was installed.',
      ),
    );
    final buffer = StringBuffer();
    final bodyWatch = Stopwatch()..start();
    await for (final chunk in response.transform(utf8.decoder)) {
      if (bodyWatch.elapsed > Duration(seconds: request.timeoutSeconds)) {
        throw const AgentException(
          'The provider took too long to reply. Nothing was installed.',
        );
      }
      buffer.write(chunk);
      if (buffer.length > kAgentMaxResponseChars) {
        throw const AgentException('The provider reply was too large.');
      }
    }
    final body = buffer.toString();
    if (response.statusCode != 200) {
      throw AgentException(_providerStatusMessage(response.statusCode));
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
    final finishReason = (choices.first as Map?)?['finish_reason']?.toString();
    return AgentReply(
      content: content,
      totalTokens: tokens,
      finishReason: finishReason,
    );
  } on AgentException {
    rethrow;
  } on TimeoutException {
    throw const AgentException(
      'The provider took too long to reply. Nothing was installed.',
    );
  } catch (_) {
    throw AgentException(
      'Could not reach the provider at ${validated.uri.host}. Check the connection and the address, then try again.',
    );
  } finally {
    client.close(force: true);
  }
}

/// Pulls the file out of a model reply: a fenced block wins when
/// present, then format sanitizers strip prose around the file.
/// Prose around the file (diff summaries, CHECK notes) is returned
/// as notes so the result dialog can show it before install.
({String code, AppFormat format, String notes}) extractAgentCandidate(
  String raw,
) {
  var text = raw.trim();
  final notesParts = <String>[];
  final fence = RegExp(
    r'```(?:html|python|py)?\s*\n(.*?)```',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(text);
  if (fence != null) {
    final before = text.substring(0, fence.start).trim();
    final after = text.substring(fence.end).trim();
    if (before.isNotEmpty) notesParts.add(before);
    if (after.isNotEmpty) notesParts.add(after);
    text = fence.group(1)!.trim();
  }
  final format = detectFormat(text);
  final String code;
  if (format == AppFormat.python) {
    // Trailing CHECK comment lines are stripped by the sanitizer;
    // capture them as notes first.
    final lines = text.split('\n');
    final checkTail = <String>[];
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (RegExp(r'^#\s*CHECK\b').hasMatch(line)) {
        checkTail.insert(0, lines[i]);
        continue;
      }
      break;
    }
    if (checkTail.isNotEmpty) notesParts.add(checkTail.join('\n'));
    code = sanitizePythonDocument(text);
  } else {
    final lower = text.toLowerCase();
    var firstMarkup = -1;
    for (final marker in ['<!--', '<!doctype', '<html']) {
      final i = lower.indexOf(marker);
      if (i >= 0 && (firstMarkup < 0 || i < firstMarkup)) firstMarkup = i;
    }
    if (firstMarkup > 0) {
      final before = text.substring(0, firstMarkup).trim();
      if (before.isNotEmpty) notesParts.add(before);
    }
    final close = lower.lastIndexOf('</html>');
    if (close >= 0) {
      final after = text.substring(close + '</html>'.length).trim();
      if (after.isNotEmpty) notesParts.add(after);
    }
    code = sanitizeHtmlDocument(text);
  }
  return (code: code, format: format, notes: notesParts.join('\n\n'));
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
  final format = detectFormat(code);
  final manifest = parseManifest(code);
  if (manifest == null) {
    failures.add(
      'This file has no Monofile app details. Add the manifest block so Monofile can check its saved-data setup.',
    );
  } else {
    final expectedRuntime = switch (format) {
      AppFormat.html => const ['html'],
      AppFormat.python => const ['python'],
      AppFormat.hybrid => const ['html', 'python'],
    };
    final declaredRuntime = manifest.runtime.join(',');
    if (declaredRuntime != expectedRuntime.join(',')) {
      failures.add(
        'The file declares runtime $declaredRuntime but looks like a ${format.name} file. Make the declaration match the file.',
      );
    }
    if (manifest.schemaVersion == 0 && manifest.migrations.isNotEmpty) {
      failures.add(
        'The saved-data version is written as 0 but includes setup steps. Write the highest step number as a bare integer.',
      );
    }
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
AppFormat appFormatFromLabel(String label) => switch (label) {
  'python' => AppFormat.python,
  'hybrid' => AppFormat.hybrid,
  _ => AppFormat.html,
};

/// Upgrade verification for agent Improve and Console Fix (coh5
/// Layer 1): identity, format, monotonic schema, prefix-identical
/// old migrations, snapshot-copy dry-run with row and kv
/// preservation compares, and the trust scan. Runs on copies only;
/// never quiesces, never snapshots into history, never writes the
/// live database. The shared apply re-verifies at install time.
Future<(List<String>, List<String>)> verifyAgentImproveCandidate(
  MonofileStore store, {
  required AppMeta app,
  required String currentCode,
  required String candidateCode,
}) async {
  final failures = <String>[];
  final warnings = <String>[];
  final newManifest = parseManifest(candidateCode);
  final oldParsed = parseManifest(currentCode);
  final oldManifest = oldParsed ?? syntheticManifestFor(app);
  if (newManifest == null) {
    failures.add(
      'This file has no Monofile manifest, so the agent cannot install it. Ask the AI to include the manifest and output the complete file again.',
    );
  } else {
    if (!minHostAllowed(newManifest.minHost, kHostVersion)) {
      failures.add(
        'This file needs a newer Monofile version (needs $kHostVersion or later host version ${newManifest.minHost}).',
      );
    }
    String norm(String? s) => (s ?? '').trim().toLowerCase();
    if (norm(oldManifest.id).isNotEmpty &&
        norm(newManifest.id) != norm(oldManifest.id)) {
      failures.add(
        'This file changes the app identity from ${oldManifest.id} to '
        '${(newManifest.id ?? '').isEmpty ? '(none)' : newManifest.id}. Keep the original identity.',
      );
    }
    final detected = detectFormat(candidateCode);
    if (detected.name != app.format || detected != detectFormat(currentCode)) {
      failures.add(
        'Expected a ${app.format} file here, but the reply was detected as ${detected.name}.',
      );
    }
    if (newManifest.schemaVersion < app.schemaVersion) {
      failures.add(
        'This file uses saved-data version ${newManifest.schemaVersion}, which is older than the installed app (${app.schemaVersion}). Keep the current version and add a new step instead.',
      );
    }
    if (newManifest.schemaVersion == 0 && newManifest.migrations.isNotEmpty) {
      failures.add(
        'The saved-data version is written as 0 but includes setup steps. Write the highest step number as a bare integer.',
      );
    }
    final info = planCodeUpgrade(app, newManifest);
    if (info.chainBlocked) {
      failures.add(
        'Saved data setup is incomplete: migrations must run from ${app.schemaVersion} to ${newManifest.schemaVersion} with no gaps.',
      );
    }
    if (newManifest.schemaVersion > app.schemaVersion &&
        !chainComplete(newManifest.migrations, 0, newManifest.schemaVersion)) {
      failures.add(
        'Saved data setup is incomplete: migrations must run from 0 to ${newManifest.schemaVersion} with no gaps.',
      );
    }
    if (oldParsed == null &&
        app.schemaVersion > 0 &&
        newManifest.schemaVersion > app.schemaVersion) {
      failures.add(
        'The current file has no readable manifest, so Monofile cannot check that old saved-data steps stay identical. Use copy-prompt Improve for this app.',
      );
    } else {
      final byTo = <int, Migration>{
        for (final m in newManifest.migrations) m.to: m,
      };
      for (final old in oldManifest.migrations.where(
        (m) => m.to <= app.schemaVersion,
      )) {
        final cand = byTo[old.to];
        if (cand == null || cand.sql != old.sql) {
          failures.add(
            'Saved-data step ${old.to} was rewritten. Steps already applied to existing data must stay identical; add a new step instead.',
          );
        }
      }
    }
    if (info.plan.isNotEmpty && !info.chainBlocked && !info.downgradeBlocked) {
      final dir = Directory(
        '${store.root.path}/agent-verify-${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await dir.create(recursive: true);
        final dbFile = store.dbFile(app);
        File? probe;
        if (await dbFile.exists()) {
          probe = File('${dir.path}/probe.db');
          await store.snapshotDb(dbFile, probe);
        } else if (app.schemaVersion == 0) {
          probe = File('${dir.path}/probe.db');
          final seed = await openDatabase(probe.path);
          await seed.close();
        } else {
          failures.add(
            'The installed app database is missing, so the update cannot be checked.',
          );
        }
        if (probe != null) {
          final before = await store.dbRowCounts(probe);
          final copy = File('${dir.path}/copy.db');
          final problems = await store.applyMigrationsToCopy(
            probe,
            info.plan,
            copy,
          );
          if (problems.isNotEmpty) {
            for (final p in problems.take(3)) {
              failures.add('Saved data setup failed on a test copy: $p');
            }
          } else {
            final after = await store.dbRowCounts(copy);
            for (final entry in before.tables.entries) {
              final afterCount = after.tables[entry.key];
              if (afterCount == null || afterCount != entry.value) {
                failures.add(
                  'Table ${entry.key} would lose saved rows (before: ${entry.value}, after: ${afterCount ?? 0}). Preserve every row or say so in a visible delete step.',
                );
              }
            }
            if (after.kvCount != before.kvCount) {
              failures.add(
                'Monofile settings (kv) would change during setup. Setup steps must not touch settings.',
              );
            }
          }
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
  final trust = scanForTrust(code: candidateCode, manifest: newManifest);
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
  if (newManifest != null) {
    final oldWarnings = migrationSummary(
      oldManifest.migrations,
    ).where((l) => l.startsWith('WARNING:')).toSet();
    for (final w in trust.destructiveWarnings) {
      if (!oldWarnings.contains(w)) failures.add(w);
    }
  }
  if (trust.cannotTell) {
    warnings.add(
      'Monofile could not fully check this file: it contains encoded or dynamically built code.',
    );
  }
  return (failures, warnings);
}

/// Builds an Improve candidate: assembles the improve prompt from
/// the installed app (schema-only, no sample rows, no QnA, no
/// design) and runs the shared generate-verify-repair loop with
/// upgrade verification.
Future<AgentResult> buildAgentImproveCandidate({
  required MonofileStore store,
  required AppMeta app,
  required AgentTransport transport,
  required String baseUrl,
  required String apiKey,
  required String model,
  required String changeRequest,
  int maxTokensPerCall = 8192,
  Map<String, dynamic> extraBody = const {},
  int timeoutSeconds = 180,
  Future<bool> Function(AgentRequest request)? confirmSend,
}) async {
  final code = await store.codeFile(app).readAsString();
  final canonical = parseManifest(code) ?? syntheticManifestFor(app);
  final schemaText = (await store.schemaAndRows(
    app,
    includeRows: false,
  )).schema;
  final promptText = buildImprovePrompt(
    code: code,
    manifestJson: jsonEncode(canonical.toJson()),
    schemaVersion: app.schemaVersion,
    schemaText: schemaText,
    changeRequest: changeRequest,
    runtime: app.format,
  );
  return buildAgentCandidate(
    store: store,
    transport: transport,
    baseUrl: baseUrl,
    apiKey: apiKey,
    model: model,
    promptText: promptText,
    maxTokensPerCall: maxTokensPerCall,
    extraBody: extraBody,
    timeoutSeconds: timeoutSeconds,
    confirmSend: confirmSend,
    expectedFormat: appFormatFromLabel(app.format),
    verifyOverride: (candidate) => verifyAgentImproveCandidate(
      store,
      app: app,
      currentCode: code,
      candidateCode: candidate,
    ),
  );
}

/// Applies a verified Improve candidate deny-all-declared through
/// the shared upgrade core. The caller closes any runner for the
/// app first; this wrapper never chooses the policy.
Future<UpgradeApplyResult> installAgentUpgradeCandidate(
  MonofileStore store, {
  required AppMeta app,
  required String code,
  void Function(UpgradeStage stage)? onStage,
}) async {
  final manifest = parseManifest(code);
  if (manifest == null) {
    throw StateError('agent upgrade candidate has no manifest');
  }
  return store.applyUpgrade(
    app,
    code,
    manifest,
    approvals: const DenyAllUpgradeApprovalPolicy(),
    onStage: onStage,
    historyLabel: 'Updated with AI on this phone',
  );
}

Future<AgentResult> buildAgentCandidate({
  required MonofileStore store,
  required AgentTransport transport,
  required String baseUrl,
  required String apiKey,
  required String model,
  required String promptText,
  int maxTokensPerCall = 8192,
  Map<String, dynamic> extraBody = const {},
  int timeoutSeconds = 180,
  Future<bool> Function(AgentRequest request)? confirmSend,
  AppFormat? expectedFormat,
  Future<(List<String>, List<String>)> Function(String code)? verifyOverride,
}) async {
  const placeholderMarkers = [
    '<describe your app here>',
    '<describe the change you want here>',
    '<describe anything to preserve or change',
  ];
  if (placeholderMarkers.any(promptText.contains)) {
    return const AgentResult(
      code: null,
      formatLabel: 'html',
      format: AppFormat.html,
      failures: [
        'The prompt still has an empty placeholder slot. Fill in your idea first, then try again.',
      ],
      warnings: [],
      attempts: 0,
      tokensUsed: null,
      transportError: null,
    );
  }
  if (promptText.length > 90000) {
    return AgentResult(
      code: null,
      formatLabel: 'html',
      format: AppFormat.html,
      failures: [
        'That task is too large to send here (${promptText.length} characters). Use Copy prompt instead, or split the task into smaller pieces.',
      ],
      warnings: const [],
      attempts: 0,
      tokensUsed: null,
      transportError: null,
    );
  }
  final effectiveMaxTokens =
      promptText.length > 48000 && maxTokensPerCall < 16384
      ? 16384
      : maxTokensPerCall;
  final messages = <AgentMessage>[(role: 'user', content: promptText)];
  int? tokensUsed;
  var lastFormat = AppFormat.html;
  var lastNotes = '';
  List<String> lastFailures = const [];
  List<String> lastWarnings = const [];
  var attempts = 0;
  for (var round = 0; round <= kAgentMaxRepairs; round++) {
    attempts = round + 1;
    final request = AgentRequest(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
      messages: List.unmodifiable(messages),
      maxTokens: effectiveMaxTokens,
      extraBody: extraBody,
      timeoutSeconds: timeoutSeconds,
    );
    if (confirmSend != null && !await confirmSend(request)) {
      return AgentResult(
        code: null,
        formatLabel: _formatLabel(lastFormat),
        format: lastFormat,
        failures: lastFailures,
        warnings: lastWarnings,
        attempts: round,
        tokensUsed: tokensUsed,
        transportError:
            'Sending cancelled. Nothing was sent in this round and nothing was installed.',
      );
    }
    final AgentReply reply;
    try {
      reply = await transport(request);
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
      final ranOut = reply.finishReason == 'length';
      lastFailures = [
        ranOut
            ? 'The provider ran out of output space before finishing the file. Raise max tokens, or turn thinking off, then try again.'
            : 'The provider returned an empty answer.',
      ];
      lastWarnings = const [];
      if (ranOut || round == kAgentMaxRepairs) break;
      messages.add((
        role: 'user',
        content:
            'Your last reply was empty. Output only the complete file, '
            'with no other text.',
      ));
      continue;
    }
    final extracted = extractAgentCandidate(reply.content);
    lastFormat = extracted.format;
    lastNotes = scrubAgentSecrets(extracted.notes, apiKey: apiKey);
    final candidateCode = stripExportBlock(extracted.code);
    final formatMismatch =
        expectedFormat != null && extracted.format != expectedFormat
        ? 'Expected a ${expectedFormat.name} file here, but the reply was detected as ${extracted.format.name}.'
        : null;
    // Candidate-contains-key guard: a file embedding the user's
    // credential can never install, and the repair copy is scrubbed.
    final List<String> failures;
    final List<String> warnings;
    if (formatMismatch != null) {
      failures = [formatMismatch];
      warnings = const [];
    } else if (apiKey.isNotEmpty && candidateCode.contains(apiKey)) {
      failures = [
        'The candidate contains your provider key text, so it cannot be installed.',
      ];
      warnings = const [];
    } else {
      final (f, w) = verifyOverride != null
          ? await verifyOverride(candidateCode)
          : await verifyAgentCandidate(store, code: candidateCode);
      failures = f;
      warnings = w;
    }
    // Single scrub choke point: everything displayed or resent to
    // the provider passes through here (paths and secrets removed,
    // length capped).
    final scrubbedFailures = failures.map((f) {
      var s = scrubAgentSecrets(f, apiKey: apiKey);
      s = s.replaceAll(store.root.path, '<private folder>');
      if (s.length > 500) s = s.substring(0, 500);
      return s;
    }).toList();
    final scrubbedWarnings = warnings
        .map((w) => scrubAgentSecrets(w, apiKey: apiKey))
        .toList();
    lastFailures = scrubbedFailures;
    lastWarnings = scrubbedWarnings;
    if (scrubbedFailures.isEmpty) {
      return AgentResult(
        code: candidateCode,
        formatLabel: _formatLabel(extracted.format),
        format: extracted.format,
        failures: const [],
        warnings: scrubbedWarnings,
        notes: extracted.notes,
        attempts: attempts,
        tokensUsed: tokensUsed,
        transportError: null,
      );
    }
    if (round == kAgentMaxRepairs) break;
    messages.add((
      role: 'assistant',
      content: scrubAgentSecrets(candidateCode, apiKey: apiKey),
    ));
    messages.add((
      role: 'user',
      content:
          'Fix these problems and output only the complete corrected file:\n'
          '${scrubbedFailures.map((f) => '- $f').join('\n')}',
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
    notes: lastNotes,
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
  String sourceLabel = 'Created with AI on this phone (prototype)',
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
    source: sourceLabel,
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
      label: sourceLabel.replaceAll(' (prototype)', ''),
    );
  } catch (e) {
    debugPrint('agent install history record failed: ${e.runtimeType}');
  }
  return meta;
}
