import 'dart:convert';
import 'dart:io';

enum AppFormat { html, python, hybrid }

AppFormat detectFormat(String content) {
  final lower = content.toLowerCase();
  final hasPythonBlock =
      lower.contains('type="text/python"') ||
      lower.contains("type='text/python'") ||
      lower.contains('type="text/py"');
  final hasHtml =
      lower.contains('<!doctype html') ||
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
  var lower = out.toLowerCase();
  var firstMarkup = -1;
  for (final marker in ['<!--', '<!doctype', '<html']) {
    final i = lower.indexOf(marker);
    if (i >= 0 && (firstMarkup < 0 || i < firstMarkup)) firstMarkup = i;
  }
  if (firstMarkup > 0) {
    final before = out.substring(0, firstMarkup);
    if (!before.contains('<')) {
      out = out.substring(firstMarkup);
      lower = lower.substring(firstMarkup);
    }
  }
  final close = lower.lastIndexOf('</html>');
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
  final anchor = RegExp(r'^(#|import\s|from\s+\S+\s+import\b|def\s|class\s|@)');
  final codeLike = RegExp(
    r'^(if|elif|else|for|while|return|print|with|try|except|finally|raise|pass|break|continue|global|lambda|yield|await|async)\b.*$',
  );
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
  dotAll: true,
);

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
  factory Migration.fromJson(Map<String, dynamic> j) => Migration(
    j['to'] is num
        ? (j['to'] as num).toInt()
        : int.tryParse(j['to']?.toString() ?? '') ?? 0,
    j['sql']?.toString() ?? '',
  );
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

  /// Declared permissions ∩ v1 vocabulary, deduplicated, order kept.
  /// The single capability filter for install/upgrade/runner paths.
  List<String> get declaredPermissions {
    final out = <String>[];
    for (final p in permissions) {
      if (p == kSupportedPermission && !out.contains(p)) out.add(p);
    }
    return out;
  }

  /// Declared network hosts that pass [isValidHost], lowercased and
  /// deduplicated. The single host filter for every enforcement path.
  List<String> get declaredHosts {
    final out = <String>[];
    for (final h in networkAllowlist) {
      final l = h.toLowerCase();
      if (isValidHost(l) && !out.contains(l)) out.add(l);
    }
    return out;
  }

  /// Canonical manifest JSON — the ONE serialization used by every
  /// prompt builder (Stage-2: replaces two divergent hand-built maps,
  /// one of which fabricated a stub manifest for Improve prompts).
  Map<String, dynamic> toJson() => {
    if (id != null) 'id': id,
    'name': name,
    'version': version,
    'minHost': minHost,
    'runtime': runtime,
    'permissions': permissions,
    'network': {'mode': 'allowlist', 'allowlist': networkAllowlist},
    'schema': {
      'version': schemaVersion,
      'migrations': [
        for (final m in migrations) {'to': m.to, 'sql': m.sql},
      ],
    },
  };
}

Manifest manifestFromMap(Map<String, dynamic> j) {
  // Coercive parsing (Stage-1 F11): Builder files in the wild carry
  // stringly-typed fields ("version":"3"); a typed cast throwing here
  // used to discard the whole manifest silently.
  final network = j['network'];
  final schema = j['schema'] is Map
      ? (j['schema'] as Map).cast<String, dynamic>()
      : null;
  List<String> strList(Object? v) =>
      v is List ? v.map((e) => e.toString()).toList() : <String>[];
  final schemaVersion = schema?['version'];
  return Manifest(
    id: j['id']?.toString(),
    name: (j['name'] ?? 'Untitled app').toString(),
    version: (j['version'] ?? '1.0').toString(),
    minHost: (j['minHost'] ?? '1.0').toString(),
    runtime: strList(j['runtime']),
    permissions: strList(j['permissions']),
    networkAllowlist: network is Map
        ? strList(network['allowlist']).map((e) => e.toLowerCase()).toList()
        : <String>[],
    schemaVersion: schemaVersion is num
        ? schemaVersion.toInt()
        : int.tryParse(schemaVersion?.toString() ?? '') ?? 0,
    migrations: (schema?['migrations'] is List
        ? (schema!['migrations'] as List)
              .whereType<Map>()
              .map((e) => Migration.fromJson(e.cast<String, dynamic>()))
              .toList()
        : <Migration>[]),
  );
}

