// BYOK agent pilot (D108): transport is injected, so these tests
// never touch a network or a real key. Fixtures are the contract:
// a good candidate verifies first try, a bad one gets repair
// rounds with plain failure text, transport errors stop at once.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/agent_service.dart';
import 'package:monofile/models.dart';
import 'package:monofile/prefs.dart';
import 'package:monofile/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const goodCode = r'''
<!-- Monofile-Builder: 1
Intent: Agent test app
App-Id: com.agent.test
App-Version: 1.0
Schema-Version: 1
MinHost: 1.0
Permissions: none
Network: deny
Changelog: 1.0 test
-->
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Agent Test</title>
<script type="application/json" id="monofile-manifest">
{"id":"com.agent.test","name":"Agent Test","version":"1.0","minHost":"1.0","runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL);"}]}}
</script></head>
<body><main><h1>Agent Test</h1><ul id="list"></ul></main>
<script>
async function render(){
  const rows = await monofile.db.query('SELECT name FROM items ORDER BY id');
  const ul = document.getElementById('list');
  for (const r of rows){ const li = document.createElement('li'); li.textContent = r.name; ul.appendChild(li); }
}
render();
</script></body></html>
''';

const badCode = r'''
<!-- Monofile-Builder: 1
Intent: Agent test app
App-Id: com.agent.test
App-Version: 1.0
Schema-Version: 1
MinHost: 1.0
Permissions: none
Network: deny
Changelog: 1.0 test
-->
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Agent Test</title>
<script type="application/json" id="monofile-manifest">
{"id":"com.agent.test","name":"Agent Test","version":"1.0","minHost":"1.0","runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL);"}]}}
</script></head>
<body><main><h1>Agent Test</h1></main>
<script>
fetch('https://tracker.example.com/collect');
</script></body></html>
''';

void main() {
  late MonofileStore store;
  late Directory tmp;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = await Directory.systemTemp.createTemp('monofile-agent-test-');
    store = MonofileStore()..debugSetRoot(tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<AgentResult> runWith(AgentTransport transport) {
    return buildAgentCandidate(
      store: store,
      transport: transport,
      baseUrl: 'https://provider.example/v1',
      apiKey: 'test-key-not-real',
      model: 'test-model',
      promptText: 'Build a tiny agent test app.',
    );
  }

  test('good candidate verifies first try and installs deny-all', () async {
    final result = await runWith(
      (req) async => AgentReply(content: goodCode, totalTokens: 123),
    );
    expect(result.success, isTrue);
    expect(result.attempts, 1);
    expect(result.tokensUsed, 123);
    expect(result.formatLabel, 'html');

    final meta = await installAgentCandidate(
      store,
      code: result.code!,
      formatLabel: result.formatLabel,
    );
    expect(meta.name, 'Agent Test');
    expect(meta.approvedPermissions, isEmpty);
    expect(meta.approvedHosts, isEmpty);
    expect(await store.codeFile(meta).exists(), isTrue);
    await store.dbFor(meta);
  });

  test('undeclared host gets one repair round, then succeeds', () async {
    var calls = 0;
    String? repairText;
    final result = await runWith((req) async {
      calls++;
      if (calls == 1) {
        return AgentReply(content: badCode, totalTokens: 10);
      }
      repairText = req.messages.last.content;
      return AgentReply(content: goodCode, totalTokens: 20);
    });
    expect(result.success, isTrue);
    expect(result.attempts, 2);
    expect(result.tokensUsed, 30);
    expect(repairText, contains('tracker.example.com'));
    expect(repairText, contains('Fix these problems'));
  });

  test('persistent failure stops after the repair cap', () async {
    final result = await runWith(
      (req) async => const AgentReply(content: badCode, totalTokens: 5),
    );
    expect(result.success, isFalse);
    expect(result.attempts, kAgentMaxRepairs + 1);
    expect(result.code, isNull);
    expect(result.failures.join(' '), contains('tracker.example.com'));
  });

  test('transport error stops immediately with a plain message', () async {
    final result = await runWith((req) async {
      throw const AgentException('The provider returned HTTP 401: bad key');
    });
    expect(result.attempts, 1);
    expect(result.transportError, contains('HTTP 401'));
    expect(result.success, isFalse);
  });

  test('keystore helpers round-trip through the channel', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('com.jjjardev.monofile/intake');
    final backing = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final slot = call.arguments['slot'] as String;
          return switch (call.method) {
            'keyStorePut' => backing[slot] = call.arguments['value'] as String,
            'keyStoreGet' => backing[slot],
            'keyStoreDelete' => backing.remove(slot) != null,
            _ => null,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    expect(agentKeySlot('deepseek'), 'agent_deepseek');
    await saveAgentKey(agentKeySlot('deepseek'), 'sk-test-123');
    expect(await loadAgentKey(agentKeySlot('deepseek')), 'sk-test-123');
    await deleteAgentKey(agentKeySlot('deepseek'));
    expect(await loadAgentKey(agentKeySlot('deepseek')), isNull);
  });

  test('agent prefs round-trip and clear', () {
    const p0 = Prefs();
    expect(p0.agentProvider, isNull);
    final p1 = p0.copyWith(
      agentProvider: 'deepseek',
      agentModel: 'deepseek-flash',
    );
    final back = Prefs.fromJson(p1.toJson());
    expect(back.agentProvider, 'deepseek');
    expect(back.agentModel, 'deepseek-flash');
    final cleared = back.copyWith(agentProvider: null, agentModel: null);
    expect(cleared.agentProvider, isNull);
    expect(Prefs.fromJson(cleared.toJson()).agentModel, isNull);

    final configured = p0.copyWith(
      agentThinking: false,
      agentEffort: 'low',
      agentMaxTokens: 4096,
      agentBaseUrl: 'https://example.test/v1',
    );
    final back2 = Prefs.fromJson(configured.toJson());
    expect(back2.agentThinking, isFalse);
    expect(back2.agentEffort, 'low');
    expect(back2.agentMaxTokens, 4096);
    expect(back2.agentBaseUrl, 'https://example.test/v1');
    final clamped = Prefs.fromJson({
      ...configured.toJson(),
      'agentEffort': 'bogus',
      'agentMaxTokens': 999999,
      'agentTimeoutSeconds': 9999,
    });
    expect(clamped.agentEffort, 'high');
    expect(clamped.agentMaxTokens, 65536);
    expect(clamped.agentTimeoutSeconds, 600);
    expect(Prefs.fromJson(const {}).agentTimeoutSeconds, 180);
  });

  test('provider presets carry DeepSeek base, model, thinking-on', () {
    expect(kAgentProviderPresets.first.id, 'deepseek');
    final deepseek = kAgentProviderPresets.firstWhere(
      (p) => p.id == 'deepseek',
    );
    expect(deepseek.baseUrl, 'https://api.deepseek.com');
    expect(deepseek.defaultModel, 'deepseek-flash');
    // Thinking shaping is caller-configured via
    // agentRequestExtraBody, not baked into presets.
    expect(
      agentRequestExtraBody(
        providerId: 'deepseek',
        thinking: true,
        effort: 'high',
      ),
      {
        'thinking': {'type': 'enabled'},
        'reasoning_effort': 'high',
      },
    );
    expect(
      agentRequestExtraBody(
        providerId: 'deepseek',
        thinking: false,
        effort: 'max',
      ),
      {
        'thinking': {'type': 'disabled'},
      },
    );
    expect(
      agentRequestExtraBody(
        providerId: 'custom',
        thinking: true,
        effort: 'low',
      ),
      {'reasoning_effort': 'low'},
    );
    expect(
      agentRequestExtraBody(
        providerId: 'custom',
        thinking: false,
        effort: 'high',
      ),
      isEmpty,
    );
    expect(
      agentRequestExtraBody(
        providerId: 'openai',
        thinking: true,
        effort: 'high',
      ),
      isEmpty,
    );
    expect(
      agentRequestExtraBody(
        providerId: 'deepseek',
        thinking: true,
        effort: 'bogus',
      ),
      {
        'thinking': {'type': 'enabled'},
        'reasoning_effort': 'high',
      },
    );
    final openai = kAgentProviderPresets.firstWhere((p) => p.id == 'openai');
    expect(openai.baseUrl, 'https://api.openai.com/v1');
  });

  test('extraBody reaches the transport unchanged', () async {
    Map<String, dynamic>? seen;
    final preset = kAgentProviderPresets.firstWhere((p) => p.id == 'deepseek');
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async {
        seen = req.extraBody;
        return AgentReply(content: goodCode, totalTokens: 1);
      },
      baseUrl: preset.baseUrl,
      apiKey: 'test-key-not-real',
      model: preset.defaultModel,
      promptText: 'Build a tiny agent test app.',
      extraBody: const {
        'thinking': {'type': 'enabled'},
        'reasoning_effort': 'high',
      },
    );
    expect(result.success, isTrue);
    expect(seen, {
      'thinking': {'type': 'enabled'},
      'reasoning_effort': 'high',
    });
  });

  test('base URL validator: loopback only for http, no tricks', () {
    for (final bad in [
      'http://127.evil.example/v1',
      'http://10.evil.example/v1',
      'http://192.168.evil.example/v1',
      'http://127.0.0.1.evil.example/v1',
      'http://192.168.1.5/v1',
      'http://10.0.0.5/v1',
      'http://box.local/v1',
      'http://0.0.0.0/v1',
      'https://user:pass@api.example.com/v1',
      'https://api.example.com/v1?x=1',
      'https://api.example.com/v1#frag',
      'https://api.example.com:0/v1',
      'api.example.com/v1',
    ]) {
      expect(
        () => validateAgentBaseUrl(bad),
        throwsA(isA<AgentException>()),
        reason: bad,
      );
    }
    for (final good in [
      'https://api.deepseek.com',
      'https://192.168.1.5/v1',
      'http://127.0.0.1:8080/v1',
      'http://localhost:1234/v1',
      'http://localhost.:1234/v1',
      'http://[::1]:8080/v1',
    ]) {
      expect(validateAgentBaseUrl(good).uri.host, isNotEmpty, reason: good);
    }
    expect(
      validateAgentBaseUrl('https://api.deepseek.com').origin,
      'https://api.deepseek.com',
    );
  });

  test('confirmSend false sends nothing and installs nothing', () async {
    var calls = 0;
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async {
        calls++;
        return AgentReply(content: goodCode, totalTokens: 1);
      },
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'test-key-not-real',
      model: 'deepseek-flash',
      promptText: 'Build a tiny agent test app.',
      confirmSend: (req) async => false,
    );
    expect(calls, 0);
    expect(result.transportError, contains('Sending cancelled'));
    expect(result.code, isNull);
  });

  test('candidate containing the key is scrubbed and repaired', () async {
    var calls = 0;
    String? repairAssistant;
    final keyed = goodCode.replaceAll(
      'Agent Test',
      'Agent Test test-key-not-real',
    );
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async {
        calls++;
        if (calls == 1) return AgentReply(content: keyed, totalTokens: 1);
        repairAssistant = req.messages
            .firstWhere((m) => m.role == 'assistant')
            .content;
        return AgentReply(content: goodCode, totalTokens: 1);
      },
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'test-key-not-real',
      model: 'deepseek-flash',
      promptText: 'Build a tiny agent test app.',
    );
    expect(result.success, isTrue);
    expect(result.attempts, 2);
    expect(repairAssistant, isNot(contains('test-key-not-real')));
    expect(repairAssistant, contains('***'));
  });

  test('verify failures are scrubbed of paths and secrets', () async {
    const badSql = r'''
