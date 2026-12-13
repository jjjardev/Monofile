import 'dart:convert';

enum AppFormat { html, python, hybrid }

AppFormat detectFormat(String content) {
  final lower = content.toLowerCase();
  final hasPythonBlock = lower.contains('type="text/python"') ||
      lower.contains("type='text/python'") ||
      lower.contains('type="text/py"');
  final hasHtml = lower.contains('<!doctype html') ||
      lower.contains('<html') ||
      lower.contains('<head') ||
      lower.contains('<body') ||
      lower.contains('<script') ||
      lower.contains('<div');
  if (hasHtml && hasPythonBlock) return AppFormat.hybrid;
  if (hasHtml) return AppFormat.html;
  return AppFormat.python;
}

/// Strips non-markup preamble (e.g. an AI's CHECK lines pasted before the
/// file) and trailing prose after the closing html tag, both of which would otherwise
/// be rendered as page text. A leading valid construct (comment header,
/// doctype, or html element) is preserved.
String sanitizeHtmlDocument(String content) {
  var out = content;
  final lower = out.toLowerCase();
  var firstMarkup = -1;
  for (final marker in ['<!--', '<!doctype', '<html']) {
    final i = lower.indexOf(marker);
    if (i >= 0 && (firstMarkup < 0 || i < firstMarkup)) firstMarkup = i;
  }
  if (firstMarkup > 0) {
    final before = out.substring(0, firstMarkup);
    if (!before.contains('<')) out = out.substring(firstMarkup);
  }
  final close = out.toLowerCase().lastIndexOf('</html>');
  if (close >= 0) {
    final end = close + '</html>'.length;
    if (end < out.length) out = '${out.substring(0, end)}\n';
  }
  return out;
}

/// Strips non-Python preamble lines (e.g. an AI's CHECK prose pasted
/// before the file) up to the first plausible Python line.
String sanitizePythonDocument(String content) {
  final lines = content.split('\n');
  // Find the first plausibly-code line. Anchors (imports/defs/shebang)
  // win; assignment/call/keyword lines at column 0 also count, so a
  // file that starts with statements is never silently truncated
  // (strip, don't discard real code).
  final anchor =
      RegExp(r'^(#|import\s|from\s+\S+\s+import\b|def\s|class\s|@)');
  final codeLike = RegExp(
      r'^(if|elif|else|for|while|return|print|with|try|except|finally|raise|pass|break|continue|global|lambda|yield|await|async)\b.*$');
  var start = lines.length;
  int? pendingComment;
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final t = raw.trimLeft();
    if (t.isEmpty) continue;
    if (t.startsWith('#')) {
      pendingComment ??= i;
      continue;
    }
    final indent0 = !raw.startsWith(' ') && !raw.startsWith('\t');
    if (anchor.hasMatch(t) ||
        t.startsWith('"""') ||
        t.startsWith("'''") ||
        (indent0 &&
            (t.contains('=') || t.contains('(') || codeLike.hasMatch(t)))) {
      start = pendingComment ?? i;
      break;
    }
  }
  if (start == lines.length) start = 0;
  var body = lines.sublist(start);
  // Cut a trailing markdown fence (```) and anything after it.
  final fenceIdx = body.indexWhere((l) => l.trimLeft().startsWith('```'));
  if (fenceIdx >= 0) body = body.sublist(0, fenceIdx);
  return body.join('\n');
}

final _pythonBlockRe = RegExp(
    r'''<script[^>]*type=["']text/python["'][^>]*>(.*?)</script>''',
    caseSensitive: false,
    dotAll: true);

/// Extracts Python blocks from a hybrid document and returns the HTML
/// with those script elements removed (D24).
({String html, List<String> blocks}) extractPythonBlocks(String html) {
  final blocks = <String>[];
  final stripped = html.replaceAllMapped(_pythonBlockRe, (m) {
    blocks.add(m.group(1) ?? '');
    return '';
  });
  return (html: stripped, blocks: blocks);
}

class Migration {
  final int to;
  final String sql;
  const Migration(this.to, this.sql);
  factory Migration.fromJson(Map<String, dynamic> j) =>
      Migration((j['to'] as num).toInt(), j['sql'] as String);
}

class Manifest {
  final String? id;
  final String name;
  final String version;
  final String minHost;
  final List<String> runtime;
  final List<String> permissions;
  final List<String> networkAllowlist;
  final int schemaVersion;
  final List<Migration> migrations;
  const Manifest({
    this.id,
    required this.name,
    this.version = '1.0',
    this.minHost = '1.0',
    this.runtime = const [],
    this.permissions = const [],
    this.networkAllowlist = const [],
    this.schemaVersion = 0,
    this.migrations = const [],
  });
}