/// True when [e] represents a full-disk failure (ENOSPC), so user flows
/// can say so in plain language instead of leaking raw exceptions (D66).
bool isOutOfSpaceError(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('no space left') ||
      s.contains('disk full') ||
      s.contains('database or disk is full') ||
      s.contains('errno = 28');
}

Manifest? parseManifest(String content) {
  final patterns = [
    RegExp(
      r'''<script[^>]*id=["']monofile-manifest["'][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true,
    ),
    RegExp(
      r'''<script[^>]*type=["']application/json["'][^>]*data-monofile=["'][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true,
    ),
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
  final py = RegExp(
    r'^\s*#\s*monofile-manifest:\s*(\{.*\})\s*$',
    multiLine: true,
  ).firstMatch(content);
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
    final m = RegExp(
      r'^\s*(?:<!--|#)?\s*([A-Za-z][A-Za-z0-9-]*):\s*(.+?)\s*(?:-->)?\s*$',
    ).firstMatch(line);
    if (m != null) out[m.group(1)!] = m.group(2)!;
  }
  return out;
}

String? titleOf(String content) {
  final m = RegExp(
    r'<title[^>]*>(.*?)</title>',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(content);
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

/// Host version for the minHost gate (D62) and user-facing banner.
/// Bump together with pubspec.yaml on every release.
const String kHostVersion = '1.2.0';

/// Plain-language label for a stored format string (DC-2 glossary).
/// Unknown values say so instead of silently claiming HTML (UX4-05).
String formatLabel(String format) => switch (format) {
  'html' => 'HTML app',
  'python' => 'Python app',
  'hybrid' => 'Hybrid app',
  _ => 'Unknown app type',
};

/// The one user-facing name for a schema version (UX4-05): every
/// surface says "saved-data version N"; `schemaVersion` stays in code
/// and in copied AI prompts only.
String schemaLabel(int version) => 'saved-data version $version';

/// v1 permission vocabulary (D37): notifications is the only supported
/// permission; anything else a manifest claims is dropped, never
/// persisted as approved (single source for the 7 former literals).
const String kSupportedPermission = 'notifications';

/// Unified intake cap (D91): the SAME byte value on every path and in
/// MainActivity.kt (33,554,432 = 32 MiB; the native side previously
/// used decimal 32,000,000, so some files imported via one path and
/// were refused via another).
const int kMaxIntakeBytes = 32 * 1024 * 1024;

/// Cap for files an app picks through the bridge `pickFile()` (D63).
const int kMaxPickedFileBytes = 10 * 1024 * 1024;

/// Cap for `monofile.exportText` payloads (bridge resource discipline).
const int kMaxExportTextChars = 10 * 1024 * 1024;

/// Reduces an untrusted app-supplied filename to a flat safe basename
/// (no directories, no leading dots, bounded length).
String safeFileName(String raw) {
  var name = raw
      .split('/')
      .last
      .split('\\')
      .last
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .replaceAll(RegExp(r'^\.+'), '');
  if (name.isEmpty) name = 'export.txt';
  if (name.length > 80) name = name.substring(0, 80);
  return name;
}

/// Plain-language label for a permission string (DC-2 glossary).
String permissionLabel(String permission) => switch (permission) {
  'notifications' => 'Notifications',
  _ => permission,
};

/// Maximum rows materialized from one bridge read; larger results are
/// truncated (Stage-0 DoS cap: an unbounded recursive CTE must not OOM
/// the host process).
const int kMaxBridgeRows = 10000;

/// Maximum encoded size of one kv value (1 MB of JSON text).
const int kMaxKvValueChars = 1000000;

final _deniedSqlWords = RegExp(
  r'\b(ATTACH|PRAGMA_\w+|PRAGMA|VACUUM|CREATE|DROP|ALTER|REINDEX|ANALYZE|READFILE|WRITEFILE|LOAD_EXTENSION)\b',
  caseSensitive: false,
);

/// Removes SQL comments (`--` line, `/* */` block) that appear outside
/// every quoted span ('...', "...", `...`, [...]), replacing each with
/// one space. SQLite treats comments as whitespace, so any scanner that
/// ignores them diverges from the engine: `"readfile"/*x*/(` is a
/// function call to SQLite and must scan as one, and `DROP/**/TABLE`
/// is two keywords. (Stage-0 security fix, verified by probe.)
String stripSqlComments(String sql) {
  final out = StringBuffer();
  var i = 0;
  final n = sql.length;
  while (i < n) {
    final c = sql[i];
    if (c == "'" || c == '"' || c == '`') {
      final q = c;
      out.write(c);
      i++;
      while (i < n) {
        out.write(sql[i]);
        if (sql[i] == q) {
          if (i + 1 < n && sql[i + 1] == q) {
            out.write(sql[i + 1]);
            i += 2;
            continue;
          }
          i++;
          break;
        }
        i++;
      }
      continue;
    }
    if (c == '[') {
      out.write(c);
      i++;
      while (i < n) {
        out.write(sql[i]);
        if (sql[i] == ']') {
          i++;
          break;
        }
        i++;
      }
      continue;
    }
    if (c == '-' && i + 1 < n && sql[i + 1] == '-') {
      while (i < n && sql[i] != '\n') {
        i++;
      }
      out.write(' ');
      continue;
    }
    if (c == '/' && i + 1 < n && sql[i + 1] == '*') {
      i += 2;
      while (i + 1 < n && !(sql[i] == '*' && sql[i + 1] == '/')) {
        i++;
      }
      i = i + 1 < n ? i + 2 : n;
      out.write(' ');
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

/// Strips comments, then every quoted span ('...', "...", `...`, [...])
/// so delimiters/keywords inside literals or quoted identifiers cannot
/// hide statement boundaries (F4).
String stripSqlLiterals(String sql) {
  var s = stripSqlComments(sql);
  s = s.replaceAll(RegExp(r"'([^']|'')*'"), "''");
  s = s.replaceAll(RegExp(r'"([^"]|"")*"'), '""');
  s = s.replaceAll(RegExp(r'`[^`]*`'), '``');
  s = s.replaceAll(RegExp(r'\[[^\]]*\]'), '[]');
  return s;
}

/// Strips only single-quoted string literals. Quoted identifiers stay
/// visible: in SQLite "x", `x` and [x] can be function names (including
/// "readfile"(...)), so the denied-word scan must see them.
String _stripSingleQuoted(String sql) =>
    sql.replaceAll(RegExp(r"'([^']|'')*'"), "''");

/// Text for the denied-word scan: comments removed, single-quoted
/// literals stripped, and quoted identifiers stripped UNLESS in
/// function-call position (followed by `(` after optional whitespace,
/// comments already gone), where they are identifiers the scan must
/// see (e.g. `"readfile"(`). A quoted span holding e.g. DROP in
/// non-call position stays hidden (no false alarm).
String _denyScanText(String sql) {
  var out = _stripSingleQuoted(stripSqlComments(sql));
  out = out.replaceAllMapped(
    RegExp(r'"([^"]|"")*"(\s*\()?'),
    (m) => m.group(2) != null ? m.group(0)! : '""',
  );
  out = out.replaceAllMapped(
    RegExp(r'`(?:[^`])*`(\s*\()?'),
    (m) => m.group(1) != null ? m.group(0)! : '``',
  );
  out = out.replaceAllMapped(
    RegExp(r'\[(?:[^\]])*\](\s*\()?'),
    (m) => m.group(1) != null ? m.group(0)! : '[]',
  );
  return out;
}

/// Host-run migration SQL safety (F2): no filesystem-capable functions.
bool migrationSqlAllowed(String sql) {
  final stripped = _denyScanText(sql);
  return !RegExp(
    r'\b(READFILE|WRITEFILE|LOAD_EXTENSION|ATTACH|PRAGMA_\w+|PRAGMA)\b',
    caseSensitive: false,
  ).hasMatch(stripped);
}

/// Sanitizes an exception for host log lines. sqflite exception text
/// embeds the SQL and bound parameter values; D85 forbids parameter
/// values in logs (the console is exportable / copyable to an AI), so
/// cut at the first statement marker, flatten whitespace, cap length.
/// The full error still goes back to the calling app (its own data).
String logSafeLine(Object e) {
  var s = e.toString();
  for (final marker in [' sql ', ' args ']) {
    final cut = s.indexOf(marker);
    if (cut > 0) s = s.substring(0, cut);
  }
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.length > 200) s = '${s.substring(0, 200)}...';
  return s;
}

bool _isWordChar(String c) {
  final u = c.codeUnitAt(0);
  return (u >= 0x41 && u <= 0x5A) ||
      (u >= 0x61 && u <= 0x7A) ||
      (u >= 0x30 && u <= 0x39) ||
      u == 0x5F;
}

/// End index (exclusive) of the quoted span starting at [i] in [s]
/// ('...', "...", `...`, [...] with doubled-quote escapes where SQLite
/// has them). Returns [i]+1 for an unterminated span start.
int _skipQuoted(String s, int i) {
  final q = s[i];
  if (q == '[') {
    final end = s.indexOf(']', i + 1);
    return end < 0 ? s.length : end + 1;
  }
  var j = i + 1;
  while (j < s.length) {
    if (s[j] == q) {
      if (j + 1 < s.length && s[j + 1] == q) {
        j += 2;
        continue;
      }
      return j + 1;
    }
    j++;
  }
  return s.length;
}

/// Splits migration SQL into single statements on top-level `;` —
/// ignoring semicolons inside quoted spans and inside
/// `CREATE TRIGGER … BEGIN … END;` bodies (which legitimately contain
/// them). sqflite's Android path executes ONE statement per call, so
/// handing it a multi-statement string silently ran only the first
/// statement while the dry-run still passed (DS7-02); host migrations
/// must be split here and executed statement by statement.
List<String> splitSqlStatements(String sql) {
  final s = stripSqlComments(sql);
  final out = <String>[];
  var start = 0;
  var i = 0;
  var beginDepth = 0;
  var caseDepth = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == "'" || c == '"' || c == '`' || c == '[') {
      i = _skipQuoted(s, i);
      continue;
    }
    if (_isWordChar(c)) {
      var j = i + 1;
      while (j < s.length && _isWordChar(s[j])) {
        j++;
      }
      final w = s.substring(i, j).toUpperCase();
      if (w == 'BEGIN') {
        beginDepth++;
      } else if (w == 'CASE') {
        caseDepth++;
      } else if (w == 'END') {
        if (caseDepth > 0) {
          caseDepth--;
        } else if (beginDepth > 0) {
          beginDepth--;
        }
      }
      i = j;
      continue;
    }
    if (c == ';' && beginDepth == 0 && caseDepth == 0) {
      final stmt = s.substring(start, i).trim();
      if (stmt.isNotEmpty) out.add(stmt);
      start = i + 1;
    }
    i++;
  }
  final tail = s.substring(start).trim();
  if (tail.isNotEmpty) out.add(tail);
  return out;
}

/// Caps a verified read statement at [kMaxBridgeRows]+1 rows at the
/// SQL level (before materialization). The +1 row lets the caller
/// detect overflow. Semantics (single linear scan, depth-0 only,
/// quoted spans skipped):
/// - no LIMIT: `LIMIT cap` appended — or inserted before a bare
///   top-level OFFSET (SQLite requires LIMIT before OFFSET);
/// - `LIMIT -1` / negative / >cap: clamped to cap (a caller-supplied
///   `LIMIT -1` previously bypassed the cap entirely and materialized
///   the whole result before truncation);
/// - `LIMIT offset, count` form: the count is clamped;
/// - `LIMIT ?`: throws — a bound-parameter limit cannot be clamped
///   from the SQL text, so it must not silently materialize unbounded.
String capReadStatement(String sql) {
  var s = stripSqlComments(sql).trim();
  if (s.endsWith(';')) s = s.substring(0, s.length - 1).trim();
  const cap = kMaxBridgeRows + 1;
  int? limitStart;
  int? offsetStart;
  // Value-token span for LIMIT (or its comma-form count).
  int? tokStart, tokEnd, tokVal;
  var tokParam = false;
  int? parseValue(int from) {
    var p = from;
    while (p < s.length &&
        (s[p] == ' ' || s[p] == '\t' || s[p] == '\n' || s[p] == '\r')) {
      p++;
    }
    if (p >= s.length) return null;
    if (s[p] == '?') {
      tokParam = true;
      tokStart = p;
      tokEnd = p + 1;
      return p + 1;
    }
    final vStart = p;
    if (s[p] == '-') p++;
    var digits = 0;
    while (p < s.length &&
        _isWordChar(s[p]) &&
        s[p] != '_' &&
        !(s[p].codeUnitAt(0) >= 0x41 &&
            s[p].codeUnitAt(0) > 0x5A &&
            s[p].codeUnitAt(0) <= 0x7A)) {
      // digits only (word chars minus letters/underscore)
      final u = s[p].codeUnitAt(0);
      if (u < 0x30 || u > 0x39) break;
      digits++;
      p++;
    }
    if (digits == 0) return null;
    tokStart = vStart;
    tokEnd = p;
    // int.tryParse returns null on overflow for absurd digit strings —
    // those are >cap by definition, never "leave unchanged".
    tokVal = digits > 9 ? 2000000000 : int.tryParse(s.substring(vStart, p));
    return p;
  }

  var depth = 0;
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == "'" || c == '"' || c == '`' || c == '[') {
      i = _skipQuoted(s, i);
      continue;
    }
    if (c == '(') {
      depth++;
      i++;
      continue;
    }
    if (c == ')') {
      if (depth > 0) depth--;
      i++;
      continue;
    }
    if (_isWordChar(c)) {
      var j = i + 1;
      while (j < s.length && _isWordChar(s[j])) {
        j++;
      }
      if (depth == 0) {
        final w = s.substring(i, j).toUpperCase();
        if (w == 'LIMIT' && limitStart == null) {
          limitStart = i;
          var p = parseValue(j);
          if (p != null && !tokParam) {
            // Comma form `LIMIT offset, count`: clamp the count.
            var q = p;
            while (q < s.length && (s[q] == ' ' || s[q] == '\t')) {
              q++;
            }
            if (q < s.length && s[q] == ',') {
              tokVal = null;
              tokParam = false;
              tokStart = null;
              tokEnd = null;
              parseValue(q + 1);
            }
          }
        } else if (w == 'OFFSET' && offsetStart == null) {
          offsetStart = i;
        }
      }
      i = j;
      continue;
    }
    i++;
  }
  if (limitStart != null) {
    if (tokParam) {
      throw FormatException(
        'LIMIT with a bound parameter is not supported through the bridge; use a literal limit of at most $kMaxBridgeRows',
      );
    }
    if (tokVal != null && tokStart != null && (tokVal! < 0 || tokVal! > cap)) {
      return '${s.substring(0, tokStart)} $cap${s.substring(tokEnd!)}'
          .replaceAll('  ', ' ');
    }
    return s;
  }
  if (offsetStart != null) {
    return '${s.substring(0, offsetStart)}LIMIT $cap ${s.substring(offsetStart)}';
  }
  return '$s LIMIT $cap';
}

/// True for addresses a manifest-approved host must never resolve to
/// from the host-mediated network path: loopback-adjacent/reserved/
/// private/multicast/unspecified ranges in both families, including
/// IPv4-mapped IPv6 (`::ffff:127.0.0.1` — rawAddress is 16 bytes with
/// the v4 tail at [12..16], which a v4-only check misses entirely).
bool isPrivateAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length == 16) {
    var mapped = b[10] == 0xff && b[11] == 0xff;
    if (mapped) {
      for (var k = 0; k < 10; k++) {
        if (b[k] != 0) mapped = false;
      }
    }
    if (mapped) return _isPrivateV4(b.sublist(12));
    if (b.every((x) => x == 0)) return true; // :: unspecified
    if (b.sublist(0, 15).every((x) => x == 0) && b[15] == 1) {
      return true; // ::1 loopback
    }
    if (b[0] == 0xff) return true; // multicast ff00::/8
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 unique-local
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) {
      return true; // 2001:db8::/32 documentation
    }
    return false;
  }
  if (b.length == 4) return _isPrivateV4(b);
  return false;
}