<!doctype html>
<html><head><meta charset="utf-8"><title>BadSql</title>
<script type="application/json" id="monofile-manifest">
{"id":"com.agent.bad","name":"BadSql","version":"1.0","minHost":"1.0","runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLEx nope;"}]}}
</script>
</head><body><main><h1>BadSql</h1></main></body></html>
''';
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async =>
          const AgentReply(content: badSql, totalTokens: 1),
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'test-key-not-real',
      model: 'deepseek-flash',
      promptText: 'Build a tiny agent test app.',
    );
    expect(result.success, isFalse);
    expect(result.failures.join(' '), contains('test copy'));
    expect(result.failures.join(' '), isNot(contains(tmp.path)));
    expect(result.failures.join(' '), isNot(contains('test-key-not-real')));
  });

  test('empty reply retries as a repair round, then succeeds', () async {
    var calls = 0;
    final result = await runWith((req) async {
      calls++;
      if (calls == 1) return const AgentReply(content: '', totalTokens: 9);
      return const AgentReply(content: goodCode, totalTokens: 9);
    });
    expect(result.success, isTrue);
    expect(result.attempts, 2);
  });

  test('length finish with empty content stops with token guidance', () async {
    final result = await runWith(
      (req) async => const AgentReply(
        content: '',
        totalTokens: 9999,
        finishReason: 'length',
      ),
    );
    expect(result.success, isFalse);
    expect(result.attempts, 1);
    expect(result.failures.join(' '), contains('output space'));
    expect(result.failures.join(' '), contains('max tokens'));
  });

  test('placeholder prompts are refused before any send', () async {
    var calls = 0;
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async {
        calls++;
        return const AgentReply(content: goodCode);
      },
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'test-key-not-real',
      model: 'deepseek-flash',
      promptText: 'YOUR APP IDEA: <describe your app here>',
    );
    expect(calls, 0);
    expect(result.attempts, 0);
    expect(result.failures.join(' '), contains('placeholder'));
  });

  test('oversize prompts are refused before any send', () async {
    var calls = 0;
    final result = await buildAgentCandidate(
      store: store,
      transport: (req) async {
        calls++;
        return const AgentReply(content: goodCode);
      },
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'test-key-not-real',
      model: 'deepseek-flash',
      promptText: 'x' * 90001,
    );
    expect(calls, 0);
    expect(result.failures.join(' '), contains('too large'));
  });

  test('manifestless and runtime-mismatched candidates fail verify', () async {
    final (f1, _) = await verifyAgentCandidate(
      store,
      code: '<!doctype html><html><body>hi</body></html>',
    );
    expect(f1.join(' '), contains('no Monofile app details'));

    final mismatched = goodCode.replaceAll(
      '"runtime":["html"]',
      '"runtime":["python"]',
    );
    final (f2, _) = await verifyAgentCandidate(store, code: mismatched);
    expect(f2.join(' '), contains('runtime'));
  });

  test('extraction captures preamble and CHECK notes', () {
    final withNotes =
        '''
      Here is your app. It saves habits in one table.
      ```html
      $goodCode
      ```
      CHECK note: sync button removed, no server in Monofile
      ''';
    final extracted = extractAgentCandidate(withNotes);
    expect(extracted.code, contains('Agent Test'));
    expect(extracted.notes, contains('Here is your app'));
    expect(extracted.notes, contains('CHECK note: sync button removed'));
  });

  test('verifier flags broken chain and remote scripts', () async {
    const brokenChain = r'''