Manifest manifestFromMap(Map<String, dynamic> j) {
  final network = j['network'];
  final schema = (j['schema'] as Map?)?.cast<String, dynamic>();
  return Manifest(
    id: j['id'] as String?,
    name: (j['name'] ?? 'Untitled app') as String,
    version: (j['version'] ?? '1.0').toString(),
    minHost: (j['minHost'] ?? '1.0').toString(),
    runtime: ((j['runtime'] as List?) ?? []).map((e) => e.toString()).toList(),
    permissions:
        ((j['permissions'] as List?) ?? []).map((e) => e.toString()).toList(),
    networkAllowlist: network is Map
        ? (((network['allowlist'] as List?) ?? [])
            .map((e) => e.toString().toLowerCase())
            .toList())
        : <String>[],
    schemaVersion: ((schema?['version'] as num?)?.toInt() ?? 0),
    migrations: (((schema?['migrations'] as List?) ?? [])
        .map((e) => Migration.fromJson((e as Map).cast<String, dynamic>()))
        .toList()),
  );
}

Manifest? parseManifest(String content) {
  final patterns = [
    RegExp(
        r'''<script[^>]*id=["']monofile-manifest["'][^>]*>(.*?)</script>''',
        caseSensitive: false, dotAll: true),
    RegExp(
        r'''<script[^>]*type=["']application/json["'][^>]*data-monofile=["'][^>]*>(.*?)</script>''',
        caseSensitive: false, dotAll: true),
  ];
  for (final re in patterns) {
    final m = re.firstMatch(content);
    if (m == null) continue;
    try {
      final j = jsonDecode(m.group(1)!.trim()) as Map<String, dynamic>;
      return manifestFromMap(j);
    } catch (_) {
      return null;
    }
  }
  // Python form: leading comment "# monofile-manifest: {one-line JSON}".
  final py = RegExp(r'^\s*#\s*monofile-manifest:\s*(\{.*\})\s*$', multiLine: true)
      .firstMatch(content);
  if (py != null) {
    try {
      final j = jsonDecode(py.group(1)!) as Map<String, dynamic>;
      return manifestFromMap(j);
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// Parses the in-file Monofile Builder header block (HTML comment or
/// leading `#` comment lines in Python files).
Map<String, String> parseHeader(String content) {
  final out = <String, String>{};
  final text = content.length > 8192 ? content.substring(0, 8192) : content;
  for (final line in text.split('\n')) {
    final m = RegExp(r'^\s*(?:<!--|#)?\s*([A-Za-z][A-Za-z0-9-]*):\s*(.+?)\s*(?:-->)?\s*$')
        .firstMatch(line);
    if (m != null) out[m.group(1)!] = m.group(2)!;
  }
  return out;
}

String? titleOf(String content) {
  final m = RegExp(r'<title[^>]*>(.*?)</title>', caseSensitive: false, dotAll: true)
      .firstMatch(content);
  return m?.group(1)?.trim();
}

/// Numeric dotted-version comparison with zero-padding.
/// Returns true when [required] <= [host].
bool minHostAllowed(String required, String host) {
  List<int> parts(String v) =>
      v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final a = parts(required), b = parts(host);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final av = i < a.length ? a[i] : 0;
    final bv = i < b.length ? b[i] : 0;
    if (av != bv) return av < bv;
  }
  return true;
}

final _deniedSqlWords = RegExp(
    r'\b(ATTACH|PRAGMA|VACUUM|CREATE|DROP|ALTER|REINDEX|ANALYZE|READFILE|WRITEFILE|LOAD_EXTENSION)\b',
    caseSensitive: false);

/// Strips single- AND double-quoted spans so delimiters/keywords inside
/// literals or quoted identifiers cannot hide statement boundaries (F4).
String stripSqlLiterals(String sql) {
  var s = sql.replaceAll(RegExp(r"'([^']|'')*'"), "''");
  s = s.replaceAll(RegExp(r'"([^"]|"")*"'), '""');
  return s;
}

/// Strips only single-quoted string literals. Double-quoted spans stay
/// visible: in SQLite they can be identifiers (including function
/// names like "readfile"(...)), so the denied-word scan must see them.
String _stripSingleQuoted(String sql) =>
    sql.replaceAll(RegExp(r"'([^']|'')*'"), "''");

/// Text for the denied-word scan: single-quoted literals stripped, and
/// double-quoted spans stripped UNLESS in function-call position
/// (immediately followed by `(`), where they are identifiers the scan
/// must see (e.g. `"readfile"(`/`load_extension`(`). A double-quoted
/// string literal containing e.g. DROP stays hidden (no false alarm).
String _denyScanText(String sql) {
  final noSingle = _stripSingleQuoted(sql);
  return noSingle.replaceAllMapped(
    RegExp(r'"([^"]|"")*"(\s*\()?'),
    (m) => m.group(2) != null ? m.group(0)! : '""',
  );
}

/// Host-run migration SQL safety (F2): no filesystem-capable functions.
bool migrationSqlAllowed(String sql) {
  final stripped = _denyScanText(sql);
  return !RegExp(r'\b(READFILE|WRITEFILE|LOAD_EXTENSION|ATTACH)\b',
          caseSensitive: false)
      .hasMatch(stripped);
}

/// Validates a network host from a manifest before it reaches CSP/DNS (F10).
bool isValidHost(String host) {
  final h = host.toLowerCase();
  // Reject IP literals (loopback/LAN addresses have no business in a
  // manifest allowlist; approval UI shows them verbatim, misleadingly).
  if (RegExp(r'^[\d.]+$').hasMatch(h)) return false;
  return RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
      .hasMatch(h);
}
final _firstWord = RegExp(r'^\s*([A-Za-z]+)');

/// After stripping quoted spans, finds the keyword following the CTE
/// definitions in `WITH name AS (...) [, ...] <stmt>` by paren depth.
/// Returns true only when that keyword is SELECT.
bool _withTargetsSelect(String stripped) {
  var depth = 0;
  var seenParen = false;
  for (var i = 0; i < stripped.length; i++) {
    final c = stripped[i];
    if (c == '(') {
      depth++;
      seenParen = true;
    } else if (c == ')') {
      depth--;
      if (seenParen && depth == 0) {
        final rest = stripped.substring(i + 1).trimLeft();
        // Column-name list `WITH c(x, y) AS (...)`: keep scanning.
        if (RegExp(r'^AS\b', caseSensitive: false).hasMatch(rest)) continue;
        // Multiple CTEs: another name/AS follows a comma at depth 0.
        if (rest.startsWith(',')) {
          // Skip to the end of the next CTE's parenthesized body by
          // resuming the scan after the comma.
          var j = i + 1;
          var d2 = 0;
          var seen2 = false;
          for (; j < stripped.length; j++) {
            if (stripped[j] == '(') {
              d2++;
              seen2 = true;
            } else if (stripped[j] == ')') {
              d2--;
              if (seen2 && d2 == 0) break;
            }
          }
          if (j >= stripped.length) return false;
          final rest2 = stripped.substring(j + 1).trimLeft();
          if (rest2.startsWith(',')) continue;
          return RegExp(r'^SELECT\b', caseSensitive: false).hasMatch(rest2);
        }
        return RegExp(r'^SELECT\b', caseSensitive: false).hasMatch(rest);
      }
    }
  }
  return false;
}

/// Bridge statement allowlist (D54): single statement, first keyword in
/// SELECT/INSERT/UPDATE/DELETE/WITH, no DDL/ATTACH/PRAGMA/VACUUM tokens.
bool statementAllowed(String sql) {
  var s = sql.trim();
  if (s.isEmpty) return false;
  if (s.endsWith(';')) s = s.substring(0, s.length - 1).trim();
  // Ignore content inside quoted spans for shape checks (F4).
  final stripped = stripSqlLiterals(s);
  if (stripped.contains(';')) return false;
  final m = _firstWord.firstMatch(s);
  if (m == null) return false;
  final kw = m.group(1)!.toUpperCase();
  if (kw == 'WITH') {
    // WITH ... SELECT only: the keyword after the CTE definitions
    // (balanced-paren scan) must be SELECT; any write there is denied.
    if (!_withTargetsSelect(stripped)) return false;
  } else if (!{'SELECT', 'INSERT', 'UPDATE', 'DELETE'}.contains(kw)) {
    return false;
  }
  // Denied-word scan sees quoted function identifiers too (S-02), but
  // not double-quoted string literals (see _denyScanText).
  if (_deniedSqlWords.hasMatch(_denyScanText(s))) return false;
  return true;
}

/// Validates that the migrations in (from, to] form a contiguous chain
/// from [from]+1 to [to].
bool chainComplete(List<Migration> migrations, int from, int target) {
  if (target <= from) return true;
  final sorted = migrations.where((m) => m.to > from && m.to <= target).toList()
    ..sort((a, b) => a.to.compareTo(b.to));
  var expect = from + 1;
  for (final mig in sorted) {
    if (mig.to != expect) return false;
    expect++;
  }
  return expect == target + 1;
}

List<Migration> planMigrations(List<Migration> all, int from, int to) {
  return all.where((m) => m.to > from && m.to <= to).toList()
    ..sort((a, b) => a.to.compareTo(b.to));
}

/// Plain-language summary lines for a migration set (D7/D45, DC-4).
List<String> migrationSummary(List<Migration> migrations) {
  final out = <String>[];
  final createTable = RegExp(r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)', caseSensitive: false);
  final addColumn = RegExp(r'ALTER\s+TABLE\s+["`\[]?(\w+)["`\]]?\s+ADD\s+COLUMN\s+["`\[]?(\w+)', caseSensitive: false);
  final dropTable = RegExp(r'DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?["`\[]?(\w+)', caseSensitive: false);
  final createIndex = RegExp(r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)', caseSensitive: false);
  for (final mig in migrations) {
    final sql = mig.sql;
    var matched = false;
    for (final m in createTable.allMatches(sql)) {
      out.add('Creates a new table: ${m.group(1)}'); matched = true;
    }
    for (final m in addColumn.allMatches(sql)) {
      out.add('Adds a ${m.group(2)} column to ${m.group(1)}'); matched = true;
    }
    for (final m in dropTable.allMatches(sql)) {
      out.add('WARNING: drops table ${m.group(1)} (data in it will be removed)'); matched = true;
    }
    for (final m in createIndex.allMatches(sql)) {
      out.add('Adds an index: ${m.group(1)}'); matched = true;
    }
    if (!matched) out.add('Changes the database (version ${mig.to})');
  }
  return out;
}

class AppMeta {
  final String uuid;
  String? manifestId;
  String name;
  String version;
  int schemaVersion;
  List<String> tags;
  String format; // 'html' | 'python' | 'hybrid'
  String source;
  String contentHash;
  DateTime createdAt;
  DateTime lastOpenedAt;
  bool exportedWithData;
  List<String> approvedPermissions; // persistently approved capability names
  List<String> approvedHosts; // persistently approved network hosts
  List<String> deniedPermissions; // explicitly denied at install/first run (U1)
  List<String> deniedHosts;

  AppMeta({
    required this.uuid,
    this.manifestId,
    required this.name,
    this.version = '1.0',
    this.schemaVersion = 0,
    this.tags = const [],
    required this.format,
    required this.source,
    required this.contentHash,
    required this.createdAt,
    required this.lastOpenedAt,
    this.exportedWithData = false,
    this.approvedPermissions = const [],
    this.approvedHosts = const [],
    this.deniedPermissions = const [],
    this.deniedHosts = const [],
  });

  Map<String, dynamic> toJson() => {
        'uuid': uuid,
        'manifestId': manifestId,
        'name': name,
        'version': version,
        'schemaVersion': schemaVersion,
        'tags': tags,
        'format': format,
        'source': source,
        'contentHash': contentHash,
        'createdAt': createdAt.toIso8601String(),
        'lastOpenedAt': lastOpenedAt.toIso8601String(),
        'approvedPermissions': approvedPermissions,
        'approvedHosts': approvedHosts,
        'deniedPermissions': deniedPermissions,
        'deniedHosts': deniedHosts,
      };

  factory AppMeta.fromJson(Map<String, dynamic> j) => AppMeta(
        uuid: j['uuid'] as String,
        manifestId: j['manifestId'] as String?,
        name: j['name'] as String,
        version: (j['version'] ?? '1.0').toString(),
        schemaVersion: ((j['schemaVersion'] as num?)?.toInt() ?? 0),
        tags: (((j['tags'] as List?) ?? []).map((e) => e.toString()).toList()),
        format: j['format'] as String,
        source: (j['source'] ?? 'file') as String,
        contentHash: (j['contentHash'] ?? '') as String,
        createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
        lastOpenedAt: DateTime.tryParse(j['lastOpenedAt']?.toString() ?? '') ?? DateTime.now(),
        approvedPermissions:
            (((j['approvedPermissions'] as List?) ?? []).map((e) => e.toString()).toList()),
        approvedHosts:
            (((j['approvedHosts'] as List?) ?? []).map((e) => e.toString()).toList()),
        deniedPermissions:
            (((j['deniedPermissions'] as List?) ?? []).map((e) => e.toString()).toList()),
        deniedHosts:
            (((j['deniedHosts'] as List?) ?? []).map((e) => e.toString()).toList()),
      );
}