bool _isPrivateV4(List<int> b) {
  if (b[0] == 0) return true; // 0.0.0.0/8 (unspecified/network)
  if (b[0] == 10) return true;
  if (b[0] == 100 && (b[1] & 0xc0) == 0x40) return true; // 100.64/10 CGNAT
  if (b[0] == 127) return true;
  if (b[0] == 169 && b[1] == 254) return true;
  if (b[0] == 172 && (b[1] & 0xf0) == 16) return true;
  if (b[0] == 192 && b[1] == 168) return true;
  if (b[0] == 192 && b[1] == 0 && b[2] == 0) return true; // 192.0.0.0/24
  if (b[0] == 198 && (b[1] & 0xfe) == 18) return true; // 198.18/15
  if (b[0] >= 224) return true; // multicast + reserved
  return false;
}

/// The ONE host-approval predicate for every enforcement path (CSP,
/// request interception, host-mediated net.post): syntactically valid
/// AND present (case-insensitively) in the approved list. The three
/// former enforcers diverged — CSP re-filtered, the others trusted
/// raw persisted values (S8-09).
bool hostAllowed(String host, List<String> approved) {
  final h = host.toLowerCase();
  if (!isValidHost(h)) return false;
  return approved.any((a) => a.toLowerCase() == h);
}

