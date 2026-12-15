import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../agent_service.dart';
import '../csp.dart';
import '../export_block.dart';
import '../models.dart';
import '../theme/app_tokens.dart';
import '../prompt_kit.dart';
import 'prompt_kit_screen.dart' show showAgentCreationFlow, showImproveFlow;
import '../python_host.dart';
import '../storage.dart';

/// Top-level isolate entry for Pyodide payload hashing:
/// SHA-256 of the 9.6MB wasm was ~0.5s on the UI isolate).
String _sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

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

class _RunnerScreenState extends State<RunnerScreen>
    with WidgetsBindingObserver {
  InAppWebViewController? _controller;
  final String _token =
      List<int>.generate(16, (_) => math.Random.secure().nextInt(256))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(); // CSPRNG bearer token, regenerated per run
  final List<String> _console = [];
  // Notifier, not setState: the badge repaints alone instead
  // of rebuilding the whole scaffold (incl. the WebView widget) per
  // log flush.
  final ValueNotifier<int> _unreadErrors = ValueNotifier<int>(0);
  bool _consoleTruncated = false;
  static final RegExp _newlineRe = RegExp(r'[\r\n]+');
  bool _consoleOpen = false;
  // Bumped on every log line so an open console sheet rebuilds live
  // (The sheet route does not share the runner's setState.)
  final ValueNotifier<int> _consoleRev = ValueNotifier<int>(0);
  // Progress drives only the AppBar indicator, so ticks do not rebuild
  // the whole scaffold.
  final ValueNotifier<double> _progress = ValueNotifier(0);
  final Stopwatch _cold = Stopwatch()..start();
  bool _coldLogged = false;
  bool _interactiveLogged = false;
  bool _disposed = false;
  DateTime? _loadStartedAt;
  DateTime? _lastNotifyAt;

  static bool _isErrorLine(String line) {
    final l = line.toLowerCase();
    return l.contains('error') ||
        l.contains('uncaught') ||
        l.contains('rejected') ||
        l.contains('failed') ||
        l.contains('blocked') ||
        l.contains('exception');
  }

  final ScrollController _consoleScroll = ScrollController();
  DateTime _lastPing = DateTime.now();
  bool _loaded = false;
  bool _prepared = false;
  bool _killDialogOpen = false;
  bool _permissionsChecked = false;
  bool _thumbDone = false;
  bool _fullscreen = false;
  Timer? _watchdog;
  // Python relay session transaction state (D55).
  Transaction? _pyTxn;
  Completer<void>? _pyTxnCompleter;
  Future<void>? _pyTxnFuture;
  Object? _pyTxnError;
  DateTime? _pyTxnSince;
  // Process-level Pyodide cache: verified bytes survive
  // runner pops, so hashing/decompression happens once per process,
  // not once per app open.
  static final Map<String, Uint8List> _pyAssets = {};
  Future<void> _lock = Future.value();
  Manifest? _manifest;
  String _servedHtml = '';

  AppMeta get app => widget.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.closeDb(app.uuid); // runner opens fresh; harmless if closed
    _prepare();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // JS timers freeze while the system dialogs/background the activity;
    // that is not an unresponsive app, so pause the watchdog (F-backlog).
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _loaded = false;
    } else if (state == AppLifecycleState.resumed) {
      _lastPing = DateTime.now();
      if (_controller != null) _loaded = true;
    }
  }

  Future<void> _prepare() async {
    try {
      final code = await widget.store.codeFile(app).readAsString();
      final clean = app.format == 'html' || app.format == 'hybrid'
          ? sanitizeHtmlDocument(stripExportBlock(code))
          : stripExportBlock(code);
      _manifest = parseManifest(clean);
      _servedHtml = _buildServed(clean);
    } catch (_) {
      _servedHtml =
          '<html><body><p>Could not load this app file.</p></body></html>';
    }
    app.lastOpenedAt = DateTime.now();
    // Gate WebView creation on preparation: creating it earlier serves an
    // empty document (blank page race on reopen). The metadata save is
    // off the critical path and must never hang the
    // runner on a full disk.
    if (mounted) {
      setState(() => _prepared = true);
    }
    debugPrint(
      'monofile prepared ms=${_cold.elapsedMilliseconds} app=${app.format}',
    );
    // Asset prefetch (cold-start split stamps showed ~600ms of
    // load+hash before loadPyodide): warm the process asset cache in
    // parallel with page render for Python/hybrid apps. Fire-and-
    // forget: _pyAsset dedupes via _pyAssets and fails closed.
    if (app.format == 'python' || app.format == 'hybrid') {
      for (final name in const [
        'pyodide.mjs',
        'pyodide.asm.mjs',
        'pyodide.asm.wasm',
        'python_stdlib.zip',
        'pyodide-lock.json',
      ]) {
        unawaited(_pyAsset(name).catchError((_) => Uint8List(0)));
      }
    }
    try {
      await widget.store.save();
    } catch (e) {
      _log('could not save library metadata: ${logSafeLine(e)}');
    }
    _checkPermissions();
  }

  // Policy strings live in lib/csp.dart as pure functions.
  String _csp() => buildHtmlCsp(app.approvedHosts);
  String _pyCsp() => buildPythonCsp(app.approvedHosts);

  static Map<String, String>? _pySums;

  // Runtime integrity check for the bundled Pyodide payload (D18/D85):
  // bytes are SHA-256-verified against assets/pyodide/SHA256SUMS.txt
  // before first serve in this session; a mismatch fails closed.
  Future<Uint8List> _pyAsset(String name) async {
    final cached = _pyAssets[name];
    if (cached != null) return cached;
    final sw = Stopwatch()..start();
    final data = await rootBundle.load('assets/pyodide/$name');
    final bytes = data.buffer.asUint8List();
    _pySums ??= parseSha256Sums(
      await rootBundle.loadString('assets/pyodide/SHA256SUMS.txt'),
    );
    final expected = _pySums![name];
    final actual = await compute(_sha256Hex, bytes);
    // PERF6-01 split stamp: load+hash cost per payload file, recorded
    // separately from loadPyodide/WASM compile in logcat.
    debugPrint(
      'monofile py-asset $name loadhash ms=${sw.elapsedMilliseconds} bytes=${bytes.length}',
    );
    if (expected == null || actual != expected) {
      _log('py asset integrity FAILED: $name (refusing to serve)');
      // Fail closed: an empty body makes the worker load fail visibly in
      // the console instead of executing unverified runtime code.
      return Uint8List(0);
    }
    _pyAssets[name] = bytes;
    return bytes;
  }

  /// Downscales a full-frame screenshot to a 512px-wide PNG for the
  /// 52dp library tile. Returns null on any failure so
  /// the caller can fall back to the original bytes.
  Future<Uint8List?> _downscaleThumb(Uint8List png) async {
    try {
      final codec = await ui.instantiateImageCodec(png, targetWidth: 512);
      final frame = await codec.getNextFrame();
      final bd = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      return bd?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  String _buildServed(String clean) {
    if (app.format == 'python') {
      return pythonHostPage(
        app.name,
        usage: _manifest?.usageText ?? parseManifest(clean)?.usageText ?? '',
      );
    }
    if (app.format == 'hybrid') {
      final extracted = extractPythonBlocks(clean);
      // Header CSP only (same delivery as the proven CLI page); a meta
      // CSP was observed to block worker module imports (F10 follow-up).
      return _injectHybrid(extracted.html, extracted.blocks);
    }
    return _injectCsp(clean);
  }

  String _injectHybrid(String html, List<String> blocks) {
    final script = hybridRuntimeScript(blocks);
    final idx = html.toLowerCase().lastIndexOf('</head>');
    if (idx >= 0) return html.replaceRange(idx, idx, script);
    return html + script;
  }

  String _injectCsp(String html) {
    final policy = app.format == 'html' ? _csp() : _pyCsp();
    final meta =
        '<meta http-equiv="Content-Security-Policy" content="$policy">';
    final head = RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(html);
    if (head != null) {
      return html.replaceRange(head.end, head.end, meta);
    }
    return meta + html;
  }

  Future<void> _checkPermissions() async {
    if (_permissionsChecked) return;
    _permissionsChecked = true;
    // v1 permission vocabulary is notifications only; anything
    // else a manifest claims is ignored, never persisted as approved.
    final perms = _manifest?.declaredPermissions ?? const <String>[];
    final hosts = _manifest?.declaredHosts ?? const <String>[];
    final missingPerms = perms
        .where(
          (p) =>
              !app.approvedPermissions.contains(p) &&
              !app.deniedPermissions.contains(p),
        )
        .toList();
    final missingHosts = hosts
        .where(
          (h) => !app.approvedHosts.contains(h) && !app.deniedHosts.contains(h),
        )
        .toList();
    // "Ask later" snoozes for 7 days instead of re-nagging every open.
    final snoozed =
        app.permissionsAskedAtMs > 0 &&
        DateTime.now().millisecondsSinceEpoch - app.permissionsAskedAtMs <
            const Duration(days: 7).inMilliseconds;
    if (snoozed) return;
    if (missingPerms.isEmpty && missingHosts.isEmpty) return;
    if (!mounted) return;
    final ok = await showDialog<dynamic>(
      context: context,
      // Not barrier-dismissible: tap-outside used to return
      // null, fall through every branch, and silently re-ask next open.
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('${app.name} would like to:'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in missingPerms)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.notifications_outlined, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${permissionLabel(p)}: show system notifications',
                        ),
                      ),
                    ],
                  ),
                ),
              if (missingHosts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.language, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Contact ${missingHosts.join(', ')} over the network',
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.xs),
              const Text(
                'Approving reloads the app so the new access takes effect. You can change this anytime: tap ⋮ beside the app in your library, then Permissions. Denying is safe: the app still runs offline, with network features limited.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'later'),
            child: const Text('Ask later'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Deny'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
    if (ok == 'later') {
      app.permissionsAskedAtMs = DateTime.now().millisecondsSinceEpoch;
      await widget.store.save();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'We will ask again in 7 days. You can change this anytime in Permissions, in the menu beside the app in your library.',
            ),
          ),
        );
      }
      return;
    }
    if (ok == true) {
      app.permissionsAskedAtMs = 0;
      app.approvedPermissions = {
        ...app.approvedPermissions,
        ...missingPerms,
      }.toList();
      app.approvedHosts = {...app.approvedHosts, ...missingHosts}.toList();
      app.deniedPermissions = app.deniedPermissions
          .where((p) => !missingPerms.contains(p))
          .toList();
      app.deniedHosts = app.deniedHosts
          .where((h) => !missingHosts.contains(h))
          .toList();
      await widget.store.save();
      // Rebuild served HTML so CSP connect-src reflects approvals, then
      // reload: the running page still carries the pre-approval CSP
      // (approved image hosts stay blocked until a reload).
      final code = await widget.store.codeFile(app).readAsString();
      // Mirror _prepare's cleaning so rebuilds cannot resurrect
      // preamble/trailing prose.
      final clean = (app.format == 'html' || app.format == 'hybrid')
          ? sanitizeHtmlDocument(stripExportBlock(code))
          : stripExportBlock(code);
      _servedHtml = _buildServed(clean);
      if (mounted) setState(() {});
      _controller?.reload();
    } else if (ok == false) {
      app.deniedPermissions = {
        ...app.deniedPermissions,
        ...missingPerms,
      }.toList();
      app.deniedHosts = {...app.deniedHosts, ...missingHosts}.toList();
      await widget.store.save();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Denied. You can allow these later in the library ⋮ menu.',
            ),
          ),
        );
      }
    }
  }

  /// scheme://host/path only: query strings can carry tokens and must
  /// never reach the exportable console log.
  static String _urlForLog(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return '(unparseable url)';
    return '${u.scheme}://${u.host}${u.path}';
  }

  int _pendingLogErrors = 0;
  DateTime _lastLogFlush = DateTime.fromMillisecondsSinceEpoch(0);
  bool _logFlushScheduled = false;

  /// Log lines are appended immediately but UI rebuilds coalesce to at
  /// most 10/second: a chatty app must not rebuild the
  /// whole scaffold per line.
  void _log(String line) {
    // App-supplied lines must not forge host entries: flatten newlines.
    line = line.replaceAll(_newlineRe, ' ');
    final stamp = DateTime.now();
    final hh = stamp.hour.toString().padLeft(2, '0');
    final mm = stamp.minute.toString().padLeft(2, '0');
    final ss = stamp.second.toString().padLeft(2, '0');
    _console.add('[$hh:$mm:$ss] $line');
    if (_console.length > 500) {
      _console.removeAt(0);
      _consoleTruncated = true; // disclosed in copy-for-AI
    }
    if (!_consoleOpen && _isErrorLine(line)) _pendingLogErrors++;
    if (!mounted) return;
    final now = DateTime.now();
    if (now.difference(_lastLogFlush).inMilliseconds >= 100) {
      _flushLogUi(now);
    } else if (!_logFlushScheduled) {
      _logFlushScheduled = true;
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 100), () {
          _logFlushScheduled = false;
          _flushLogUi(DateTime.now());
        }),
      );
    }
  }

  void _flushLogUi(DateTime now) {
    if (!mounted) return;
    _lastLogFlush = now;
    final atBottom =
        !_consoleScroll.hasClients ||
        _consoleScroll.position.pixels >=
            _consoleScroll.position.maxScrollExtent - 120;
    if (_pendingLogErrors > 0) {
      _unreadErrors.value += _pendingLogErrors;
      _pendingLogErrors = 0;
    }
    _consoleRev.value++;
    if (_consoleOpen && atBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_consoleScroll.hasClients) {
          _consoleScroll.jumpTo(_consoleScroll.position.maxScrollExtent);
        }
      });
    }
  }

  Future<T> _serialized<T>(Future<T> Function() fn) {
    // Counted synchronously at enqueue: quiesceApp drains this count,
    // and the job re-checks quiesce/disposed at EXECUTION time (not
    // just at handler entry) so work accepted before quiesce but run
    // after it cannot write past the upgrade snapshot.
    widget.store.bridgeEnter(app.uuid);
    final completer = Completer<T>();
    _lock = _lock.then((_) async {
      try {
        if (_disposed || widget.store.isQuiesced(app.uuid)) {
          completer.complete(
            {'error': 'App is updating or closed; reopen it in a moment'} as T,
          );
        } else {
          completer.complete(await fn());
        }
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      } finally {
        widget.store.bridgeExit(app.uuid);
      }
    });
    return completer.future;
  }

  /// Shared executor for db.query / py.db.query: the two
  /// former copies differed only in executor, log tag and prefix.
  Future<dynamic> _execBridgeQuery(
    dynamic exec,
    String sql,
    List<dynamic> params,
    String tag,
  ) async {
    final first = stripSqlComments(
      sql,
    ).trim().split(RegExp(r'\s+')).first.toUpperCase();
    try {
      if (first == 'SELECT' || first == 'WITH') {
        final capped = capReadStatementForParams(sql, params);
        var rows = await exec.rawQuery(capped.sql, capped.params);
        if (rows.length > kMaxBridgeRows) {
          rows = rows.sublist(0, kMaxBridgeRows);
          _log('$tag SELECT -> truncated at $kMaxBridgeRows row(s)');
        } else {
          _log('$tag SELECT -> ${rows.length} row(s)');
        }
        return rows
            .map((r) => r.map((k, v) => MapEntry(k, _jsonSafe(v))))
            .toList();
      }
      final affected = await exec.rawUpdate(sql, params);
      _log('$tag $first -> $affected row(s) affected');
      return {'affected': affected};
    } catch (e) {
      _log('$tag error: ${logSafeLine(e)}');
      return {'error': e.toString()};
    }
  }

  /// Total-size guard for bridge params: the 1 MB SQL-text
  /// cap never bounded bound values, so a single 200 MB blob param
  /// (or 1000 large executemany sets) could OOM the host.
  bool _argsTooLarge(List<dynamic> params) {
    var total = 0;
    void walk(dynamic v) {
      if (total > kMaxKvValueChars) return;
      if (v is Uint8List) {
        total += v.length;
      } else if (v is List) {
        for (final e in v) {
          walk(e);
        }
      } else if (v is Map) {
        v.forEach((k, val) {
          walk(k);
          walk(val);
        });
      } else if (v is String) {
        total += v.length;
      } else {
        total += 16;
      }
    }

    for (final p in params) {
      walk(p);
    }
    return total > kMaxKvValueChars;
  }

  dynamic _jsonSafe(dynamic v) {
    if (v is Uint8List) return {'__blob_b64': base64Encode(v)};
    return v;
  }

  Future<dynamic> _handleBridge(Map<String, dynamic> payload) async {
    if (_disposed) return {'error': 'app closed'};
    if (payload['token'] != _token) return {'error': 'invalid bridge token'};
    // Upgrade/rollback in flight from the library screen: refuse bridge
    // work so the snapshot/dry-run sees a quiesced database (D60).
    if (widget.store.isQuiesced(app.uuid)) {
      return {'error': 'App is updating; close it and reopen in a moment'};
    }
    final method = payload['method']?.toString() ?? '';
    final args = (payload['args'] as Map?)?.cast<String, dynamic>() ?? {};
    // Python-runtime bridge methods are for Python/hybrid apps only:
    // plain HTML app JS must not reach net.post/transactions/source.
    if (method.startsWith('py.') && app.format == 'html') {
      return {'error': 'python bridge not available in HTML apps'};
    }
    switch (method) {
      case 'log':
        final level = args['level']?.toString() ?? 'info';
        if (level == 'interactive') {
          if (!_interactiveLogged) {
            _interactiveLogged = true;
            debugPrint(
              'monofile interactive ms=${_cold.elapsedMilliseconds} app=${app.format}',
            );
          }
          return {'ok': true};
        }
        if (level == 'ping') {
          _lastPing = DateTime.now();
        } else {
          _log('$level: ${args['message']}');
        }
        return {'ok': true};
      case 'db.query':
        return _serialized(() => _dbQuery(args));
      case 'kv.get':
      case 'kv.set':
      case 'kv.delete':
        return _serialized(() async {
          final db = await widget.store.dbFor(app);
          await widget.store.ensureKvTable(db);
          return _kvExec(db, method, args);
        });
      case 'py.getSource':
        final codeText = await widget.store.codeFile(app).readAsString();
        return {
          'code': stripExportBlock(codeText),
          'usage':
              _manifest?.usageText ?? parseManifest(codeText)?.usageText ?? '',
        };
      case 'py.copyText':
        // Host clipboard for CLI output: gesture-initiated
        // from the page's Copy output button; 1M chars cap like kv.
        final copyText = args['text']?.toString() ?? '';
        if (copyText.length > 1000000) {
          return {'error': 'text too large to copy'};
        }
        await Clipboard.setData(ClipboardData(text: copyText));
        return {'ok': true};
      case 'py.db.query':
        // Non-transaction relay calls serialize with JS db.query
        //; in-transaction calls run inside the open txn.
        return _pyTxn != null
            ? _pyQuery(args)
            : _serialized(() => _dbQuery(args));
      case 'py.db.executemany':
        return _pyTxn != null
            ? _pyExecutemany(args)
            : _serialized(() => _pyExecutemany(args));
      case 'py.db.begin':
        return _pyBegin();
      case 'py.db.commit':
        return _pyCommit();
      case 'py.db.rollback':
        return _pyRollback();
      case 'py.kv.get':
      case 'py.kv.set':
      case 'py.kv.delete':
        final m = method.substring(3);
        final txn = _pyTxn;
        if (txn != null) {
          // Inside a Python transaction kv must ride the same
          // transaction; the non-transactional path deadlocks behind
          // the open sqflite transaction.
          final stale = await _pyTxnStaleRollback();
          if (stale != null) return stale;
          widget.store.bridgeEnter(app.uuid);
          try {
            return await _kvExec(txn, m, args);
          } finally {
            widget.store.bridgeExit(app.uuid);
          }
        }
        return _handleBridge({'token': _token, 'method': m, 'args': args});
      case 'py.net.post':
        return _netPost(args);
      case 'py.net.sleep':
        final secs = ((args['seconds'] as num?)?.toDouble() ?? 0).clamp(0, 120);
        await Future<void>.delayed(
          Duration(milliseconds: (secs * 1000).round()),
        );
        return {'ok': true};
      case 'py.notify':
        return _notify(args);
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

  /// KV operations on any executor (Database or an active Python
  /// transaction) so py.kv inside monofile.transaction() commits and
  /// rolls back with the surrounding transaction.
  Future<dynamic> _kvExec(
    dynamic exec,
    String method,
    Map<String, dynamic> args,
  ) async {
    switch (method) {
      case 'kv.get':
        final rows = await exec.rawQuery(
          'SELECT v FROM _monofile_kv WHERE k = ?',
          [args['key']?.toString()],
        );
        if (rows.isEmpty) return null;
        try {
          return jsonDecode(rows.first['v']?.toString() ?? 'null');
        } catch (_) {
          return rows.first['v'];
        }
      case 'kv.set':
        final key = args['key']?.toString();
        // A null/oversized key previously inserted a NULL-primary-key
        // row that kv.get could never match (WHERE k = NULL): the
        // Python helper passed None through.
        if (key == null || key.isEmpty || key.length > 1024) {
          return {'error': 'invalid kv key'};
        }
        final encoded = jsonEncode(args['value']);
        if (encoded.length > kMaxKvValueChars) {
          _log('kv.set rejected (value over 1 MB cap)');
          return {'error': 'kv value too large (1 MB cap)'};
        }
        await exec.insert('_monofile_kv', {
          'k': key,
          'v': encoded,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return {'ok': true};
      case 'kv.delete':
        await exec.delete(
          '_monofile_kv',
          where: 'k = ?',
          whereArgs: [args['key']?.toString()],
        );
        return {'ok': true};
      default:
        return {'error': 'unknown kv method: $method'};
    }
  }

  /// A Python-held transaction older than 120s is rolled back so a
  /// wedged worker cannot block the database forever.
  Future<dynamic> _pyTxnStaleRollback() async {
    final since = _pyTxnSince;
    if (_pyTxn == null || since == null) return null;
    if (DateTime.now().difference(since).inSeconds < 120) return null;
    await _pyRollback();
    _log('py db transaction timed out and was rolled back');
    return {'error': 'transaction timed out after 120s and was rolled back'};
  }

  Future<dynamic> _dbQuery(Map<String, dynamic> args) async {
    final sql = (args['sql'] ?? '').toString();
    final params = ((args['params'] as List?) ?? []).cast<dynamic>();
    if (!statementAllowed(sql)) {
      _log('db.query rejected (statement not allowed)');
      return {'error': 'Statement type not allowed through the bridge'};
    }
    if (_argsTooLarge(params)) {
      _log('db.query rejected (parameters over 1 MB cap)');
      return {'error': 'bridge parameters too large (1 MB cap)'};
    }
    final db = await widget.store.dbFor(app);
    await widget.store.ensureKvTable(db);
    return _execBridgeQuery(db, sql, params, 'db.query');
  }

  // --- Python relay session (D55): worker -> page shim -> here. ---
  Future<dynamic> _pyQuery(Map<String, dynamic> args) async {
    final txn = _pyTxn;
    if (txn == null) return _dbQuery(args);
    final stale = await _pyTxnStaleRollback();
    if (stale != null) return stale;
    final sql = (args['sql'] ?? '').toString();
    final params = ((args['params'] as List?) ?? []).cast<dynamic>();
    if (!statementAllowed(sql)) {
      _log('py db.query rejected (statement not allowed)');
      return {'error': 'Statement type not allowed through the bridge'};
    }
    if (_argsTooLarge(params)) {
      _log('py db.query rejected (parameters over 1 MB cap)');
      return {'error': 'bridge parameters too large (1 MB cap)'};
    }
    widget.store.bridgeEnter(app.uuid);
    try {
      return await _execBridgeQuery(txn, sql, params, 'py db.query');
    } finally {
      widget.store.bridgeExit(app.uuid);
    }
  }

  Future<dynamic> _pyExecutemany(Map<String, dynamic> args) async {
    final sql = (args['sql'] ?? '').toString();
    final sets = ((args['paramsList'] as List?) ?? []).cast<dynamic>();
    if (sets.length > 1000) return {'error': 'executemany capped at 1000 rows'};
    if (!statementAllowed(sql)) {
      _log(
        'py executemany rejected (statement not allowed), sets=${sets.length}',
      );
      return {'error': 'Statement type not allowed through the bridge'};
    }
    if (_argsTooLarge(sets)) {
      _log('py executemany rejected (parameters over 1 MB cap)');
      return {'error': 'bridge parameters too large (1 MB cap)'};
    }
    // The stale-transaction rollback was missing on this path: a
    // Python loop could executemany-write inside a >120s transaction
    // forever.
    if (_pyTxn != null) {
      final stale = await _pyTxnStaleRollback();
      if (stale != null) return stale;
    }
    // One native batch instead of up to 1000 sequential round-trips
    Future<int> run(dynamic exec) async {
      final batch = exec.batch();
      for (final p in sets) {
        batch.rawUpdate(sql, (p as List).cast<dynamic>());
      }
      final results = await batch.commit();
      var total = 0;
      for (final r in results) {
        if (r is int) total += r;
      }
      return total;
    }

    final inTxn = _pyTxn != null;
    if (inTxn) widget.store.bridgeEnter(app.uuid);
    try {
      final txn = _pyTxn;
      final int total;
      if (txn != null) {
        total = await run(txn);
      } else {
        final db = await widget.store.dbFor(app);
        total = await db.transaction((t) async => run(t));
      }
      _log('py db.executemany -> $total row(s) affected');
      return {'affected': total};
    } catch (e) {
      _log('py db.executemany error: ${logSafeLine(e)}');
      return {'error': e.toString()};
    } finally {
      if (inTxn) widget.store.bridgeExit(app.uuid);
    }
  }

  Future<dynamic> _pyBegin() async {
    if (_pyTxnCompleter != null) return {'error': 'transaction already active'};
    // Assign the completer synchronously BEFORE any await, so a second
    // concurrent begin cannot slip past the check above.
    final completer = Completer<void>();
    _pyTxnCompleter = completer;
    _pyTxnError = null;
    _pyTxnSince = null;
    final started = Completer<void>();
    try {
      final db = await widget.store.dbFor(app);
      await widget.store.ensureKvTable(db);
      _pyTxnFuture = db.transaction((txn) async {
        _pyTxn = txn;
        _pyTxnSince = DateTime.now();
        if (!started.isCompleted) started.complete();
        try {
          await completer.future;
        } catch (_) {
          throw StateError('rollback');
        }
      });
      // Retain the failure for commit and rollback:
      // a failed commit must surface to Python, never a false ok.
      _pyTxnFuture = _pyTxnFuture!.then(
        (_) {},
        onError: (Object e) {
          _pyTxnError = e;
        },
      );
      await started.future.timeout(const Duration(seconds: 10));
    } catch (e) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('begin failed'));
      }
      _pyTxn = null;
      _pyTxnCompleter = null;
      _pyTxnFuture = null;
      _log('py db.begin error: ${logSafeLine(e)}');
      return {'error': 'could not begin transaction'};
    }
    _log('py db.begin');
    return {'ok': true};
  }

  Future<dynamic> _pyCommit() async {
    final completer = _pyTxnCompleter;
    if (completer == null) return {'error': 'no active transaction'};
    completer.complete();
    await _pyTxnFuture;
    final err = _pyTxnError;
    _pyTxn = null;
    _pyTxnCompleter = null;
    _pyTxnFuture = null;
    _pyTxnError = null;
    _pyTxnSince = null;
    if (err != null) {
      _log('py db.commit error: ${logSafeLine(err)}');
      return {'error': 'transaction commit failed'};
    }
    _log('py db.commit');
    return {'ok': true};
  }

  Future<dynamic> _pyRollback() async {
    final completer = _pyTxnCompleter;
    if (completer == null) return {'error': 'no active transaction'};
    completer.completeError(StateError('rollback'));
    await _pyTxnFuture;
    _pyTxn = null;
    _pyTxnCompleter = null;
    _pyTxnFuture = null;
    _pyTxnError = null;
    _pyTxnSince = null;
    _log('py db.rollback');
    return {'ok': true};
  }

  /// Host-side HTTP for Python (`monofile.net.post`): only hosts the user
  /// approved in the manifest nutrition label may be contacted (D29/D57).
  /// Hardened: HTTPS only, redirects are followed manually (max 3)
  /// with scheme + approved-host + resolved-IP re-validation on every
  /// hop, and the whole body read runs against one deadline.
  // Full range table lives in isPrivateAddress in domain/hosts.dart.
  bool _isPrivateAddress(InternetAddress a) => isPrivateAddress(a);

  Future<bool> _hostAllowedForNet(Uri uri) async {
    if (uri.scheme != 'https') return false;
    if (uri.port != 443) return false; // approved-host grants https:443
    if (!hostAllowed(uri.host, app.approvedHosts)) return false;
    try {
      final addrs = await InternetAddress.lookup(uri.host);
      if (addrs.isEmpty) return false;
      for (final a in addrs) {
        if (a.isLoopback || a.isLinkLocal || _isPrivateAddress(a)) {
          return false;
        }
      }
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<dynamic> _netPost(Map<String, dynamic> args) async {
    var uri = Uri.tryParse((args['url'] ?? '').toString());
    if (uri == null || uri.scheme != 'https') {
      return {'error': 'bad url (https required)'};
    }
    if (!hostAllowed(uri.host, app.approvedHosts)) {
      _log('network blocked: ${uri.host}');
      return {'error': 'host not approved: ${uri.host}'};
    }
    if (!await _hostAllowedForNet(uri)) {
      _log('network blocked (unapproved or non-public host): ${uri.host}');
      return {'error': 'host not approved or not public: ${uri.host}'};
    }
    var method = ((args['method'] ?? 'POST') as String).toUpperCase();
    final body = (args['body'] ?? '').toString();
    if (body.length > 2 * 1024 * 1024) {
      return {'error': 'request body too large (2 MB cap)'};
    }
    final headersIn = <String, dynamic>{
      ...((args['headers'] as Map?)?.cast<String, dynamic>() ?? {}),
    };
    final timeoutSecs = ((args['timeout'] as num?)?.toInt() ?? 30).clamp(
      1,
      120,
    );
    // DNS-pinned client: see pinnedHttpClient in hosts.dart.
    final client = pinnedHttpClient();
    var currentUri = uri;
    final deadline = DateTime.now().add(Duration(seconds: timeoutSecs));
    try {
      for (var hop = 0; hop <= 3; hop++) {
        final req = await client.openUrl(method, currentUri);
        req.followRedirects = false;
        headersIn.forEach((k, v) => req.headers.set(k, v.toString()));
        if (body.isNotEmpty && (method == 'POST' || method == 'PUT')) {
          req.write(body);
        }
        final resp = await req.close().timeout(
          Duration(
            milliseconds: deadline
                .difference(DateTime.now())
                .inMilliseconds
                .clamp(1, 120000),
          ),
        );
        if (resp.statusCode >= 300 && resp.statusCode < 400) {
          final loc = resp.headers.value('location');
          await resp.drain<void>().catchError((_) {});
          if (loc == null || hop == 3) {
            return {'error': 'redirect rejected (max hops or no location)'};
          }
          final next = currentUri.resolve(loc);
          if (!await _hostAllowedForNet(next)) {
            _log('network blocked redirect: ${next.host}');
            return {'error': 'redirect to unapproved host: ${next.host}'};
          }
          // Never forward credentials across hosts on redirect.
          if (next.host != currentUri.host) {
            headersIn.removeWhere((k, _) => k.toLowerCase() == 'authorization');
          }
          currentUri = next;
          if (resp.statusCode != 307 && resp.statusCode != 308) {
            method = 'GET';
          }
          continue;
        }
        final bytes = <int>[];
        var truncated = false;
        await for (final chunk in resp) {
          if (DateTime.now().isAfter(deadline)) {
            return {'error': 'response timeout'};
          }
          bytes.addAll(chunk);
          if (bytes.length > 2 * 1024 * 1024) {
            truncated = true;
            break;
          }
        }
        final headers = <String, String>{};
        resp.headers.forEach(
          (k, vs) => headers[k.toLowerCase()] = vs.join(','),
        );
        _log('net $method ${currentUri.host} -> ${resp.statusCode}');
        return {
          'status': resp.statusCode,
          'headers': headers,
          'text': utf8.decode(bytes, allowMalformed: true),
          if (truncated) 'truncated': true,
        };
      }
      return {'error': 'redirect rejected (max hops)'};
    } catch (e) {
      _log('net error: ${logSafeLine(e)}');
      return {'error': e.toString()};
    } finally {
      client.close(force: true);
    }
  }

  Future<dynamic> _notify(Map<String, dynamic> args) async {
    if (!app.approvedPermissions.contains('notifications')) {
      return {'error': 'notifications permission not granted'};
    }
    var granted = false;
    try {
      granted =
          await const MethodChannel(
            'com.jjjardev.monofile/intake',
          ).invokeMethod<bool>('requestNotifications') ??
          false;
    } catch (_) {}
    final title = (args['title'] ?? 'Monofile').toString();
    final body = (args['body'] ?? '').toString();
    // Bridge resource caps: an installed app must not be able
    // to spam notifications or post unbounded text.
    if (title.length > 500 || body.length > 5000) {
      return {'error': 'notification title/body too long'};
    }
    final now = DateTime.now();
    if (_lastNotifyAt != null &&
        now.difference(_lastNotifyAt!).inMilliseconds < 1000) {
      return {'error': 'notification rate limit (1 per second)'};
    }
    _lastNotifyAt = now;
    if (!granted) {
      // OS permission denied/not yet granted: do not post.
      _log('notify blocked: OS notification permission not granted');
      return {
        'ok': false,
        'permission': false,
        'error': 'OS notification permission not granted',
      };
    }
    // Title/body are app content; logs record lengths only.
    _log('notify: title ${title.length} chars, body ${body.length} chars');
    var posted = false;
    try {
      posted =
          await const MethodChannel(
            'com.jjjardev.monofile/intake',
          ).invokeMethod<bool>('notify', {
            'title': title,
            'body': body,
            'uuid': app.uuid,
            'appName': app.name,
          }) ??
          false;
    } catch (_) {}
    _log('notify posted=$posted permission=$granted');
    if (!posted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(body.isEmpty ? title : '$title\n$body')),
      );
    }
    return {'ok': posted, 'permission': granted};
  }

  Future<dynamic> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final f = files.isEmpty ? null : files.single;
    if (f == null) return null;
    // Cap counted DURING the read: metadata pre-check when a
    // path is known, then a streamed read that aborts past the cap
    // instead of materializing an oversized file first.
    if (f.path != null) {
      final knownSize = await File(f.path!).length();
      if (knownSize > kMaxPickedFileBytes) {
        return {'error': 'file too large (10 MB cap)'};
      }
      final out = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in File(f.path!).openRead()) {
        total += chunk.length;
        if (total > kMaxPickedFileBytes) {
          return {'error': 'file too large (10 MB cap)'};
        }
        out.add(chunk);
      }
      return {'name': f.name, 'bytesB64': base64Encode(out.takeBytes())};
    }
    final Uint8List bytes = await f.readAsBytes();
    if (bytes.length > kMaxPickedFileBytes) {
      return {'error': 'file too large (10 MB cap)'};
    }
    return {'name': f.name, 'bytesB64': base64Encode(bytes)};
  }

  Future<dynamic> _exportText(Map<String, dynamic> args) async {
    // App-supplied filename is untrusted: reduce to a flat basename.
    final filename = safeFileName(
      (args['filename'] ?? 'export.txt').toString(),
    );
    final text = (args['text'] ?? '').toString();
    if (text.length > kMaxExportTextChars) {
      _log('exportText rejected (over 10 MB cap)');
      return {'error': 'export too large (10 MB cap)'};
    }
    final dir = Directory('${widget.store.root.path}/exports');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$filename');
    await file.writeAsString(text);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'Export from ${app.name}'),
    );
    return {'ok': true};
  }

  void _startWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (_disposed || _killDialogOpen || !mounted) return;
      // Armed from WebView creation: a script blocking
      // parse/load never reaches onLoadStop, so gating on _loaded
      // meant the 10s kill prompt never fired for exactly the apps
      // that need it. While merely loading, suppress the prompt
      // until the load itself exceeds the no-ping window.
      if (!_loaded) {
        final started = _loadStartedAt;
        if (started == null ||
            DateTime.now().difference(started).inSeconds < 10) {
          return;
        }
      }
      if (DateTime.now().difference(_lastPing).inSeconds >= 10) {
        _killDialogOpen = true;
        final kill = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('App is not responding'),
            content: Text(
              '${app.name} has not responded for 10 seconds. Killing it will not lose saved database rows.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Keep waiting'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Kill app'),
              ),
            ],
          ),
        );
        _killDialogOpen = false;
        _lastPing = DateTime.now();
        if (kill == true && mounted) Navigator.pop(context);
      }
    });
  }

  bool _fsChromeVisible = true;
  Timer? _fsHideTimer;

  /// Fullscreen chrome auto-hides after 3s idle and reappears on tap
  /// Permanent pills hide app content, so this runs only in fullscreen.
  void _fsPoke() {
    if (!_fullscreen) return;
    setState(() => _fsChromeVisible = true);
    _fsHideTimer?.cancel();
    // never auto-hide controls from accessibility users: a
    // touch-only reveal is unreachable via TalkBack/switch/keyboard.
    if (MediaQuery.maybeOf(context)?.accessibleNavigation ?? false) return;
    _fsHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _fsChromeVisible = false);
    });
  }

  Future<void> _setFullscreen(bool value) async {
    setState(() => _fullscreen = value);
    if (value) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _fsPoke();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Full screen. Tap the screen for controls; Back exits.',
            ),
          ),
        );
      }
    } else {
      _fsHideTimer?.cancel();
      _fsChromeVisible = true;
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _copyForAi({
    required bool full,
    BuildContext? dialogContext,
    String? logOverride,
  }) async {
    _log('copy-for-AI tapped full=$full');
    // Optional user message collected first, so every copied prompt ends
    // with the user's own description slot filled in (standard format).
    final msgController = TextEditingController();
    final userMessage = await showDialog<String>(
      context: dialogContext ?? context,
      builder: (ctx) => AlertDialog(
        title: Text(
          full
              ? 'New AI chat: file + prompt + log'
              : 'Same AI chat: prompt + log',
        ),
        // Scrollable at large text scales: the former fixed
        // 170dp box overflowed at 2x font scale.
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
                    'Optional: describe what you were doing when this happened, and what you want fixed. It goes at the end of the copied prompt.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 120,
                    child: TextField(
                      controller: msgController,
                      maxLines: null,
                      expands: true,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'What happened (optional)',
                        hintText: 'e.g. It crashes when I tap Add…',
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
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, msgController.text),
            child: const Text('Copy for AI'),
          ),
        ],
      ),
    );
    msgController.dispose();
    _log(
      'copy-for-AI dialog result: ${userMessage == null ? 'cancelled' : 'message=${userMessage.length} chars'}',
    );
    if (userMessage == null || !mounted) return;
    // "Full log" is the retained buffer (max 500 lines): disclose
    // truncation instead of silently dropping the earliest lines.
    final log = logOverride ?? consoleLogSnapshot(_console, _consoleTruncated);
    final String text;
    if (full) {
      final code = await widget.store.codeFile(app).readAsString();
      final m = _manifest;
      // ONE canonical serialization: the runner path used to
      // hand-build this map while the Builder path fabricated a stub.
      final manifestJson = jsonEncode(
        (m ?? syntheticManifestFor(app)).toJson(),
      );
      final schemaText = await widget.store.sampleSchemaAndRows(app);
      // The user's message fills the Improve slot (single slot, ending
      // the prompt body); the console log follows it, so it comes after
      // the change request.
      text = buildConsoleFullPromptFor(
        code: code,
        manifestJson: manifestJson,
        schemaVersion: app.schemaVersion,
        schemaText: schemaText,
        userMessage: userMessage,
        consoleLog: log,
        runtime: app.format,
      );
    } else {
      // Source version/schema from the parsed manifest when
      // available: metadata can drift from the file.
      text = buildConsolePromptLight(
        appName: app.name,
        version: _manifest?.version ?? app.version,
        schemaVersion: _manifest?.schemaVersion ?? app.schemaVersion,
        consoleLog: log,
        userMessage: userMessage,
      );
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            full
                ? 'Copied: file + prompt + log. Paste it into a fresh AI chat.'
                : 'Copied: prompt + log. Paste it into the AI chat that has this app\'s context.',
          ),
        ),
      );
    }
  }

  Future<void> _fixWithAiHere() async {
    // Frozen at the confirm tap inside the dialog (Int4): the log
    // is captured synchronously in the button handler, so lines
    // logged while the dialog is open are included but nothing
    // after it can extend the payload.
    var frozenLog = '';
    var frozenTruncated = false;
    var frozenCount = 0;
    final msgController = TextEditingController();
    final userMessage = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Fix ${app.name} with AI here'),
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
                    'Monofile sends the app file, the prompt, and the full console log to your provider. Monofile checks the fix file before you update the app.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 120,
                    child: TextField(
                      controller: msgController,
                      maxLines: null,
                      expands: true,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'What happened (optional)',
                        hintText: 'e.g. It crashes when I tap Add...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (_consoleTruncated)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        'Log truncated: only the most recent 500 lines are included; earlier lines were dropped.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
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
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              frozenLog = consoleLogSnapshot(_console, _consoleTruncated);
              frozenTruncated = _consoleTruncated;
              frozenCount = _console.length;
              Navigator.pop(ctx, msgController.text);
            },
            child: const Text('Fix with AI here'),
          ),
        ],
      ),
    );
    msgController.dispose();
    if (userMessage == null || !mounted) return;
    final effectiveMessage = userMessage.trim().isEmpty
        ? 'Fix the failure shown in the console log below. Change nothing else.'
        : userMessage.trim();
    final code = await widget.store.codeFile(app).readAsString();
    final manifestJson = jsonEncode(
      (_manifest ?? syntheticManifestFor(app)).toJson(),
    );
    final schemaText = await widget.store.sampleSchemaAndRows(app);
    final promptText = buildConsoleFullPromptFor(
      code: code,
      manifestJson: manifestJson,
      schemaVersion: app.schemaVersion,
      schemaText: schemaText,
      userMessage: effectiveMessage,
      consoleLog: frozenLog,
      runtime: app.format,
    );
    if (!mounted) return;
    _killDialogOpen = true;
    try {
      await showAgentCreationFlow(
        context,
        widget.store,
        promptTextOverride: promptText,
        expectedFormat: appFormatFromLabel(app.format),
        verifyOverride: (candidate) => verifyAgentImproveCandidate(
          widget.store,
          app: app,
          currentCode: code,
          candidateCode: candidate,
        ),
        installOverride: (candidate) async {
          final nav = Navigator.of(context);
          final messenger = ScaffoldMessenger.of(context);
          nav.popUntil((r) => r.isFirst);
          await Future<void>.delayed(Duration.zero);
          final repaired = await installAgentUpgradeCandidate(
            widget.store,
            app: app,
            code: candidate,
          );
          if (!repaired.applied) {
            throw StateError(
              repaired.problems.isEmpty
                  ? 'Upgrade ${repaired.status.name}'
                  : repaired.problems.join('\n'),
            );
          }
          messenger.showSnackBar(
            SnackBar(content: Text('${app.name} updated. Data preserved.')),
          );
        },
        applyLabel: 'Update app',
        createLabel: 'Create fix',
        targetApp: app,
        previewWarningLine: frozenTruncated
            ? 'Log truncated: only the most recent 500 lines are included; earlier lines were dropped. $frozenCount log lines included'
            : '$frozenCount log lines included',
        onCopyPromptInstead: () async {
          await Clipboard.setData(ClipboardData(text: promptText));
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
      );
    } finally {
      _killDialogOpen = false;
    }
  }

  Future<void> _showConsole() async {
    _consoleOpen = true;
    _unreadErrors.value = 0;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        var errorsOnly = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_consoleScroll.hasClients) {
            _consoleScroll.jumpTo(_consoleScroll.position.maxScrollExtent);
          }
        });
        return StatefulBuilder(
          builder: (ctx, setSheet) => SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.7,
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: AppSpacing.lg),
                    Text(
                      'Console',
                      style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.copy),
                      tooltip: 'Copy all console text',
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: _console.join('\n')),
                        );
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('Console copied.')),
                          );
                        }
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.share),
                      tooltip: 'Export log (row values are never logged)',
                      onPressed: () async {
                        final dir = Directory(
                          '${widget.store.root.path}/exports',
                        );
                        await dir.create(recursive: true);
                        final safeName = app.name.replaceAll(
                          RegExp(r'[^A-Za-z0-9_-]+'),
                          '_',
                        );
                        final f = File('${dir.path}/$safeName-console.log');
                        await f.writeAsString(_console.join('\n'));
                        await SharePlus.instance.share(
                          ShareParams(
                            files: [XFile(f.path)],
                            text: 'Console log from ${app.name}',
                          ),
                        );
                      },
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    2,
                    AppSpacing.lg,
                    0,
                  ),
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        label: const Text('Errors only'),
                        selected: errorsOnly,
                        onSelected: (v) => setSheet(() => errorsOnly = v),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.arrow_downward),
                        label: const Text('Latest'),
                        onPressed: () {
                          if (_consoleScroll.hasClients) {
                            _consoleScroll.jumpTo(
                              _consoleScroll.position.maxScrollExtent,
                            );
                          }
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.clear_all),
                        label: const Text('Clear'),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: ctx,
                            builder: (dctx) => AlertDialog(
                              title: const Text('Clear the console?'),
                              content: const Text(
                                'This deletes the log lines shown for this run. Copy-for-AI afterwards will only include newer lines.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dctx, false),
                                  child: const Text('Keep log'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(dctx, true),
                                  child: const Text('Clear'),
                                ),
                              ],
                            ),
                          );
                          if (confirm != true) return;
                          setState(() => _console.clear());
                          setSheet(() {});
                        },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _consoleRev,
                    builder: (context, value, child) {
                      final lines = errorsOnly
                          ? _console.where(_isErrorLine).toList()
                          : _console;
                      if (lines.isEmpty) {
                        return Center(
                          child: Text(
                            errorsOnly
                                ? 'No errors.'
                                : 'No console output yet.',
                          ),
                        );
                      }
                      return SelectionArea(
                        child: ListView.builder(
                          controller: _consoleScroll,
                          itemCount: lines.length,
                          itemBuilder: (itemCtx, i) {
                            final isErr = _isErrorLine(lines[i]);
                            // errors are identified in TEXT, not
                            // colour alone (TalkBack users get no tint).
                            final shown =
                                isErr &&
                                    !lines[i].toLowerCase().startsWith('error')
                                ? 'Error: ${lines[i]}'
                                : lines[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 3,
                              ),
                              child: SelectableText(
                                shown,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 13,
                                  color: isErr
                                      ? Theme.of(itemCtx).colorScheme.error
                                      : null,
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    6,
                    AppSpacing.lg,
                    0,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      errorsOnly
                          ? 'Copy always includes the FULL log, even with Errors only on.'
                          : 'New AI chat includes the app file. Same AI chat only needs the log - it already has the file.',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.copy_all),
                          label: const Text('New AI chat: file + prompt + log'),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await Future<void>.delayed(
                              const Duration(milliseconds: 300),
                            );
                            if (mounted) {
                              _copyForAi(full: true, logOverride: null);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.copy),
                          label: const Text('Same AI chat: prompt + log'),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await Future<void>.delayed(
                              const Duration(milliseconds: 300),
                            );
                            if (mounted) {
                              _copyForAi(full: false, logOverride: null);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                if (app.format == 'html')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.sm,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        icon: const Icon(Icons.auto_fix_high),
                        label: const Text('Fix with AI here'),
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          await Future<void>.delayed(
                            const Duration(milliseconds: 300),
                          );
                          if (mounted) {
                            unawaited(_fixWithAiHere());
                          }
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    _consoleOpen = false;
  }

  // Per-app unique origin: host IS the app uuid, not a shared constant.
  String get _origin => 'monofile://${app.uuid}';

  bool _isOwnOrigin(Uri uri) =>
      uri.scheme == 'monofile' && uri.host == app.uuid;

  String get _shim =>
      '''
window.monofile = (() => {
  const token = '$_token';
  async function call(method, args) {
    const r = await window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: method, args: args || {}});
    if (r && r.error) throw new Error(r.error);
    return r;
  }
  window.addEventListener('error', function(e) {
    try { var m = String(e.message || 'script error'); if (e.lineno) m += ' (line ' + e.lineno + (e.colno ? ':' + e.colno : '') + ')'; window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'error', message: m}}); } catch (err) {}
  });
  window.addEventListener('unhandledrejection', function(e) {
    try { var r = e.reason; window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'error', message: 'unhandled rejection: ' + String(r && r.message || r)}}); } catch (err) {}
  });
  setInterval(function() {
    try { window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'ping', message: 'ping'}}); } catch (err) {}
  }, 2000);
  try { if (window.requestAnimationFrame) window.requestAnimationFrame(function(){ try { window.flutter_inappwebview.callHandler('MonofileBridge', {token: token, method: 'log', args: {level: 'interactive', message: 'interactive'}}); } catch (err) {} }); } catch (err) {}
  return {
    version: '$kHostVersion',
    _rawCall: call,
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
    _disposed = true; // bridge gate: no post-close callbacks may write
    WidgetsBinding.instance.removeObserver(this);
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _watchdog?.cancel();
    _fsHideTimer?.cancel();
    _progress.dispose();
    _unreadErrors.dispose();
    _consoleRev.dispose();
    _consoleScroll.dispose();
    if (_pyTxnCompleter != null && !_pyTxnCompleter!.isCompleted) {
      _pyTxnCompleter!.completeError(StateError('rollback on close'));
    }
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
                  icon: const Icon(Icons.upgrade),
                  tooltip: 'Improve ${app.name}',
                  onPressed: () => showImproveFlow(
                    context,
                    widget.store,
                    app: app,
                    title: 'Improve',
                    offerDesign: true,
                  ),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: _unreadErrors,
                  builder: (_, unread, _) => Semantics(
                    // Always-live container: flipping liveRegion
                    // in the same frame as the label could swallow the
                    // first error announcement.
                    container: true,
                    liveRegion: true,
                    label: unread > 0
                        ? 'Console, $unread new errors'
                        : 'Console',
                    child: Badge(
                      isLabelVisible: unread > 0,
                      label: ExcludeSemantics(child: Text('$unread')),
                      child: TextButton.icon(
                        icon: const Icon(Icons.terminal),
                        label: const Text('Console'),
                        onPressed: _showConsole,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  ),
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
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (_, v, _) => v > 0 && v < 1
                      ? LinearProgressIndicator(value: v)
                      : const SizedBox(height: 3),
                ),
              ),
            ),
      body: !_prepared
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(
                    semanticsLabel: 'Preparing ${app.name}',
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    label: 'Preparing ${app.name}',
                    child: Text('Preparing ${app.name}…'),
                  ),
                  if (app.format != 'html') ...[
                    const SizedBox(height: AppSpacing.sm),
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxxl,
                      ),
                      child: Text(
                        'Python loads in the background when a Python app opens; the first run may wait a few seconds.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ],
              ),
            )
          // No Semantics wrapper: the WebView exposes its own
          // node tree; wrapping collapsed the app into one TalkBack node.
          : InAppWebView(
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                allowFileAccess: false,
                allowContentAccess: false,
                // Pinned OFF: plugin defaults are true, so
                // DOM/WebSQL storage persisted per-origin in the
                // shared profile, outside bridge DB/export/delete.
                domStorageEnabled: false,
                databaseEnabled: false,
                allowFileAccessFromFileURLs: false,
                allowUniversalAccessFromFileURLs: false,
                // Pinned ON: default-on in the current plugin version,
                // but an upgrade could flip it.
                safeBrowsingEnabled: true,
                javaScriptCanOpenWindowsAutomatically: false,
                supportMultipleWindows: false,
                mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                thirdPartyCookiesEnabled: false,
                cacheEnabled: false,
                useHybridComposition: true,
              ),
              initialUrlRequest: URLRequest(
                url: WebUri.uri(Uri.parse('$_origin/index.html')),
              ),
              initialUserScripts: UnmodifiableListView<UserScript>([
                UserScript(
                  source: _shim,
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  forMainFrameOnly: true,
                ),
              ]),
              onWebViewCreated: (controller) {
                _controller = controller;
                _lastPing = DateTime.now();
                _startWatchdog(); // arm before load: head-blocking scripts
                debugPrint(
                  'monofile webview-created ms=${_cold.elapsedMilliseconds} app=${app.format}',
                );
                controller.addJavaScriptHandler(
                  handlerName: 'MonofileBridge',
                  callback: (args) async {
                    if (args.isEmpty || args.first is! Map) {
                      return {'error': 'bad bridge payload'};
                    }
                    final payload = (args.first as Map).cast<String, dynamic>();
                    return _handleBridge(payload);
                  },
                );
              },
              onProgressChanged: (_, progress) {
                _progress.value = progress / 100;
              },
              onReceivedError: (_, request, error) {
                _log(
                  'load error: ${error.description} (${_urlForLog(request.url.toString())})',
                );
              },
              onReceivedHttpError: (_, request, response) {
                _log(
                  'http error ${response.statusCode}: ${_urlForLog(request.url.toString())}',
                );
              },
              onLoadStart: (_, _) {
                _loaded = false;
                _loadStartedAt = DateTime.now();
                _lastPing = DateTime.now();
                _progress.value = 0;
              },
              onLoadStop: (_, _) async {
                _loaded = true;
                _loadStartedAt = null;
                _progress.value = 1;
                if (!_coldLogged) {
                  _coldLogged = true;
                  debugPrint(
                    'monofile coldstart ms=${_cold.elapsedMilliseconds}',
                  );
                }
                _lastPing = DateTime.now();
                _startWatchdog();
                // Thumbnail capture for the library tile: only when
                // missing, deferred past first paint and downscaled
                if (!_thumbDone && _controller != null && !app.thumbReady) {
                  _thumbDone = true;
                  unawaited(
                    Future<
                      void
                    >.delayed(const Duration(milliseconds: 700), () async {
                      if (!mounted || _controller == null) return;
                      try {
                        final thumbSw = Stopwatch()..start();
                        final shot = await _controller!.takeScreenshot();
                        if (shot == null) return;
                        // never fall back to the full-res
                        // PNG (multi-MB) as the tile thumbnail; a
                        // missing thumb beats a bloated one. Timed
                        // so capture cost is visible in logcat.
                        final small = await _downscaleThumb(shot);
                        debugPrint(
                          'monofile thumb ms=${thumbSw.elapsedMilliseconds} app=${app.format}',
                        );
                        if (small == null) return;
                        await widget.store.thumbFile(app).writeAsBytes(small);
                        app.thumbReady = true;
                      } catch (_) {}
                    }),
                  );
                }
              },
              onConsoleMessage: (_, msg) {
                // This plugin's ConsoleMessage carries no line number;
                // uncaught-error line numbers come via the shim's
                // window error listener (e.lineno) below.
                if (msg.message.isNotEmpty) _log('console: ${msg.message}');
              },
              onRenderProcessGone: (_, _) {
                _log('renderer process died; app data is intact');
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text(
                        'The app view crashed. Your saved data is intact.',
                      ),
                      action: SnackBarAction(
                        label: 'Reload',
                        onPressed: () {
                          _lastPing = DateTime.now();
                          _controller?.reload();
                        },
                      ),
                    ),
                  );
                }
              },
              shouldOverrideUrlLoading: (controller, action) async {
                final url = action.request.url.toString();
                final parsed = Uri.tryParse(url);
                if (parsed != null && _isOwnOrigin(parsed)) {
                  return NavigationActionPolicy.ALLOW;
                }
                _log('navigation blocked: ${_urlForLog(url)}');
                return NavigationActionPolicy.CANCEL;
              },
              shouldInterceptRequest: (controller, request) async {
                // Fail-closed: any exception in this callback
                // must become a 403, never fall through to a real load.
                try {
                  final url = request.url.toString();
                  final uri = Uri.parse(url);
                  // Host-owned Pyodide payload + worker, served same-origin
                  // from bundled assets with CORS so module workers load (D17).
                  final lastSeg = uri.pathSegments.isEmpty
                      ? ''
                      : uri.pathSegments.last;
                  const pyFiles = {
                    'pyodide.mjs',
                    'pyodide.asm.mjs',
                    'pyodide.asm.wasm',
                    'python_stdlib.zip',
                    'pyodide-lock.json',
                  };
                  // Origin gate: the payload is trusted code.
                  // loadPyodide is configured with the appassets host
                  // (python_host indexURL), so that exact prefix is
                  // legitimate; everything else must be our own origin,
                  // and a mismatched Origin header is refused outright.
                  final reqOrigin =
                      request.headers?['Origin'] ?? request.headers?['origin'];
                  // 'null': opaque-origin serialization Chromium sends
                  // for module imports from a custom-scheme worker -
                  // the URL gate below (_isOwnOrigin/isAssetHost) is
                  // the trust check for those; a present-but-foreign
                  // Origin is still refused.
                  // Chromium serializes a custom-scheme origin as
                  // bare 'monofile://' (host stripped; observed on
                  // device): safe to accept here
                  // because the URL gate below binds the request to
                  // THIS app's uuid origin / the asset prefix.
                  final originOk =
                      reqOrigin == null ||
                      reqOrigin == 'null' ||
                      reqOrigin == 'monofile://' ||
                      reqOrigin == _origin ||
                      reqOrigin == 'https://appassets.androidplatform.net';
                  final isAssetHost =
                      uri.scheme == 'https' &&
                      uri.host == 'appassets.androidplatform.net' &&
                      uri.path.startsWith('/assets/pyodide/');
                  if (pyFiles.contains(lastSeg)) {
                    _log(
                      'py gate $lastSeg origin=$reqOrigin own=${_isOwnOrigin(uri)} asset=$isAssetHost ok=$originOk path=${uri.path}',
                    );
                  }
                  if (pyFiles.contains(lastSeg) &&
                      originOk &&
                      (_isOwnOrigin(uri) || isAssetHost) &&
                      uri.pathSegments.contains('pyodide')) {
                    final bytes = await _pyAsset(lastSeg);
                    final mime = lastSeg.endsWith('.wasm')
                        ? 'application/wasm'
                        : lastSeg.endsWith('.mjs')
                        ? 'text/javascript'
                        : lastSeg.endsWith('.zip')
                        ? 'application/zip'
                        : 'application/json';
                    _log(
                      'py asset serve $lastSeg ($mime, ${bytes.length} bytes)',
                    );
                    return WebResourceResponse(
                      contentType: mime,
                      contentEncoding:
                          (mime == 'application/wasm' ||
                              mime == 'application/zip')
                          ? null
                          : 'utf-8',
                      statusCode: 200,
                      reasonPhrase: 'OK',
                      headers: {
                        'Content-Type': mime,
                        'Access-Control-Allow-Origin': reqOrigin ?? _origin,
                        'Cache-Control': 'private, immutable',
                      },
                      data: bytes,
                    );
                  }
                  if (lastSeg == 'py-worker.mjs' &&
                      _isOwnOrigin(uri) &&
                      originOk) {
                    _log('py asset serve py-worker.mjs');
                    return WebResourceResponse(
                      contentType: 'text/javascript',
                      contentEncoding: 'utf-8',
                      statusCode: 200,
                      reasonPhrase: 'OK',
                      headers: {
                        'Content-Type': 'text/javascript',
                        'Access-Control-Allow-Origin': reqOrigin ?? _origin,
                      },
                      data: Uint8List.fromList(utf8.encode(pyWorkerSource)),
                    );
                  }
                  if (_isOwnOrigin(uri)) {
                    if (uri.pathSegments.isNotEmpty &&
                        uri.pathSegments.last == 'index.html') {
                      return WebResourceResponse(
                        contentType: 'text/html',
                        contentEncoding: 'utf-8',
                        statusCode: 200,
                        reasonPhrase: 'OK',
                        headers: {
                          'Content-Type': 'text/html; charset=utf-8',
                          // Header CSP applies even if meta insertion missed
                          // a commented-out <head>.
                          'Content-Security-Policy': app.format == 'html'
                              ? _csp()
                              : _pyCsp(),
                        },
                        data: Uint8List.fromList(utf8.encode(_servedHtml)),
                      );
                    }
                    return WebResourceResponse(
                      contentType: 'text/plain',
                      statusCode: 404,
                      reasonPhrase: 'Not Found',
                      headers: const {'Content-Type': 'text/plain'},
                      data: Uint8List(0),
                    );
                  }
                  if (uri.scheme == 'data' || uri.scheme == 'blob') return null;
                  final host = uri.host;
                  if (hostAllowed(host, app.approvedHosts) &&
                      uri.port == 443 &&
                      (uri.scheme == 'https' || uri.scheme == 'wss')) {
                    return null;
                  }
                  _log('network blocked: $host');
                  return WebResourceResponse(
                    contentType: 'text/plain',
                    statusCode: 403,
                    reasonPhrase: 'Forbidden',
                    headers: const {'Content-Type': 'text/plain'},
                    data: Uint8List(0),
                  );
                } catch (_) {
                  return WebResourceResponse(
                    contentType: 'text/plain',
                    statusCode: 403,
                    reasonPhrase: 'Forbidden',
                    headers: const {'Content-Type': 'text/plain'},
                    data: Uint8List(0),
                  );
                }
              },
            ),
    );
    // Back: exit fullscreen first, then walk the WebView's own history,
    // and only leave the app when there is nowhere to go back to
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_fullscreen) {
          _setFullscreen(false);
          return;
        }
        final navigator = Navigator.of(context);
        final c = _controller;
        if (c != null && await c.canGoBack()) {
          await c.goBack();
          return;
        }
        if (mounted) navigator.pop();
      },
      child: _fullscreen
          ? Stack(
              children: [
                Semantics(
                  button: true,
                  label: 'Show controls',
                  onTap: _fsPoke,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _fsPoke,
                    child: scaffold,
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: SafeArea(
                    child: AnimatedOpacity(
                      opacity: _fsChromeVisible ? 1 : 0,
                      // honour the system "remove animations" setting.
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 250),
                      child: IgnorePointer(
                        ignoring: !_fsChromeVisible,
                        // Hidden pills are deterministically OUT of the
                        // semantics tree, never invisible focus stops.
                        child: ExcludeSemantics(
                          excluding: !_fsChromeVisible,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _floatBtn(
                                Icons.terminal,
                                'Console',
                                _showConsole,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              _floatBtn(
                                Icons.upgrade,
                                'Improve ${app.name}',
                                () => showImproveFlow(
                                  context,
                                  widget.store,
                                  app: app,
                                  title: 'Improve',
                                  offerDesign: true,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              _floatBtn(Icons.refresh, 'Reload', () {
                                _lastPing = DateTime.now();
                                _controller?.reload();
                              }),
                              const SizedBox(width: AppSpacing.sm),
                              _floatBtn(
                                Icons.fullscreen_exit,
                                'Exit full screen',
                                () => _setFullscreen(false),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : scaffold,
    );
  }

  Widget _floatBtn(IconData icon, String tip, VoidCallback onPressed) {
    // Labeled pill: discoverable, >=48dp, themed inverse colors.
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.inverseSurface,
      elevation: 2,
      borderRadius: BorderRadius.circular(24),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          foregroundColor: scheme.onInverseSurface,
        ),
        icon: Icon(icon, color: scheme.onInverseSurface, size: 18),
        label: Text(
          tip,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: scheme.onInverseSurface),
        ),
        onPressed: onPressed,
      ),
    );
  }
}