<!doctype html>
<html><head><meta charset="utf-8"><title>Broken</title>
<script type="application/json" id="monofile-manifest">
{"id":"com.agent.broken","name":"Broken","version":"1.0","minHost":"1.0","runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":2,"migrations":[{"to":1,"sql":"CREATE TABLE t (id INTEGER PRIMARY KEY);"}]}}
</script>
<script src="https://cdn.example.com/x.js"></script>
</head><body><main><h1>Broken</h1></main></body></html>
''';
    final (failures, _) = await verifyAgentCandidate(store, code: brokenChain);
    expect(failures.join('\n'), contains('incomplete'));
    expect(failures.join('\n'), contains('remote script'));
  });

  group('agent improve verification', () {
    late AppMeta app;
    late String currentCode;
    late Manifest v1;

    setUp(() async {
      v1 = Manifest(
        id: 'com.agent.test',
        name: 'Agent Test',
        schemaVersion: 1,
        migrations: const [
          Migration(
            1,
            'CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT);',
          ),
        ],
      );
      app = AppMeta(
        uuid: '55555555-5555-4555-8555-555555555555',
        name: 'Agent Test',
        format: 'html',
        source: 'test',
        contentHash: '0',
        manifestId: 'com.agent.test',
        schemaVersion: 1,
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
      );
      await store.installFreshDb(app, v1, null, 0);
      final db = await store.dbFor(app);
      await db.insert('items', {'name': 'keep-me'});
      await db.insert('items', {'name': 'keep-me-too'});
      currentCode = goodCode;
      await store.codeFile(app).writeAsString(currentCode);
      store.apps.add(app);
      await store.save();
    });

    String variant({
      String id = 'com.agent.test',
      int schema = 2,
      String extraMigration = "ALTER TABLE items ADD COLUMN tag TEXT;",
      String? migration1Sql,
    }) {
      final m1 =
          migration1Sql ??
          'CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL);';
      return '<!doctype html>\n<html><head><meta charset="utf-8"><title>Agent Test</title>'
          '<script type="application/json" id="monofile-manifest">'
          '{"id":"$id","name":"Agent Test","version":"1.1","minHost":"1.0","runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":$schema,"migrations":[{"to":1,"sql":"$m1"},{"to":2,"sql":"$extraMigration"}]}}'
          '</script></head><body><main><h1>Agent Test</h1></main></body></html>';
    }

    test('append-only candidate passes with no side effects', () async {
      final before = await store.dbRowCounts(store.dbFile(app));
      Future<int> snapCount() async {
        final dir = store.snapshotsDir(app);
        return await dir.exists() ? await dir.list().length : 0;
      }

      final snapsBefore = await snapCount();
      final (failures, _) = await verifyAgentImproveCandidate(
        store,
        app: app,
        currentCode: currentCode,
        candidateCode: variant(),
      );
      expect(failures, isEmpty);
      final after = await store.dbRowCounts(store.dbFile(app));
      expect(after.tables, before.tables);
      expect(after.kvCount, before.kvCount);
      expect(await snapCount(), snapsBefore);
      expect(app.schemaVersion, 1);
    });

    test('rewritten old migration and id change fail by name', () async {
      final (f1, _) = await verifyAgentImproveCandidate(
        store,
        app: app,
        currentCode: currentCode,
        candidateCode: variant(
          migration1Sql:
              'CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, extra TEXT);',
        ),
      );
      expect(f1.join(' '), contains('step 1 was rewritten'));

      final (f2, _) = await verifyAgentImproveCandidate(
        store,
        app: app,
        currentCode: currentCode,
        candidateCode: variant(id: 'com.agent.other'),
      );
      expect(f2.join(' '), contains('identity'));
    });

    test('row loss in new migration fails preservation compare', () async {
      final (failures, _) = await verifyAgentImproveCandidate(
        store,
        app: app,
        currentCode: currentCode,
        candidateCode: variant(extraMigration: 'DELETE FROM items;'),
      );
      expect(failures.join(' '), contains('lose saved rows'));
    });

    test('installAgentUpgradeCandidate denies all declared caps', () async {
      final candidate = variant().replaceAll(
        '"permissions":[]',
        '"permissions":["notifications"]',
      );
      final result = await installAgentUpgradeCandidate(
        store,
        app: app,
        code: candidate,
      );
      expect(result.applied, isTrue);
      expect(app.schemaVersion, 2);
      expect(app.approvedPermissions, isEmpty);
      expect(app.deniedPermissions, contains('notifications'));
      final db = await store.dbFor(app);
      final rows = await db.query('items');
      expect(rows.length, 2);
    });
  });
}