/// Validates a network host from a manifest before it reaches CSP/DNS (F10).
bool isValidHost(String host) {
  final h = host.toLowerCase();
  // Reject IP literals (loopback/LAN addresses have no business in a
  // manifest allowlist; approval UI shows them verbatim, misleadingly).
  if (RegExp(r'^[\d.]+$').hasMatch(h)) return false;
  // Reject hex/numeric label forms like 0x7f.0.0.1 that some resolvers
  // accept as IP literals even though they look like hostnames.
  if (h.split('.').every((l) => RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(l))) {
    return false;
  }
  return RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
  ).hasMatch(h);
}

final _firstWord = RegExp(r'^\s*([A-Za-z]+)');

/// After stripping quoted spans, finds the keyword following the CTE
/// definitions in `WITH name AS (...) [, ...] <stmt>`. Single-pass
/// tokenizer (the former substring-rescan version was quadratic on
/// pathological many-CTE statements — DS7-11). Returns true only when
/// that keyword is SELECT.
bool _withTargetsSelect(String stripped) {
  // Tokens: '(' / ')' / ',' / WORD (uppercased). Quoted spans are
  // already placeholder pairs ("", ``, []) in this text; they tokenize
  // as punctuation and are skipped — CTE names in the wild are bare
  // identifiers, and a quoted name still leaves AS/( tokens intact.
  final toks = <String>[];
  var i = 0;
  while (i < stripped.length) {
    final c = stripped[i];
    if (c == '(' || c == ')' || c == ',') {
      toks.add(c);
      i++;
    } else if (_isWordChar(c)) {
      var j = i + 1;
      while (j < stripped.length && _isWordChar(stripped[j])) {
        j++;
      }
      toks.add(stripped.substring(i, j).toUpperCase());
      i = j;
    } else {
      i++;
    }
  }
  var p = 0;
  bool skipBalanced() {
    // toks[p] == '(' on entry.
    var depth = 0;
    while (p < toks.length) {
      if (toks[p] == '(') depth++;
      if (toks[p] == ')') {
        depth--;
        p++;
        if (depth == 0) return true;
        continue;
      }
      p++;
    }
    return false;
  }

  if (p >= toks.length || toks[p] != 'WITH') return false;
  p++;
  if (p < toks.length && toks[p] == 'RECURSIVE') p++;
  while (true) {
    // CTE name (one identifier token; quoted names tokenize away).
    if (p >= toks.length) return false;
    if (toks[p] != '(' && toks[p] != ')' && toks[p] != ',' && toks[p] != 'AS') {
      p++;
    }
    // Optional column-name list.
    if (p < toks.length && toks[p] == '(') {
      if (!skipBalanced()) return false;
    }
    if (p >= toks.length || toks[p] != 'AS') return false;
    p++;
    if (p < toks.length && toks[p] == 'MATERIALIZED') p++;
    if (p + 1 < toks.length &&
        toks[p] == 'NOT' &&
        toks[p + 1] == 'MATERIALIZED') {
      p += 2;
    }
    if (p >= toks.length || toks[p] != '(') return false;
    if (!skipBalanced()) return false;
    if (p < toks.length && toks[p] == ',') {
      p++;
      continue;
    }
    return p < toks.length && toks[p] == 'SELECT';
  }
}

