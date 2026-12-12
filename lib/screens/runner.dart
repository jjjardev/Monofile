import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../export_block.dart';
import '../models.dart';
import '../prompt_kit.dart';
import '../storage.dart';

const String hostVersion = '1.0';

/// Sandboxed per-app runner (D30/D53/D57): unique per-app origin served by
/// interception, strict CSP, per-instance bridge token, statement
/// allowlist, watchdog. Phase-2 formats show an unavailable pane.
class RunnerScreen extends StatefulWidget {
  final MonofileStore store;
  final AppMeta app;
  const RunnerScreen({super.key, required this.store, required this.app});

  @override
  State<RunnerScreen> createState() => _RunnerScreenState();
}

class _RunnerScreenState extends State<RunnerScreen> {
  InAppWebViewController? _controller;
  final String _token =
      '${DateTime.now().microsecondsSinceEpoch}-${identityHashCode(Object())}';
  final List<String> _console = [];
  DateTime _lastPing = DateTime.now();
  bool _loaded = false;
  bool _killDialogOpen = false;
  bool _permissionsChecked = false;
  bool _fullscreen = false;
  Timer? _watchdog;
  Future<void> _lock = Future.value();
  Manifest? _manifest;
  String _servedHtml = '';

  AppMeta get app => widget.app;

