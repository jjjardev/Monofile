// Bridge/migration SQL screening + read capping (D54/D87; moved
// verbatim from models.dart in the Stage-8 coherence split).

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
/// - `LIMIT ?` (bound parameter): substituted with the clamped
///   literal and the argument dropped, via
///   [capReadStatementForParams] — real apps (Isekai Indexer) page
///   with parameterized limits; rejecting them outright (the first
///   Stage-8 attempt) broke working apps on device. Without params
///   it still throws rather than materializing unbounded.
String capReadStatement(String sql) =>
    capReadStatementForParams(sql, const []).sql;

/// Params-aware cap: returns the rewritten SQL plus the parameter
/// list with any LIMIT-bound argument removed (its clamped literal
/// is inlined). `?NNN` numbered placeholders map to index NNN-1.
({String sql, List<dynamic> params}) capReadStatementForParams(
  String sql,
  List<dynamic> params,
) => _capRead(sql, params);

({String sql, List<dynamic> params}) _capRead(
  String sql,
  List<dynamic> params,
) {
  var s = stripSqlComments(sql).trim();
  if (s.endsWith(';')) s = s.substring(0, s.length - 1).trim();
  const cap = kMaxBridgeRows + 1;
  int? limitStart;
  int? offsetStart;
  // Value-token span for LIMIT (or its comma-form count).
  int? tokStart, tokEnd, tokVal;
  var tokParam = false;
  int? tokParamIndex;
  var placeholdersSeen = 0;
  var limitParamOrdinal = 0;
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
      var q = p + 1;
      while (q < s.length) {
        final u = s[q].codeUnitAt(0);
        if (u < 0x30 || u > 0x39) break;
        q++;
      }
      tokEnd = q;
      tokParamIndex = q > p + 1
          ? (int.tryParse(s.substring(p + 1, q)) ?? 1) - 1
          : placeholdersSeen + limitParamOrdinal;
      limitParamOrdinal++;
      return q;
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
    if (c == '?') {
      placeholdersSeen++;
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
          if (p != null) {
            // Comma form `LIMIT offset, count`: clamp the count.
            var q = p;
            while (q < s.length && (s[q] == ' ' || s[q] == '\t')) {
              q++;
            }
            if (q < s.length && s[q] == ',') {
              tokVal = null;
              tokParam = false;
              tokParamIndex = null;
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
      final idx = tokParamIndex;
      if (idx == null || idx < 0 || idx >= params.length) {
        throw FormatException(
          'LIMIT with a bound parameter is not supported through the bridge; use a literal limit of at most $kMaxBridgeRows',
        );
      }
      final raw = params[idx];
      final val = raw is int ? raw : int.tryParse(raw.toString());
      final clamped = (val == null || val < 0 || val > cap) ? cap : val;
      final newSql =
          '${s.substring(0, tokStart)} $clamped${s.substring(tokEnd!)}'
              .replaceAll('  ', ' ');
      final newParams = [...params]..removeAt(idx);
      return (sql: newSql, params: newParams);
    }
    if (tokVal != null && tokStart != null && (tokVal! < 0 || tokVal! > cap)) {
      return (
        sql: '${s.substring(0, tokStart)} $cap${s.substring(tokEnd!)}'
            .replaceAll('  ', ' '),
        params: params,
      );
    }
    return (sql: s, params: params);
  }
  if (offsetStart != null) {
    return (
      sql:
          '${s.substring(0, offsetStart)}LIMIT $cap ${s.substring(offsetStart)}',
      params: params,
    );
  }
  return (sql: '$s LIMIT $cap', params: params);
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