/// Bridge statement allowlist (D54): single statement, first keyword in
/// SELECT/INSERT/UPDATE/DELETE/WITH, no DDL/ATTACH/PRAGMA/VACUUM tokens.
bool statementAllowed(String sql) {
  // Comments are whitespace to SQLite; strip them before every shape
  // check so the scan cannot diverge from the engine (Stage-0 fix).
  var s = stripSqlComments(sql).trim();
  if (s.isEmpty || s.length > 1 << 20) return false;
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
  final createTable = RegExp(
    r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final addColumn = RegExp(
    r'ALTER\s+TABLE\s+["`\[]?(\w+)["`\]]?\s+ADD\s+COLUMN\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final dropTable = RegExp(
    r'DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createIndex = RegExp(
    r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createTrigger = RegExp(
    r'CREATE\s+TRIGGER\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createView = RegExp(
    r'CREATE\s+VIEW\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final dropColumn = RegExp(
    r'ALTER\s+TABLE\s+["`\[]?(\w+)["`\]]?\s+DROP\s+COLUMN\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final deleteFrom = RegExp(
    r'\bDELETE\s+FROM\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final updateTable = RegExp(
    r'\bUPDATE\s+(?:OR\s+\w+\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  for (final mig in migrations) {
    // Summaries scan comment-stripped SQL so `DROP/**/TABLE` cannot
    // hide a destructive statement from the consent text (Stage-0).
    final sql = stripSqlComments(mig.sql);
    var matched = false;
    for (final m in createTable.allMatches(sql)) {
      out.add('Creates a new table: ${m.group(1)}');
      matched = true;
    }
    for (final m in addColumn.allMatches(sql)) {
      out.add('Adds a ${m.group(2)} column to ${m.group(1)}');
      matched = true;
    }
    for (final m in dropTable.allMatches(sql)) {
      out.add(
        'WARNING: drops table ${m.group(1)} (data in it will be removed)',
      );
      matched = true;
    }
    for (final m in dropColumn.allMatches(sql)) {
      out.add(
        'WARNING: removes the ${m.group(2)} column from ${m.group(1)} (saved values in it will be lost)',
      );
      matched = true;
    }
    for (final m in deleteFrom.allMatches(sql)) {
      out.add('WARNING: deletes saved rows from ${m.group(1)}');
      matched = true;
    }
    for (final m in updateTable.allMatches(sql)) {
      out.add('Updates saved data in ${m.group(1)}');
      matched = true;
    }
    // Indexes/triggers/views are implementation detail (DC-4): one
    // grouped plain line instead of three jargon lines.
    if (createIndex.hasMatch(sql) ||
        createTrigger.hasMatch(sql) ||
        createView.hasMatch(sql)) {
      out.add(
        'Plus behind-the-scenes technical changes that do not affect your saved data',
      );
      matched = true;
    }
    if (!matched) {
      out.add(
        'Updates how your saved data is organized (${schemaLabel(mig.to)})',
      );
    }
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

  /// Transient (not persisted): thumbnail file known to exist, set at
  /// load/capture so build() never stats the disk per tile (Stage-1 perf).
  bool thumbReady = false;

  /// Transient (not persisted): a preupgrade snapshot exists (PERF6-11:
  /// the app menu must not do sync directory IO during build).
  bool hasSnapshot = false;
  List<String> approvedPermissions; // persistently approved capability names
  List<String> approvedHosts; // persistently approved network hosts
  List<String> deniedPermissions; // explicitly denied at install/first run (U1)
  List<String> deniedHosts;

  /// Epoch ms of the last "Ask later" permission snooze (Stage-2):
  /// zero = never snoozed. The runner re-asks after 7 days.
  int permissionsAskedAtMs;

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
    this.permissionsAskedAtMs = 0,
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
    'permissionsAskedAtMs': permissionsAskedAtMs,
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
    createdAt:
        DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
    lastOpenedAt:
        DateTime.tryParse(j['lastOpenedAt']?.toString() ?? '') ??
        DateTime.now(),
    approvedPermissions: (((j['approvedPermissions'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    approvedHosts: (((j['approvedHosts'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    deniedPermissions: (((j['deniedPermissions'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    deniedHosts: (((j['deniedHosts'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    permissionsAskedAtMs: j['permissionsAskedAtMs'] is num
        ? (j['permissionsAskedAtMs'] as num).toInt()
        : int.tryParse(j['permissionsAskedAtMs']?.toString() ?? '') ?? 0,
  );
}