  @override
  void initState() {
    super.initState();
    widget.store.closeDb(app.uuid); // runner opens fresh; harmless if closed
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final code = await widget.store.codeFile(app).readAsString();
      final clean = app.format == 'html' || app.format == 'hybrid' ? sanitizeHtmlDocument(stripExportBlock(code)) : stripExportBlock(code);
      _manifest = parseManifest(clean);
      _servedHtml = _injectCsp(clean);
    } catch (_) {
      _servedHtml = '<html><body><p>Could not load this app file.</p></body></html>';
    }
    app.lastOpenedAt = DateTime.now();
    await widget.store.save();
    if (mounted) setState(() {});
    _checkPermissions();
  }

  String _csp() {
    final hosts = app.approvedHosts;
    final connect = hosts.isEmpty
        ? "'none'"
        : hosts.map((h) => 'https://$h wss://$h').join(' ');
    return "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
        "img-src data: blob:; font-src data:; media-src data: blob:; worker-src blob:; "
        "connect-src $connect; object-src 'none'; base-uri 'none'; form-action 'self'";
  }

  String _injectCsp(String html) {
    final meta = '<meta http-equiv="Content-Security-Policy" content="${_csp()}">';
    final head = RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(html);
    if (head != null) {
      return html.replaceRange(head.end, head.end, meta);
    }
    return meta + html;
  }

  Future<void> _checkPermissions() async {
    if (_permissionsChecked || app.format != 'html') return;
    _permissionsChecked = true;
    final perms = _manifest?.permissions ?? [];
    final hosts = _manifest?.networkAllowlist ?? [];
    final missingPerms =
        perms.where((p) => !app.approvedPermissions.contains(p)).toList();
    final missingHosts =
        hosts.where((h) => !app.approvedHosts.contains(h)).toList();
    if (missingPerms.isEmpty && missingHosts.isEmpty) return;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${app.name} asks for:'),
        content: Text([
          if (missingPerms.isNotEmpty)
            'Permissions: ${missingPerms.join(', ')}',
          if (missingHosts.isNotEmpty)
            'Network hosts: ${missingHosts.join(', ')}',
          '',
          'You can change this later in the app menu. Denying is safe: the app still runs offline.',
        ].join('\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Deny')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Approve')),
        ],
      ),
    );
    if (ok == true) {
      app.approvedPermissions = {...app.approvedPermissions, ...missingPerms}.toList();
      app.approvedHosts = {...app.approvedHosts, ...missingHosts}.toList();
      await widget.store.save();
      // Rebuild served HTML so CSP connect-src reflects approvals.
      final code = await widget.store.codeFile(app).readAsString();
      _servedHtml = _injectCsp(stripExportBlock(code));
      if (mounted) setState(() {});
    }
  }

  void _log(String line) {
    final stamp = DateTime.now();
    final hh = stamp.hour.toString().padLeft(2, '0');
    final mm = stamp.minute.toString().padLeft(2, '0');
    final ss = stamp.second.toString().padLeft(2, '0');
    if (!mounted) return;
    setState(() {
      _console.add('[$hh:$mm:$ss] $line');
      if (_console.length > 500) _console.removeAt(0);
    });
  }

  Future<T> _serialized<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _lock = _lock.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  dynamic _jsonSafe(dynamic v) {
    if (v is Uint8List) return {'__blob_b64': base64Encode(v)};
    return v;
  }

  Future<dynamic> _handleBridge(Map<String, dynamic> payload) async {
    if (payload['token'] != _token) return {'error': 'invalid bridge token'};
    final method = payload['method']?.toString() ?? '';
    final args = (payload['args'] as Map?)?.cast<String, dynamic>() ?? {};
    switch (method) {
      case 'log':
        final level = args['level']?.toString() ?? 'info';
        if (level == 'ping') {
          _lastPing = DateTime.now();
        } else {
          _log('$level: ${args['message']}');
        }
        return {'ok': true};
      case 'db.query':
        return _serialized(() => _dbQuery(args));
      case 'kv.get':
        return _serialized(() async {
          final db = await widget.store.dbFor(app);
          await widget.store.ensureKvTable(db);
          final rows = await db.rawQuery(
              'SELECT v FROM _monofile_kv WHERE k = ?', [args['key']?.toString()]);
          if (rows.isEmpty) return null;
          try {
            return jsonDecode(rows.first['v']?.toString() ?? 'null');
          } catch (_) {
            return rows.first['v'];
          }
        });
      case 'kv.set':
        return _serialized(() async {
          final db = await widget.store.dbFor(app);
          await widget.store.ensureKvTable(db);
          await db.insert(
              '_monofile_kv',
              {'k': args['key']?.toString(), 'v': jsonEncode(args['value'])},
              conflictAlgorithm: ConflictAlgorithm.replace);
          return {'ok': true};
        });
      case 'kv.delete':
        return _serialized(() async {
          final db = await widget.store.dbFor(app);
          await widget.store.ensureKvTable(db);
          await db.delete('_monofile_kv',
              where: 'k = ?', whereArgs: [args['key']?.toString()]);
          return {'ok': true};
        });
      case 'notify':
        return _notify(args);
      case 'pickFile':
        return _pickFile();
      case 'exportText':
        return _exportText(args);
      default:
        return {'error': 'unknown method: $method'};
    }
  }

  Future<dynamic> _dbQuery(Map<String, dynamic> args) async {
    final sql = (args['sql'] ?? '').toString();
    final params = (args['params'] as List?) ?? [];
    if (!statementAllowed(sql)) {
      _log('db.query rejected (statement not allowed)');
      return {'error': 'Statement type not allowed through the bridge'};
    }
    final db = await widget.store.dbFor(app);
    await widget.store.ensureKvTable(db);
    final first = sql.trim().split(RegExp(r'\s+')).first.toUpperCase();
    try {
      if (first == 'SELECT' || first == 'WITH') {
        final rows = await db.rawQuery(sql, params.cast<dynamic>());
        _log('db.query SELECT -> ${rows.length} row(s)');
        return rows
            .map((r) => r.map((k, v) => MapEntry(k, _jsonSafe(v))))
            .toList();
      }
      final affected = await db.rawUpdate(sql, params.cast<dynamic>());
      _log('db.query $first -> $affected row(s) affected');
      return {'affected': affected};
    } catch (e) {
      _log('db.query error: $e');
      return {'error': e.toString()};
    }
  }

  Future<dynamic> _notify(Map<String, dynamic> args) async {
    if (!app.approvedPermissions.contains('notifications')) {
      return {'error': 'notifications permission not granted'};
    }
    var granted = false;
    try {
      granted = await const MethodChannel('com.jjjardev.monofile/intake')
              .invokeMethod<bool>('requestNotifications') ??
          false;
    } catch (_) {}
    final title = (args['title'] ?? 'Monofile').toString();
    final body = (args['body'] ?? '').toString();
    _log('notify: $title${body.isEmpty ? '' : ' — $body'} (permission: $granted)');
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(body.isEmpty ? title : '$title\n$body')));
    }
    return {'ok': true, 'permission': granted};
  }

  Future<dynamic> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final f = files.isEmpty ? null : files.single;
    if (f == null) return null;
    final Uint8List bytes = await f.readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) return {'error': 'file too large (10 MB cap)'};
    return {'name': f.name, 'bytesB64': base64Encode(bytes)};
  }

  Future<dynamic> _exportText(Map<String, dynamic> args) async {
    final filename = (args['filename'] ?? 'export.txt').toString();
    final text = (args['text'] ?? '').toString();
    final dir = Directory('${widget.store.root.path}/exports');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$filename');
    await file.writeAsString(text);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Export from ${app.name}'));
    return {'ok': true};
  }

  void _startWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_loaded || _killDialogOpen || !mounted) return;
      if (DateTime.now().difference(_lastPing).inSeconds >= 10) {
        _killDialogOpen = true;
        final kill = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('App is not responding'),
            content: Text(
                '${app.name} has not responded for 10 seconds. Killing it will not lose saved database rows.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Keep waiting')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Kill app')),
            ],
          ),
        );
        _killDialogOpen = false;
        _lastPing = DateTime.now();
        if (kill == true && mounted) Navigator.pop(context);
      }
    });
  }

  Future<void> _setFullscreen(bool value) async {
    setState(() => _fullscreen = value);
    if (value) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _copyForAi({required bool full}) async {
    final log = _console.join('\n');
    final String text;
    if (full) {
      final code = await widget.store.codeFile(app).readAsString();
      final m = _manifest;
      final manifestJson = m == null
          ? jsonEncode({
              'name': app.name,
              'version': app.version,
              'schemaVersion': app.schemaVersion,
              'manifestId': app.manifestId,
            })
          : jsonEncode({
              'id': m.id,
              'name': m.name,
              'version': m.version,
              'minHost': m.minHost,
              'runtime': m.runtime,
              'permissions': m.permissions,
              'network': {'allowlist': m.networkAllowlist},
              'schema': {
                'version': m.schemaVersion,
                'migrations': m.migrations
                    .map((x) => {'to': x.to, 'sql': x.sql})
                    .toList(),
              },
            });
      text = buildConsolePromptFull(
        improvePrompt: buildImprovePrompt(
          code: code,
          manifestJson: manifestJson,
          schemaVersion: app.schemaVersion,
        ),
        consoleLog: log,
      );
    } else {
      text = buildConsolePromptLight(
        appName: app.name,
        version: app.version,
        schemaVersion: app.schemaVersion,
        consoleLog: log,
      );
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(full
              ? 'Copied: file + prompt + log. Paste it into a fresh AI chat.'
              : 'Copied: prompt + log. Paste it into the AI chat that has this app\'s context.')));
    }
  }

  Future<void> _showConsole() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.7,
        child: Column(
          children: [
            AppBar(
              automaticallyImplyLeading: false,
              title: const Text('Console'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: 'Copy all console text',
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: _console.join('\n')));
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                          content: Text('Console copied.')));
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.share),
                  tooltip: 'Export log (row values are never logged)',
                  onPressed: () async {
                    final dir = Directory('${widget.store.root.path}/exports');
                    await dir.create(recursive: true);
                    final f = File('${dir.path}/${app.name}-console.log');
                    await f.writeAsString(_console.join('\n'));
                    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'Console log from ${app.name}'));
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.copy_all),
                      label: const Text('Copy: file + prompt + log'),
                      onPressed: () => _copyForAi(full: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy: prompt + log'),
                      onPressed: () => _copyForAi(full: false),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _console.isEmpty
                  ? const Center(child: Text('No console output yet.'))
                  : SelectionArea(
                      child: ListView.builder(
                        itemCount: _console.length,
                        itemBuilder: (_, i) => ListTile(
                            dense: true,
                            title: SelectableText(_console[i],
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 12))),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  String get _origin => 'monofile://app/${app.uuid}';

  String get _shim => '''
window.monofile = (() => {
  const token = '$_token';
  async function call(method, args) {
    const r = await window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: method, args: args || {}});
    if (r && r.error) throw new Error(r.error);
    return r;
  }
  window.addEventListener('error', function(e) {
    try { window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'error', message: String(e.message || 'script error')}}); } catch (err) {}
  });
  setInterval(function() {
    try { window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'ping', message: 'ping'}}); } catch (err) {}
  }, 1000);
  return {
    version: '$hostVersion',
    db: { query: function(sql, params) { return call('db.query', {sql: String(sql), params: params || []}); } },
    kv: {
      get: function(k) { return call('kv.get', {key: String(k)}); },
      set: function(k, v) { return call('kv.set', {key: String(k), value: v === undefined ? null : v}); },
      delete: function(k) { return call('kv.delete', {key: String(k)}); }
    },
    notify: function(t, b) { return call('notify', {title: String(t || ''), body: String(b || '')}); },
    pickFile: function() { return call('pickFile', {}); },
    exportText: function(f, t) { return call('exportText', {filename: String(f), text: String(t)}); },
    py: { call: function() { return Promise.reject(new Error('Python runtime arrives in phase 2')); } }
  };
})();
''';

  @override
  void dispose() {
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _watchdog?.cancel();
    widget.store.closeDb(app.uuid);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaffold = Scaffold(
      appBar: _fullscreen
          ? null
          : AppBar(
        title: Text(app.name),
        actions: [
          IconButton(
              icon: const Icon(Icons.terminal),
              tooltip: 'Console',
              onPressed: _showConsole),
          IconButton(
            icon: Icon(
                _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
            tooltip: _fullscreen ? 'Exit full screen' : 'Full screen',
            onPressed: () => _setFullscreen(!_fullscreen),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reload',
            onPressed: () {
              _lastPing = DateTime.now();
              _controller?.reload();
            },
          ),
        ],
      ),
      body: app.format != 'html'
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.terminal, size: 56),
                    const SizedBox(height: 16),
                    Text(
                      app.format == 'hybrid'
                          ? 'Hybrid (Python) apps arrive with the phase-2 Python runtime.'
                          : 'Python apps arrive with the phase-2 Python runtime (gated by the device spike).',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                        'This file is saved in your library and will run once Python ships. HTML apps run today.',
                        textAlign: TextAlign.center),
                  ],
                ),
              ),
            )
          : InAppWebView(
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                allowFileAccess: false,
                allowContentAccess: false,
                javaScriptCanOpenWindowsAutomatically: false,
                supportMultipleWindows: false,
                mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                thirdPartyCookiesEnabled: false,
                cacheEnabled: false,
                useHybridComposition: true,
              ),
              initialUrlRequest: URLRequest(
                  url: WebUri.uri(Uri.parse('$_origin/index.html'))),
              initialUserScripts: UnmodifiableListView<UserScript>([
                UserScript(
                    source: _shim,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                    forMainFrameOnly: true),
              ]),
              onWebViewCreated: (controller) {
                _controller = controller;
                controller.addJavaScriptHandler(
                  handlerName: 'MonofileBridge',
                  callback: (args) async {
                    if (args.isEmpty || args.first is! Map) {
                      return {'error': 'bad bridge payload'};
                    }
                    final payload =
                        (args.first as Map).cast<String, dynamic>();
                    return _handleBridge(payload);
                  },
                );
              },
              onLoadStart: (_, _) {
                _loaded = false;
                _lastPing = DateTime.now();
              },
              onLoadStop: (_, _) {
                _loaded = true;
                _lastPing = DateTime.now();
                _startWatchdog();
              },
              onConsoleMessage: (_, msg) {
                if (msg.message.isNotEmpty) _log('console: ${msg.message}');
              },
              onRenderProcessGone: (_, _) {
                _log('renderer process died; app data is intact');
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'The app view crashed. Your saved data is intact. Reopen the app to continue.')));
                }
              },
              shouldOverrideUrlLoading: (controller, action) async {
                final url = action.request.url.toString();
                if (url.startsWith(_origin)) {
                  return NavigationActionPolicy.ALLOW;
                }
                _log('navigation blocked: $url');
                return NavigationActionPolicy.CANCEL;
              },
              shouldInterceptRequest: (controller, request) async {
                final url = request.url.toString();
                final uri = Uri.parse(url);
                if (url.startsWith(_origin)) {
                  if (uri.pathSegments.isNotEmpty &&
                      uri.pathSegments.last == 'index.html') {
                    return WebResourceResponse(
                      contentType: 'text/html',
                      contentEncoding: 'utf-8',
                      statusCode: 200,
                      reasonPhrase: 'OK',
                      headers: const {
                        'Content-Type': 'text/html; charset=utf-8'
                      },
                      data: Uint8List.fromList(utf8.encode(_servedHtml)),
                    );
                  }
                  return WebResourceResponse(
                      contentType: 'text/plain',
                      statusCode: 404,
                      reasonPhrase: 'Not Found',
                      headers: const {'Content-Type': 'text/plain'},
                      data: Uint8List(0));
                }
                if (uri.scheme == 'data' || uri.scheme == 'blob') return null;
                final host = uri.host;
                if (app.approvedHosts.contains(host)) return null;
                _log('network blocked: $host');
                return WebResourceResponse(
                    contentType: 'text/plain',
                    statusCode: 403,
                    reasonPhrase: 'Forbidden',
                    headers: const {'Content-Type': 'text/plain'},
                    data: Uint8List(0));
              },
            ),
    );
    return PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullscreen) _setFullscreen(false);
      },
      child: _fullscreen
          ? Stack(
              children: [
                scaffold,
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: SafeArea(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _floatBtn(Icons.terminal, 'Console', _showConsole),
                        const SizedBox(width: 8),
                        _floatBtn(Icons.fullscreen_exit, 'Exit full screen',
                            () => _setFullscreen(false)),
                      ],
                    ),
                  ),
                ),
              ],
            )
          : scaffold,
    );
  }

  Widget _floatBtn(IconData icon, String tip, VoidCallback onPressed) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: IconButton(
        icon: Icon(icon, color: Colors.white),
        tooltip: tip,
        onPressed: onPressed,
      ),
    );
  }
}
