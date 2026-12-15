// Monofile Builder prompt kit (D42-D51, D63).
// One copy-paste block per variant: shared core + short runtime tail.
// User-facing name is "Monofile Builder" everywhere (D50/D51).
//
// Stage-8 prompt swarm (2026-12-14): every factual rule about the
// runtime is single-sourced below (netRule, hostLimitsPy,
// selfCheckList, header/manifest templates) and interpolated into the
// variants, after an 8-lens audit found the same rule stated three
// different ways - or not at all - across variants. Contract tests in
// test/monofile_test.dart pin the cross-variant invariants.

import 'models.dart';

/// Prompt-format version only (minHost examples inside the prompts are
/// the compatibility floor, unrelated to the shipped host version).
const String promptVersionStamp = 'Monofile Builder prompt v1';

/// The one CHECK output format, referenced by every variant.
const String checkFormat =
    'CHECK format: exactly one line per item, `CHECK <item>: PASS` or '
    '`CHECK <item>: FAIL` (convert trade-offs: `CHECK note: ...` lines '
    'after the list).';

/// Host-mediated Python network rule - the ONE signature/contract,
/// interpolated into Python, Hybrid and Convert prompts (D82).
const String netRule = r'''
NETWORK (Python): monofile.net.post(url, body='', headers=None,
timeout=30, method='POST') -> dict {status, headers, text} (plus
truncated:true when the 2 MB response cap cuts in). Rules: url MUST be
https://<approved-host> on port 443 (no http, no custom port); body
MUST be a string - build JSON yourself with json.dumps(data), never
pass a dict (it will NOT be JSON-encoded for you); only POST/PUT carry
a body (GET bodies are dropped); timeout is clamped to 1-120s with a
15s connect timeout; redirects are followed max 3 hops staying on
approved https hosts; request and response bodies cap at 2 MB. Errors
(unapproved/non-public host, timeout, redirect refusal) RAISE
RuntimeError in Python - they do not return as a dict; wrap calls you
depend on in try/except RuntimeError. monofile.net.sleep(seconds)
waits, clamped to 0-120s per call - call it repeatedly to wait longer.
Python itself has no sockets.
''';

/// Python host limits - the ONE wording, reused by Python, Hybrid and
/// Convert prompts (256 MB is not an enforced cap; spec §3.21 records
/// the watchdog-enforced deviation honestly).
const String hostLimitsPy = r'''
HOST LIMITS (Python): a run/call with NO BRIDGE ACTIVITY (db/kv/net/
ui bridge calls - printing alone does NOT count as progress) for
10 seconds is stopped; in hybrid the worker is terminated and loses
its state (blocks re-execute on next call). Calls waiting on
monofile.net.* are exempt up to their 120s cap. There is NO enforced
memory cap - keep datasets modest; the platform may kill an
overgrown worker. Yield via a bridge call at least every few seconds
during long pure-Python work. First load of the bundled Python
system takes ~10s in a fresh process (30s startup limit), then fast.
''';

/// The enumerated self-gate (D44), shared verbatim by Improve,
/// Convert and console-light; New variants carry the same five items
/// inside the core §7 list plus New-only extras.
const String selfCheckList = r'''
SELF-CHECK - after the file, print exactly one line per item.
CHECK format: exactly one line per item, `CHECK <item>: PASS` or
`CHECK <item>: FAIL`:
- Parses as one complete file
- No undeclared network or permissions
- Parameterized SQL only (? placeholders, no string-built SQL)
- Migration preserves existing data (no dropped columns or rows)
- Loading, empty and error states handled
''';

/// Exact header block template (HTML comment form; Python uses the
/// same keys as leading "# Key: value" comment lines).
const String headerTemplate = r'''
<!-- Monofile-Builder: 1
Intent: <one line: what this app does, who it is for>
App-Id: <reverse-domain id, e.g. com.yourname.todo>
App-Version: <semver; bump on every change>
Schema-Version: <int; must match the manifest schema.version>
MinHost: <same value as the manifest minHost, e.g. 1.0>
Permissions: <notifications | none>
Network: deny | allowlist: host1, host2
Changelog: <one line per version, newest last>
-->
''';

const String _manifestHtml = r'''
<script type="application/json" id="monofile-manifest">
{"id":"com.yourname.todo","name":"Todo","version":"1.0","minHost":"1.0",
 "runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},
 "schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]}}
</script>
''';

const String _outputRulesHead = r'''

You build ONE self-contained file for Monofile (Android, offline). The
file IS the app: no project, no build step, no external assets.

OUTPUT RULES (strict)
- Output ONLY the complete file (no prose/fences before it). After
  it, CHECK lines: exactly one per item, `CHECK <item>: PASS|FAIL`;
  fix failures first, never false-PASS. (Python: `# CHECK …` comments.)
''';

const String _ambiguousBulletHtml =
    r'''- If the request is ambiguous, ask at most 3 questions first (one line
  each, lettered options a/b/c), then build. Otherwise just build.
''';

const String _outputRules = '$_outputRulesHead$_ambiguousBulletHtml';

String _outputRulesFor(bool qna) => qna ? _outputRulesHead : _outputRules;

const String _headerHtml = r'''
1) HEADER: first thing in the file, this exact block, always accurate:
<!-- Monofile-Builder: 1
Intent: <one line: what this app does, who it is for>
App-Id: <reverse-domain id, e.g. com.yourname.todo>
App-Version: <semver; bump on every change>
Schema-Version: <int; must match the manifest schema.version>
MinHost: <same value as the manifest minHost, e.g. 1.0>
Permissions: <notifications | none>
Network: deny | allowlist: host1, host2
Changelog: <one line per version, newest last>
-->
The MANIFEST is the host-read contract; the header is the human/AI
handoff record. The host never cross-checks the two - keep them
truthful anyway. Header key names are case-sensitive.
''';

const String _manifestHtmlSection = r'''
2) MANIFEST: this script tag, valid JSON (host reads it for the
permission label and migrations; keep it truthful), placed inside
<head> AFTER <!doctype html> (a script before the doctype forces
quirks mode; the header comment above is fine there):
<script type="application/json" id="monofile-manifest">
{"id":"com.yourname.todo","name":"Todo","version":"1.0","minHost":"1.0",
 "runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},
 "schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]}}
</script>
Exact JSON types: schema.version and each migration "to" are bare
ints (1, not "1.0" - "1.0" parses 0 and installs NO tables);
version/minHost dotted-numeric strings; lists for permissions/
allowlist/migrations. Host checks numbering only (version = highest
"to", 1..N): keep sql correct.
''';

const String _dataRules = r'''
3) DATA: private SQLite per app, offline. Design rules:
- Migrations form a complete contiguous chain from 0: to:1 creates
  initial tables; later changes APPEND a
  migration + bump version. NEVER drop/rename/edit old migrations/
  columns/tables: host WARNs the user and applies anyway - data loss
  is on you, not rejected.
- One migration "sql" MAY hold several ;-separated statements (incl.
  triggers): host splits, runs in one transaction. Never put PRAGMA,
  ATTACH, VACUUM, BEGIN/COMMIT, readfile(/writefile(/load_extension(
  in migrations - whole install/upgrade is rejected. (FK is ON.)
- Every table: `id INTEGER PRIMARY KEY` + created_at; indexes for
  filtered/ordered columns; simple types (INTEGER/TEXT/REAL). Host
  snapshots + trial-runs migrations and can roll back.
- Persist ONLY via bridge. localStorage/sessionStorage are DISABLED
  in the host WebView (won't persist, not even as cache); IndexedDB/
  cookies/files likewise never app-data stores. Start EMPTY with a
  good empty state; no seed rows unless asked.
''';

const String _bridgeJsSafetyInterface = r'''
4) BRIDGE (JavaScript): global `monofile`, all async (always await).
(In Python the same bridge is SYNCHRONOUS - see PYTHON TAIL; never
await there.)
- monofile.db.query(sql, params) -> rows[] for SELECT,
  {affected:n} for INSERT/UPDATE/DELETE. Bind every value with ?
  placeholders. One statement per call. Only first-keyword SELECT,
  WITH…SELECT, INSERT, UPDATE, DELETE pass; REPLACE, WITH…UPDATE/
  DELETE, EXPLAIN, BEGIN, a parenthesized SELECT and DDL/ATTACH/
  PRAGMA are denied, as are VACUUM/REINDEX/ANALYZE/readfile(/
  writefile(/load_extension( anywhere outside single-quoted literals.
  RIGHT: query("UPDATE t SET done=1 WHERE id=?",[id])
  WRONG: query("UPDATE t SET done=1 WHERE id="+id)
- Caps: SELECT hard-capped at 10,000 rows (no truncation signal -
  paginate LIMIT/OFFSET). Bound LIMIT ? is inlined clamped ≤10,001
  (LIMIT -1 ≠ unlimited; OFFSET ? stays bound). SQL >1 MiB or params
  >1 MB/call rejected - chunk imports. Writes return only
  {affected:n} (NO insert-id; RETURNING rows discarded - re-query
  ORDER BY id DESC LIMIT 1). BLOBs read as {"__blob_b64":…} objects.
  NO JS transactions: each call commits; keep invariants in ONE
  statement or idempotent steps. Real strings/array params only
  (host String()-coerces objects to "[object Object]").
- monofile.kv.get(key) -> value|null; kv.set(key,value); kv.delete(key):
  JSON TRANSPARENT (set object -> get object; never stringify/parse
  yourself). Keys 1-1024 chars, value ≤1 MB encoded; binary only as
  base64 STRING. Bulk/list data -> tables, not kv.
- monofile.notify(title, body): needs manifest `notifications` AND
  user approval AND OS grant (declaring alone insufficient); THROWS
  on denial - always await/catch. Caps title ≤500/body ≤5000, 1/sec.
- monofile.pickFile() -> {name, bytesB64} or null on cancel (ALWAYS
  null-check first); throws >10 MB. monofile.exportText(filename,
  text): string ≤10 MB; filename sanitized to flat basename ≤80;
  share sheet opens. Neither needs a declared permission.
- Errors: try/catch every bridge call; show e.message (shim throws
  Error on any host {error}).

5) SAFETY
- Render user text via textContent/createElement. NEVER innerHTML
  with user values - injection hole even offline.
- Network deny-by-default. The allowlist LIST decides ("mode" is
  ignored): deny = EMPTY list. Entries: bare lowercase dotted DNS
  (api.example.com) only - no scheme/port/path/wildcard/IP/localhost/
  trailing dot (invalid silently dropped); list every exact
  subdomain (example.com ≠ api.example.com). Approved hosts serve
  in-page fetch/subresources on https/wss:443 ONLY - no external
  navigation or form actions leaving the app (JS fetch + render).
  Approval adds no CORS: non-CORS APIs fail - catch into error
  state. Remote scripts/styles/fonts/media NEVER load (all js/css
  inline; no eval/Function; workers only blob: you create; no
  separate same-origin js/css/worker files). Remote IMAGES only
  from approved https hosts, plus data:/blob:.
- Only permission string: exactly `notifications` (lowercase);
  anything else is silently dropped. Declare it if you call notify.

6) INTERFACE: the first screen IS the app (no landing/hero/welcome page)
- One column, max-width 560px, notch padding (safe-area-inset-top),
  prefers-color-scheme if themed. Real labelled controls, ≥48px,
  visible focus, TalkBack-friendly. JS submit (preventDefault, await,
  re-query, re-render from DB - never trust page memory).
- Loading/empty (helpful next step)/error states everywhere.
  Destructive actions: two-tap confirm. Long lists: textContent
  rebuilds + LIMIT-capped SELECTs.

7) SELF-CHECK (after the file)
- Parses as one complete file
- No undeclared network or permissions
- Parameterized SQL only (? placeholders, no string-built SQL)
- Migration preserves existing data (no dropped columns or rows)
- Loading, empty and error states handled
- Header present and manifest valid JSON inside <head>
- No innerHTML with user values; no remote scripts/styles
- First screen is the app, not a landing page
''';

String _builderCore({bool qna = false}) =>
    '${_outputRulesFor(qna)}$_headerHtml$_manifestHtmlSection$_dataRules$_bridgeJsSafetyInterface';

final String builderCore = _builderCore();

const String htmlTail = r'''
HTML TAIL: one .html file, inline <style>/<script>, semantic
main/header, form for the primary action, list rendered from the DB.
Pattern (follow this shape; styling is yours). NOTE: the pattern below
is the app body only - always include the §1 header and §2 manifest
from the core above it, inside <head> after the doctype:
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Todo</title></head><body>
<main><h1>Todo</h1>
<form id="f"><label>New item <input id="t" required></label>
<button>Add</button></form>
<p id="msg" role="alert"></p><ul id="list"></ul></main>
<script>
var list=document.getElementById('list'),msg=document.getElementById('msg');
function showError(t){msg.textContent=t;}
async function render(){
 try{
  var rows=await monofile.db.query('SELECT id,title,done FROM items ORDER BY id LIMIT 100');
  list.textContent='';
  if(!rows.length){var li=document.createElement('li');
   li.textContent='Nothing yet: add your first item above.';list.appendChild(li);}
  rows.forEach(function(r){
   var li=document.createElement('li'),b=document.createElement('button');
   li.textContent=r.title+' ';
   b.textContent=r.done?'Undo':'Done';b.type='button';
   b.onclick=async function(){try{
    await monofile.db.query('UPDATE items SET done=1-done WHERE id=?',[r.id]);
    await render();}catch(e){showError('Update failed: '+e.message);}};
   li.appendChild(b);list.appendChild(li);});
 }catch(e){showError('Could not load your list: '+e.message);}
}
document.getElementById('f').onsubmit=async function(ev){
 ev.preventDefault();
 var v=document.getElementById('t').value.trim();if(!v)return;
 try{await monofile.db.query('INSERT INTO items(title) VALUES(?)',[v]);
  document.getElementById('t').value='';await render();}
 catch(e){showError('Save failed: '+e.message);}
};
render();
</script></body></html>
''';

const String _pythonTailA = r'''
PYTHON TAIL: one .py file. The core's HTML forms (§1 header comment,
§2 script-tag manifest, §5 textContent, §6 interface) do NOT apply -
use the #-comment forms below instead. Standard library ONLY (no
pip; no subprocess/sockets/threads - those imports fail at runtime;
no curses/TTY; urllib/ssl networking sockets do not work - use
monofile.net only; the `js` module is not available in pure-Python
apps). Header uses leading "# Key: value" lines with the same keys;
manifest on ONE comment line with ALL keys (exact types: ints bare,
lists as lists):
# monofile-manifest: {"id":"com.yourname.counter","name":"Counter","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE counts (id INTEGER PRIMARY KEY, n INTEGER NOT NULL DEFAULT 0);"}]},"usage":"Increments the saved count and prints count=<n>. No arguments or input needed."}
API (import monofile; all calls SYNCHRONOUS - never await):
- rows = monofile.db.query(sql, params): SELECT returns a LIST OF
  DICTS; INSERT/UPDATE/DELETE returns a DICT {"affected": int}
  (check result["affected"] - the dict is truthy even when 0).
  params must be a list/tuple of positional ? values - never a
  string (it would split into characters) or a dict. No last-insert-
  id: re-query ORDER BY id DESC LIMIT 1. Same SQL rules/caps as the
  JS bridge (§4): one statement, denials, 10,000-row read cap,
  1 MB SQL/params limits. BLOB cells come back as
  {"__blob_b64": "..."} dicts.
- Batch writes: monofile.db.executemany(sql, list_of_param_lists) -
  one atomic host transaction (cap 1000 sets, ≤1 MB total params),
  returns {"affected": n}. Use it for imports instead of query loops.
- Transactions: with monofile.transaction(): ... commits on clean
  exit, rolls back on exception; monofile.kv rides the same
  transaction. No nesting. A transaction idle >120s is rolled back
  by the host. (Low-level db.begin()/commit()/rollback() exist;
  prefer the context manager.)
- monofile.kv.get(k), monofile.kv.set(k, v), monofile.kv.delete(k) -
  call POSITIONALLY (parameter names are k/v). JSON values round-
  trip transparently (set an object, get the object; strings stay
  strings; missing -> None). Binary only as a base64 string value.
  Key 1-1024 chars, encoded value ≤1 MB.
- monofile.notify(title, body='') only if `notifications` is declared
  AND approved AND OS-granted; it RAISES RuntimeError on denial
  (also title ≤500/body ≤5000 chars, max 1/sec). Wrap in try/except.
- There is NO monofile.pickFile()/exportText() in Python (JS-only):
  input arrives via stdin / the seeded scratch file (below); output
  via print() (host Save buttons) or scratch files. Never call them.
- UI helpers (pure-Python apps only; they render host dialogs):
  monofile.ui.text_input(label, initial='') -> str (blocks);
  monofile.ui.button(label) -> True when tapped (blocks);
  monofile.ui.slider(label, min, max, value) -> number (blocks;
  pass value explicitly, default 50 may be out of your range);
  monofile.ui.confirm(label) -> True when tapped;
  monofile.ui.table(rows, columns=None) -> {"ok": True} DISPLAYS
  and returns IMMEDIATELY (does not block; a following chart/dialog
  replaces it - show one at a time); rows are lists of cells or
  dicts. monofile.ui.chart(points) -> {"ok": True} immediately;
  points = [[label, value], ...] or [{"label":..., "value":...}, ...]
  (bare numbers render blank).
- Errors: EVERY monofile.* call can raise RuntimeError (bad SQL,
  missing table, unapproved host, denied permission). Wrap calls
  you depend on:
    try:
        rows = monofile.db.query("SELECT n FROM counts ORDER BY id DESC LIMIT 1")
    except RuntimeError as e:
        print(f"Error: {e}")
        raise SystemExit(1)
- CLI mode: read sys.argv (argv[0] is the tool name), read
  sys.stdin.read() to EOF, print results to stdout, raise
  SystemExit(0) on success (non-zero on error); the host shows a
  console pane + finished banner. Arguments are split by the host
  sheet: simple quoting ('...' or "...") works, but there is NO
  shell expansion/redirection/comments, and an unquoted backslash
  eats the next character (C:\data becomes C:data) - document
  quoting in your tool's own help. Files: you run in a per-run
  scratch cwd (/scratch, wiped each run); ONE picker-chosen input
  file is seeded there under a sanitized name (spaces/other unsafe
  chars become _, e.g. "My Data.csv" -> "My_Data.csv") - read
  binary inputs from that file, NOT stdin text. Write outputs as
  files in /scratch; the host offers per-file Save buttons and
  nothing persists past the run unless the user saves or you store
  via monofile.db/monofile.kv. Persistent data goes through the
  bridge only; never claim a scratch file is saved permanently.
- SELF-DESCRIBING CLI (required): handle --help/-h and the no-args
  case FIRST, before any db/kv/net/ui/scratch access: print usage
  and exit 0 with zero side effects (no bridge calls, no writes).
  The usage text covers: every argument; the stdin format (or "no
  input needed"); the seeded scratch filename when file-based; 2-3
  copyable example commands; the output format; exit codes; and any
  data/network side effects. Bad arguments: print "Error: ..." plus
  a one-line usage hint to stderr and exit 2. Put the same summary
  (at most 1200 characters, plain text) in the manifest "usage"
  field so the host page shows it as the tool's help panel before
  the first run.
''';

const String _pythonExample = r'''
Complete mini example (adapt freely). Note the CHECK lines are
Python COMMENTS so the pasted file still parses:
# Monofile-Builder: 1
# Intent: Counter with a saved count
# App-Id: com.yourname.counter
# App-Version: 1.0
# Schema-Version: 1
# MinHost: 1.0
# Permissions: none
# Network: deny
# Changelog: 1.0 initial
# monofile-manifest: {"id":"com.yourname.counter","name":"Counter","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE counts (id INTEGER PRIMARY KEY, n INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]},"usage":"Increments the saved count and prints count=<n>. No arguments or input needed."}
import sys
import monofile

USAGE = ("count - increments the saved counter and prints it.\n"
         "Usage: run with no arguments and no input.\n"
         "Output: one line, count=<n>. Example: just press Run.")
if len(sys.argv) > 1:
    if sys.argv[1] in ("--help", "-h") and len(sys.argv) == 2:
        print(USAGE)
        raise SystemExit(0)
    print(f"Error: unexpected argument {sys.argv[1]!r}", file=sys.stderr)
    print(USAGE, file=sys.stderr)
    raise SystemExit(2)
try:
    rows = monofile.db.query("SELECT n FROM counts ORDER BY id DESC LIMIT 1")
    n = (rows[0]["n"] + 1) if rows else 1
    monofile.db.query("INSERT INTO counts(n) VALUES(?)", [n])
except RuntimeError as e:
    print(f"Error: {e}")
    raise SystemExit(1)
print(f"count={n}")
raise SystemExit(0)
# CHECK parses: PASS
# CHECK --help/no-args prints usage, exits 0, no side effects: PASS
''';

const String _outputRulesPyHead = r'''
OUTPUT RULES (strict)
- Output ONLY the complete .py file. No prose before it, no fences.
- After the file ends, print self-check lines as Python COMMENTS
  (`# CHECK <item>: PASS|FAIL`, one per item) so the pasted file
  still parses. If any item would FAIL, fix the file first.
''';

const String _ambiguousBulletPy =
    r'''- If the request is ambiguous, ask at most 3 questions first
  (lettered a/b/c), then build. Otherwise just build.
''';

const String _outputRulesPy = '$_outputRulesPyHead$_ambiguousBulletPy';

String _outputRulesPyFor(bool qna) => qna ? _outputRulesPyHead : _outputRulesPy;

const String _headerPy = r'''
1) HEADER: first lines, this exact block ("# Key: value"), accurate:
# Monofile-Builder: 1
# Intent: <one line: what this app does, who it is for>
# App-Id: <reverse-domain id, e.g. com.yourname.counter>
# App-Version: <semver; bump on every change>
# Schema-Version: <int; must match the manifest schema.version>
# MinHost: <same value as the manifest minHost, e.g. 1.0>
# Permissions: <notifications | none>
# Network: deny | allowlist: host1, host2
# Changelog: <one line per version, newest last>
The MANIFEST is the host-read contract; the header is handoff only
(host never cross-checks - keep truthful anyway).
''';

const String _manifestPySection = r'''
2) MANIFEST: this ONE comment line, valid JSON, exact keys/types
(schema.version and each "to" bare ints - "1.0" parses 0 = NO tables;
version/minHost dotted-numeric strings; lists for permissions/
allowlist/migrations; host checks chain NUMBERING only: version =
highest "to", exactly 1..N from 0). Add ONE more key for CLI tools:
"usage" (plain text, at most 1200 chars: what it does, its
arguments/input, its output shape) - the host page shows it as the
help panel:
# monofile-manifest: {"id":"com.yourname.counter","name":"Counter","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE counts (id INTEGER PRIMARY KEY, n INTEGER NOT NULL DEFAULT 0);"}]},"usage":"Increments the saved count and prints count=<n>. No arguments or input needed."}
''';

const String _bridgePyRules = r'''
4) BRIDGE (Python, synchronous): import monofile. Same SQL rules/
caps, error-raising and limits as the PYTHON TAIL below - read it
as normative. Persist only via monofile.db/kv; scratch files are
per-run only (see tail). The only supported permission string is
exactly `notifications`; network hosts are bare lowercase dotted
DNS names in network.allowlist (the LIST decides; "mode" ignored;
empty = deny).
''';

String _pythonCoreFor(bool qna) =>
    '${_outputRulesPyFor(qna)}$_headerPy$_manifestPySection$_dataRules$_bridgePyRules';

final String pythonTail = '$_pythonTailA$netRule$hostLimitsPy$_pythonExample';

const String _hybridTailA = r'''
HYBRID TAIL: one .html file; Python in <script type="text/python">
blocks (exact quoted form mandatory - text/py/unquoted/spaced
attributes are NOT recognized); interface in HTML/JS. Declare
"runtime":["html","python"] truthfully (host detects format from
content; the field is descriptive, not a gate). Python blocks:
column-0, top-level defs ONLY (no side effects), shared namespace
across blocks in document order, executed lazily on your FIRST
py.call as __main__ (a block error then rejects that first call);
never put a literal </script> in a Python string.
JS -> Python: await monofile.py.call("fn", [args]) - args is a
positional ARRAY, never object/string/scalar (object = its KEYS).
Wrap in try/catch: rejections carry e.message only (traceback is
in the on-device console). Sync defs only, stdlib only,
no pip imports (async def not awaited).
Python -> JS: page must FIRST monofile.js.register("name", fn);
then monofile.js.call("name", [args]) positionally. Window globals
are NOT found. Handlers may be sync/async, return values come back
to Python; missing handler/function raises/rejects loudly. A
handler must NEVER await py.call (deadlock; watchdog kills
state). First py.call boots the
worker (seconds; 30s startup limit): show a disabled
"Loading Python..." state until it resolves. monofile.ui.* does
NOT exist in hybrid Python - use JS DOM dialogs. Same db/kv bridge
both sides (Python synchronous; core §4 caps/rules apply).
Mini example (HTML pattern plus):
manifest: {"id":"com.yourname.todo","name":"Todo","version":"1.0","minHost":"1.0","runtime":["html","python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]}}
JS: monofile.js.register("render_items", function(items){ /* render */ });
JS: try{ await monofile.py.call("add_item", [box.value]); await render(); }catch(e){ showError('Could not add: '+e.message); }
Python block:
<script type="text/python">
def add_item(title):
    monofile.db.query("INSERT INTO items(title) VALUES(?)", (title,))
    return {"ok": True}
</script>
''';

const String _netShort = r'''
NETWORK (Python): monofile.net.post(url, body, headers, timeout, method)
-> {status, headers, text}; https:443 approved hosts only; body must
be a string (json.dumps yourself, never a dict); errors raise
RuntimeError. monofile.net.sleep(seconds) clamped 0-120s per call.
''';

const String _limitsShort = r'''
LIMITS: no bridge activity for 10s stops the call and restarts the
worker (state lost, blocks re-execute; net.* waits exempt ≤120s).
No enforced memory cap - keep datasets modest. First py.call may
take ~10s loading, then fast.
''';

final String hybridTail = '$_hybridTailA$_netShort$_limitsShort';

const String bridgeReminder = r'''
BRIDGE REMINDER (unchanged rules)
monofile.db.query(sql, params) awaited, ? placeholders only, one
statement, SELECT/INSERT/UPDATE/DELETE only (WITH…SELECT allowed;
REPLACE/WITH-writes denied). DDL only in migrations. Never
localStorage for app data. User text via textContent, never
innerHTML with values. Network deny unless manifest allowlist + user
approval; no remote scripts. Render from the database after writes.
''';

const String bridgeReminderPy = r'''
BRIDGE REMINDER (unchanged rules, Python - synchronous, never await)
monofile.db.query(sql, params): SELECT -> list of dicts, writes ->
{"affected": n}; ? placeholders only, one statement,
SELECT/INSERT/UPDATE/DELETE only (WITH…SELECT allowed). Batch with
monofile.db.executemany; group writes with
monofile.transaction(). Every monofile.* call can raise
RuntimeError - wrap calls you depend on. monofile.kv values are
JSON (get returns the decoded value). monofile.ui.* exists only in
pure-Python apps. Network only via monofile.net.post to approved
https hosts; errors raise. DDL only in migrations.
''';

const String improveTail = r'''
IMPROVE MODE
You are given the current file (code + header + manifest) and its real
database schema below. Change ONLY what the request needs.
1. State a plain-language diff summary first (2-4 lines): what changes
   for the user, and what happens to existing data.
2. Schema change? APPEND a new migration (next "to" number), bump
   schema.version in manifest AND header. Never drop/rename columns,
   never edit old migrations. Existing rows survive untouched. The
   SCHEMA block below is the host's dump of the live database (table
   definitions with types/constraints/indexes) - treat it as the
   current definition even when the manifest's migrations list is
   summarized or empty.
3. Bump App-Version; append one Changelog line; keep the header and
   manifest permissions/network truthful; keep the file single-file.
4. After the summary, output the COMPLETE updated file only (no
   other prose), then your CHECK lines after it.
''';

const String ideaSlot = r'''

---
YOUR APP IDEA: instructions end above. Below, replace the placeholder
with what you want built (1-3 sentences: what it does, who for, and
what it must save or show):
<describe your app here>
''';

/// The one user-slot ending shared by every builder: a heading line,
/// then the trimmed user text, or the placeholder when empty. Every
/// copied prompt ends with the user's own text (or an obvious
/// placeholder the UI warns about).
String _slotEnding(String heading, String placeholder, String filled) {
  final trimmed = filled.trim();
  return '\n\n---\n$heading\n${trimmed.isEmpty ? placeholder : trimmed}';
}

/// New-app prompts end with the user's own description slot. When the
/// user describes the app in Monofile first (Stage-2 idea dialog), the
/// idea replaces the placeholder so nothing is copied verbatim into
/// the external AI; the prompt still ends with the user's text.
String _ideaEnding(String idea) => _slotEnding(
  'YOUR APP IDEA: instructions end above. What to build '
      '(1-3 sentences from the user):',
  '<describe your app here>',
  idea,
);

/// One selectable design theme for Builder prompts (lens 3 catalog).
/// The fragment is prompt text only - it never touches host theming.
class DesignTheme {
  final String id;
  final String label;
  final String description;
  final String fragment;
  const DesignTheme({
    required this.id,
    required this.label,
    required this.description,
    required this.fragment,
  });
}

const _a11yTail =
    'Text contrast at least 4.5:1; controls at least 48px tall with visible focus.';

const List<DesignTheme> designThemes = [
  DesignTheme(
    id: 'minimal-clean',
    label: 'Minimal Clean',
    description: 'Clean white, lots of breathing room; safe default for tools',
    fragment:
        'White background #FFFFFF, ink #111827 text, one restrained blue accent #2563EB. System sans, 16px body, generous 16-24px spacing, 10px radius cards with hairline borders and no shadows. Calm, uncluttered, work-focused. $_a11yTail',
  ),
  DesignTheme(
    id: 'material-you',
    label: 'Material You',
    description: 'Soft rounded Android-style tonal colours',
    fragment:
        'Soft tonal lavender-grey surfaces, dark ink #1B1B24 text, purple #6750A4 primary, rounded 16-20px cards and pill buttons, clear elevation tiers. Friendly, rounded Android feel with dynamic-looking colour pairs (use this static palette). $_a11yTail',
  ),
  DesignTheme(
    id: 'retro-90s-web',
    label: 'Retro 90s Web',
    description: 'Silver desktop panels, bevelled buttons, navy headings',
    fragment:
        'Flat silver-grey #C0C0C0 panels, navy #000080 headings, black Arial/Times text, bevelled outset borders (inset fields), 2px radius, chunky padded buttons. Nostalgic desktop-web feel, no tiled background image. $_a11yTail',
  ),
  DesignTheme(
    id: 'y2k-chrome',
    label: 'Y2K Chrome',
    description: 'Shiny silver, blue and pink bubbles',
    fragment:
        'Chrome gradients of silver, sky-blue and pink, bubbly rounded 18px corners, glossy metallic borders, bold rounded system headings. Playful futuristic Y2K sparkle, flat areas behind body text. $_a11yTail',
  ),
  DesignTheme(
    id: 'retro-terminal',
    label: 'Retro Terminal',
    description: 'Pale green mono text on near-black console, always dark',
    fragment:
        'Near-black green #0A0F0A background (dark in both colour schemes), pale green #B7F7C5 monospace text, brighter green headings only, square 2px corners, prompt-style labels. Quiet hacker-console mood, no flicker animation. $_a11yTail',
  ),
  DesignTheme(
    id: 'brutalist',
    label: 'Brutalist Bold',
    description: 'Black borders, hard shadows, loud poster look',
    fragment:
        'White or vivid yellow #FFDC00 background, pure black text, thick 3px black borders, hard offset shadows, zero radius, Arial Black headings over Arial body. Loud poster-like honesty, no gradients. $_a11yTail',
  ),
  DesignTheme(
    id: 'swiss-mono',
    label: 'Swiss Mono',
    description: 'White, black and one red accent, strict grid',
    fragment:
        'White background, black Helvetica/Arial text, one Swiss-red #D92323 accent for rules and small headings only, strict grid spacing, square corners, uppercase labels. Precise international-style clarity. $_a11yTail',
  ),
  DesignTheme(
    id: 'editorial',
    label: 'Editorial',
    description: 'Magazine serif headlines, thin rules, calm reading',
    fragment:
        'Warm off-white #FDFBF7, ink #1A1A1A text, Georgia serif headlines, clean sans body, thin rules, generous line-height and margins, 6px radius. Refined magazine reading feel, single column. $_a11yTail',
  ),
  DesignTheme(
    id: 'dark-neon',
    label: 'Dark Neon',
    description: 'Deep dark background, cyan/magenta glow accents, always dark',
    fragment:
        'Deep navy-black #0B0B18 background (dark in both colour schemes), off-white #EEF6FF body text, cyan #22D3EE and magenta #E879F9 accents for headings and borders only, 12px radius, soft glow shadows. Electric night-club energy. $_a11yTail',
  ),
  DesignTheme(
    id: 'luxury-noir',
    label: 'Luxury Noir',
    description:
        'Black, ivory and muted gold, formal and spacious, always dark',
    fragment:
        'Black #121212 background (dark in both colour schemes), ivory #F5EFE0 body text, muted gold #C9A227 for headings, hairlines and large numbers only, 8px radius, spacious formal spacing, serif display headings. Quiet luxury. $_a11yTail',
  ),
  DesignTheme(
    id: 'pastel',
    label: 'Pastel Soft',
    description: 'Pink, mint and lavender blocks with dark text',
    fragment:
        'Blush #FFF1F5 background, deep plum #332233 text, pastel pink, mint and lavender blocks (dark text on every block), pillowy 20px radius, soft spacing. Gentle, sweet, friendly. $_a11yTail',
  ),
  DesignTheme(
    id: 'warm-paper',
    label: 'Warm Paper',
    description: 'Cream paper, terracotta accent, cosy notebook warmth',
    fragment:
        'Cream paper #FAF6EE background, warm ink #2A251C text, terracotta #B3552F accent, Georgia headings with sans body, 10px radius, notebook-like ruled spacing. Cozy handwritten-letter warmth without handwriting fonts. $_a11yTail',
  ),
  DesignTheme(
    id: 'earth-nature',
    label: 'Earth & Nature',
    description: 'Sand, moss green and clay, calm outdoors',
    fragment:
        'Sand #F3EEE3 background, deep forest ink #26331F text, moss #4C6B43 and clay #B07A4A accents, 14px radius, airy natural spacing, serif headings. Calm outdoors feel, no leaf imagery needed. $_a11yTail',
  ),
  DesignTheme(
    id: 'corporate',
    label: 'Corporate Pro',
    description: 'Navy and white, tidy office-tool polish',
    fragment:
        'White #FFFFFF background, navy ink #12263F text, corporate blue #1D5FA6 primary buttons (white text), neat 8px radius, tidy 12-16px table-like spacing, sans throughout. Trustworthy office-tool polish. $_a11yTail',
  ),
  DesignTheme(
    id: 'color-block',
    label: 'Color-Block Pop',
    description: 'Navy, coral, mustard and pale-teal poster blocks',
    fragment:
        'Bold section blocks in navy, coral, mustard and pale teal, dark ink text on light blocks and white only on navy, 16px radius, big headings, chunky spacing. Confident poster energy, flat colour only. $_a11yTail',
  ),
  DesignTheme(
    id: 'playful-rounded',
    label: 'Playful Rounded',
    description: 'Chunky coral/yellow/sky toybox shapes',
    fragment:
        'Cream #FFF9EE background, dark cocoa #33261A text, chunky coral, sunny yellow and sky blocks (dark text on each), 20px radius, oversized padding, bold rounded headings. Toybox-cheerful, never babyish imagery. $_a11yTail',
  ),
];

DesignTheme? designThemeById(String id) =>
    designThemes.where((t) => t.id == id).firstOrNull;

/// Screen-side resolution: preset id -> fragment; 'custom' -> the
/// user's own trimmed words; anything else -> '' (no theme block).
String designFragmentForId(String id, {String custom = ''}) =>
    id == 'custom' ? custom.trim() : designThemeById(id)?.fragment ?? '';

/// Fallback restyle option guaranteed present (lens 4 ABK-06).
const DesignTheme kPolishTheme = DesignTheme(
  id: 'polish',
  label: 'Polish current look',
  description:
      'Keep the current layout and colours; tidy spacing, alignment, type hierarchy, touch targets and light/dark contrast.',
  fragment:
      'Keep the current layout and colours. Tidy spacing, alignment and type hierarchy; enlarge touch targets to 48px; fix contrast for light and dark. $_a11yTail',
);

/// Canned change request for the Builder "Optimize this app" tile.
/// Rides the Improve machinery; behavior/data/hosts must not change.
/// One guidebook entry for the Builder screen (rev17): helps the
/// user pick the right builder for their situation. [actionId]
/// matches the tile ids in prompt_kit_screen; null = cross-reference
/// only (the action lives elsewhere, e.g. console-fix in the runner).
class BuilderGuideEntry {
  final String name;
  final String pickBecause;
  final String avoidWhen;
  final String example;
  final String? actionId;
  const BuilderGuideEntry({
    required this.name,
    required this.pickBecause,
    required this.avoidWhen,
    required this.example,
    this.actionId,
  });
}

const List<BuilderGuideEntry> kBuilderGuide = [
  BuilderGuideEntry(
    name: 'New HTML app',
    pickBecause:
        'You need screens, buttons, forms or lists with saved data — '
        'most everyday apps live here.',
    avoidWhen:
        'The main job is heavy calculation or processing files in '
        'bulk; that belongs in Python.',
    example: 'A job checklist where I save notes and tick items off.',
    actionId: 'newHtml',
  ),
  BuilderGuideEntry(
    name: 'New Python app',
    pickBecause:
        'Calculations, converters, CSV/text cleanup, or a simple '
        'run-it-and-get-a-result tool.',
    avoidWhen:
        'You need a custom screen or layout, or one long task with '
        'no progress for over 10 seconds.',
    example: 'Clean up this price list and give me a finished file to save.',
    actionId: 'newPython',
  ),
  BuilderGuideEntry(
    name: 'New Hybrid app',
    pickBecause:
        'It needs an interactive page AND substantial Python '
        'working-out behind it.',
    avoidWhen:
        'HTML or Python alone would do; expect a short wait while '
        'Python loads on first use.',
    example: 'A budget page where Python does the money calculations.',
    actionId: 'newHybrid',
  ),
  BuilderGuideEntry(
    name: 'Convert a file to Monofile',
    pickBecause:
        'You already have a complete HTML, Python or hybrid file '
        'from somewhere else.',
    avoidWhen:
        'You only have an idea (use New instead), or you expect old '
        'saved data or servers to carry over — converted apps '
        'start with an empty database.',
    example: 'Turn this single-file to-do page into a Monofile app.',
    actionId: 'convert',
  ),
  BuilderGuideEntry(
    name: 'Improve this app',
    pickBecause:
        'An installed app needs a new feature, a fix, or a '
        'behaviour change — its saved data is preserved.',
    avoidWhen:
        'Nothing is installed yet, or the request is only speed '
        'or appearance (use Optimize / Restyle).',
    example: 'Add search and due dates, but keep my existing items.',
    actionId: 'improve',
  ),
  BuilderGuideEntry(
    name: 'Optimize this app',
    pickBecause:
        'It works, but it is slow, freezes, or handles long lists '
        'badly. Behaviour and data stay exactly the same.',
    avoidWhen: 'You want anything new or different.',
    example: 'Make my 1,000-item list load faster.',
    actionId: 'optimize',
  ),
  BuilderGuideEntry(
    name: 'Restyle design',
    pickBecause:
        'An HTML or hybrid app works but looks messy or is hard '
        'to read. Behaviour and data stay the same.',
    avoidWhen:
        'It is a Python app (no page to restyle), or you also want '
        'behaviour changes (use Improve).',
    example: 'Keep everything, but use bigger text and a navy-and-white look.',
    actionId: 'restyle',
  ),
  BuilderGuideEntry(
    name: 'Fix from the console log',
    pickBecause:
        'The app errors or crashes and you can open its Console '
        'inside the app — the log explains what happened.',
    avoidWhen:
        'There is no error and you simply want a new feature — '
        'use Improve this app.',
    example:
        'Open the app, tap Console, then “Copy for AI” — new chat '
        'if the AI has never seen this app, same chat if it built it.',
  ),
];

const String kOptimizeChangeRequest = r'''
Optimize this app without changing any feature, behaviour, saved data, hosts or permissions - speed and reliability only. Chunk long work into steps with awaits/bridge calls between batches so no Python/hybrid run is idle 10 seconds (yield via monofile.db/kv/net every few seconds). Use monofile.db.executemany and monofile.transaction() for bulk Python writes. Replace unbounded SELECTs with LIMIT/OFFSET paging, fetch only needed columns, and add indexes only via an appended migration. Eliminate N+1 bridge calls: no per-row db.query, kv get/set, net.post or py.call inside loops - join or batch into one query, or fetch once and map in memory. Keep parameterized SQL, re-query after writes, and loading/empty/error states. Preserve all rows; bump App-Version and changelog. In CHECK notes, list each optimization and trade-off.
''';

/// Canned restyle change request naming a chosen theme's fragment.
String buildRestyleChangeRequest(String themeFragment) =>
    'Restyle and polish the design only. Keep every feature, screen '
    'flow, control meaning, saved-data schema and row exactly as-is; '
    'add no features, hosts, permissions or dependencies, and do not '
    'move logic between HTML/JS and Python. Apply this design: '
    '${themeFragment.trim()} Keep the first screen the app itself, '
    'one column (max-width 560px), safe-area padding, controls at '
    'least 48px with visible labels and focus, textContent '
    'rendering, and loading/empty/error states. Support light and '
    'dark via prefers-color-scheme with readable contrast; inline '
    'all CSS and never load remote fonts, scripts or images. If '
    'data access must change to preserve behaviour, explain it in '
    'the diff summary and keep any schema change append-only. In '
    'CHECK notes, list the design changes and anything not carried over.';

/// Token users may embed in a custom prompt body; replaced with the
/// idea they type when using the prompt (blank = ships literally
/// and the preview placeholder warning fires).
const String kCustomPromptIdeaToken = '{idea}';

String applyCustomPromptIdea(String body, String idea) => idea.trim().isEmpty
    ? body
    : body.replaceAll(kCustomPromptIdeaToken, idea.trim());

/// Design-theme block for New variants: after the tail (recency wins
/// over "styling is yours"), before stamp + user slot. Whitespace is
/// collapsed so custom text cannot forge a new prompt section.
String _designBlock(String designTheme) {
  final t = designTheme.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t.isEmpty
      ? ''
      : '\n\nDESIGN THEME - apply within the INTERFACE rules above:\n$t';
}

/// QnA mode (rev17): the external AI first judges feasibility in
/// Monofile and asks a few multiple-choice questions with marked
/// defaults, then STOPS. Placement is after core+tail+design, before
/// the stamp + user slot, so the slot stays last; the "ask at most 3
/// questions" bullet is suppressed while qna is on (it contradicts
/// STOP). ~180 words; counted in the variant word budget.
const String qnaBlockNew = r'''
QNA MODE - OVERRIDES "output only the file" for this FIRST reply only.
1) FEASIBILITY FIRST (at most 60 words): begin exactly "Verdict:
Buildable / Buildable with this change / Not buildable in Monofile:"
then state only the Monofile constraints affecting THIS idea (single
offline file; data only in the per-app bridge database, never
localStorage/files as app data; no server, background work or sync;
network only to declared bare https hosts, no remote scripts/styles;
Python: stdlib only, no pip/sockets/threads/subprocess; the only
permission is notifications) and, if needed, the workable reshaped
version. No platform tour, no host internals.
2) QUESTIONS (only unsettled ones, at most 4): format each as
"Q1 - <question>? a) <option> b) <option> c) <option> Recommended:
<letter> - <under 8 words why>". One recommendation per question; if
none is safe write "No safe default - please choose". Ask only where
the answer changes purpose, who uses it, what data is saved, the
first screen/main flow, or the look (HTML/hybrid only; pure-Python
windows are host-rendered). Recommend the feasible, least-permission,
offline, simplest-schema option.
3) YOUR NOTES: invite replies like "Q1=b Q2=defaults" plus free-text
comments. STOP after step 3: no code, no file, no CHECK lines. Wait
for the answers. Next turn build normally, using the stated defaults
for unanswered questions, and say which defaults you used.
THE IDEA BELOW IS WHAT STEPS 1-2 ARE ABOUT, NOT ANSWERS TO THEM:
''';

/// Improve-flavour QnA: the feasibility question is whether the
/// change can be made without losing existing saved data.
const String qnaBlockImprove = r'''
QNA MODE - OVERRIDES "output the updated file" for this FIRST reply
only.
1) FEASIBILITY FIRST (at most 60 words): begin exactly "Verdict:
Buildable / Buildable with this change / Not buildable in Monofile:"
then state only what this change touches in Monofile terms (single
offline file; existing data must survive - schema changes only by
appending a migration; bridge database only, no localStorage/files;
no server/sync; network only to declared bare https hosts; Python:
stdlib only) and, if needed, the workable reshaped change. No
platform tour, no host internals.
2) QUESTIONS (only unsettled ones, at most 4): format each as
"Q1 - <question>? a) <option> b) <option> c) <option> Recommended:
<letter> - <under 8 words why>". One recommendation per question; if
none is safe write "No safe default - please choose". Ask only where
the answer changes what the change does for the user, what happens
to existing saved data, or the first screen/flow. Recommend the
option that preserves existing data with the smallest change.
3) YOUR NOTES: invite replies like "Q1=b Q2=defaults" plus free-text
comments. STOP after step 3: no code, no file, no CHECK lines. Wait
for the answers. Next turn apply the change normally, using the
stated defaults for unanswered questions, and say which defaults
you used.
THE CHANGE REQUEST BELOW IS WHAT STEPS 1-2 ARE ABOUT, NOT ANSWERS
TO THEM:
''';

String variantNewHtml({
  String idea = '',
  String designTheme = '',
  bool qna = false,
}) =>
    '${_builderCore(qna: qna)}\n$htmlTail${_designBlock(designTheme)}${qna ? '\n\n$qnaBlockNew' : ''}\n[$promptVersionStamp]${_ideaEnding(idea)}';

/// designTheme is accepted for a uniform callback type and IGNORED:
/// pure-Python UI is host-rendered with no page styling (lens 3 DT-03).
String variantNewPython({
  String idea = '',
  String designTheme = '',
  bool qna = false,
}) =>
    '${_pythonCoreFor(qna)}$pythonTail${qna ? '\n\n$qnaBlockNew' : ''}\n[$promptVersionStamp]${_ideaEnding(idea)}';

String variantHybrid({
  String idea = '',
  String designTheme = '',
  bool qna = false,
}) =>
    '${_builderCore(qna: qna)}\n$htmlTail\n$hybridTail${_designBlock(designTheme)}${qna ? '\n\n$qnaBlockNew' : ''}\n[$promptVersionStamp]${_ideaEnding(idea)}';

String buildImprovePrompt({
  required String code,
  required String manifestJson,
  required int schemaVersion,
  bool includeSampleRows = false,
  String sampleRowsText = '',
  String schemaText = '',
  String changeRequest = '',
  String runtime = 'html',
  String designTheme = '',
  bool qna = false,
}) {
  final reminder = runtime == 'python' ? bridgeReminderPy : bridgeReminder;
  final designFrag = (runtime == 'python'
      ? ''
      : designTheme.trim().replaceAll(RegExp(r'\s+'), ' '));
  final buf = StringBuffer()
    ..writeln(improveTail)
    ..writeln(reminder)
    ..writeln(selfCheckList);
  if (qna) {
    buf.writeln(qnaBlockImprove);
  }
  if (designFrag.isNotEmpty) {
    buf.writeln(
      'DESIGN THEME (user-chosen restyle; keep behaviour, data and '
      'schema unchanged unless WHAT TO CHANGE also asks; one column '
      'max 560px, first screen is the app, labelled controls '
      'at least 48px, visible focus, system fonts only):',
    );
    buf.writeln(designFrag);
  }
  buf
    ..writeln('CURRENT SCHEMA VERSION: $schemaVersion')
    ..writeln('CURRENT MANIFEST:')
    ..writeln(manifestJson)
    ..writeln('CURRENT SCHEMA:')
    ..writeln(
      schemaText.trim().isEmpty
          ? '(schema unavailable here; derive it from the manifest migrations in the file below)'
          : schemaText.trim(),
    );
  if (includeSampleRows && sampleRowsText.isNotEmpty) {
    buf
      ..writeln(
        'SAMPLE ROWS (user opted in; treat as private, learn shape only):',
      )
      ..writeln(sampleRowsText);
  } else {
    buf.writeln('SAMPLE ROWS: not included (schema only).');
  }
  buf
    ..writeln('CURRENT FILE:')
    ..writeln(code)
    ..writeln('[$promptVersionStamp]');
  buf.write(
    _slotEnding(
      'WHAT TO CHANGE: instructions and context end above. Below, the '
          'user describes the change they want:',
      '<describe the change you want here>',
      changeRequest.trim().isEmpty && designFrag.isNotEmpty
          ? 'Restyle only: apply the DESIGN THEME above; change no '
                'behaviour, data or schema.'
          : changeRequest,
    ),
  );
  return buf.toString();
}

const String convertTail = r'''
CONVERT MODE
You are given an existing single-file app below (HTML, Python CLI, or
hybrid). Convert it into a Monofile file with the SAME behaviour and
interface: change only what the Monofile contract requires.
Output ONLY the complete converted file, then your CHECK lines
(one CHECK line per self-check item as PASS/FAIL, then any
`CHECK note: ...` lines for trade-offs below).

1. FORMAT: pick runtime by content: HTML only -> ["html"]; Python
   tool -> ["python"]; HTML+Python embedded -> ["html","python"].
   Add the exact header block and manifest (script tag for HTML/
   hybrid inside <head> after the doctype, one
   "# monofile-manifest:" comment line for Python) with App-Id
   (keep a sensible reverse-domain id), App-Version, minHost "1.0",
   truthful permissions/network, and a changelog line like
   "1.0 converted to Monofile from an existing file". The templates
   and runtime tail appended after this text show the exact shapes.
2. SCHEMA: chain from source model: to:1 creates every table
   (id INTEGER PRIMARY KEY, simple types, created_at, indexes).
   Start EMPTY - source data does NOT carry over (empty database);
   CHECK-note it if the source stored data you cannot migrate.
3. STORAGE TRANSLATION (the core of the conversion):
   - localStorage, sessionStorage (disabled in the host WebView),
     IndexedDB, cookies, Python sqlite3/json/shelve files, caches
     -> tables in the per-app bridge database (single settings via
     monofile.kv, which stores JSON values). No file paths, no DDL
     in code: migrations only. One statement per bridge call, ?
     placeholders only, never string-built SQL. After every write,
     re-query and re-render from the database.
   - Python: import monofile; db.query (SELECT -> list of dicts,
     writes -> {"affected": n}), db.executemany batches,
     transaction() groups writes, kv, ui helpers (pure-Python only).
     CLI tools keep argv + stdin-EOF + stdout + SystemExit(code).
     Servers/sockets/threads/subprocess/pip are REMOVED: reshape as
     one-shot CLI/UI flow, note trade-off in CHECK notes. Stdlib
     only; no curses/TTY, no urllib/ssl sockets.
4. NETWORK: list every host the source contacts; declare exactly
   those in network.allowlist (bare DNS only), else empty (=deny).
   Assets: remote SCRIPTS/STYLES must inline (fetch+inline
   yourself; if you cannot, CHECK-note it and use a minimal
   equivalent - never leave remote script/webfont). IMAGES may
   stay declared-https or data-inline. FONTS/MEDIA data:-only
   (inline small or graceful placeholder). Python network only via
   monofile.net.post/sleep to approved hosts (full rule in tail).
5. SAFETY (for HTML/hybrid parts): render user text with
   textContent/createElement, never innerHTML with values. Keep
   loading, empty (helpful next step) and error states; destructive
   actions two-tap confirm; touch targets at least 48px with labels.
6. PRESERVE: keep source name/layout/colours/features as closely
   as the contract allows. Nothing dropped/reshaped silently -
   one CHECK note line each.
''';

/// Manifest template by detected format (full key set, exact types).
String _manifestTemplateFor(AppFormat format) => switch (format) {
  AppFormat.python =>
    '# monofile-manifest: {"id":"com.yourname.app","name":"App","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (datetime(\'now\'));"}]}}\n',
  AppFormat.hybrid =>
    '<script type="application/json" id="monofile-manifest">\n{"id":"com.yourname.app","name":"App","version":"1.0","minHost":"1.0","runtime":["html","python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (datetime(\'now\'));"}]}}\n</script>\n',
  AppFormat.html => _manifestHtml,
};

/// Convert prompt: convertTail + detected-format header/manifest
/// templates + the relevant runtime tail (so limits/helpers are
/// never invented), then the source file, ending with the user's
/// conversion-notes slot (standard format: every copied prompt ends
/// with the user's description).
String buildConverterPrompt({
  required String sourceCode,
  String notes = '',
  bool qna = false,
}) {
  final trimmed = sourceCode.trim();
  final format = trimmed.isEmpty ? AppFormat.html : detectFormat(trimmed);
  final tail = switch (format) {
    AppFormat.python => pythonTail,
    AppFormat.hybrid => '$htmlTail\n$hybridTail',
    AppFormat.html => htmlTail,
  };
  final sourceBlock = trimmed.isEmpty
      ? '(no source was supplied - ask the user to paste the complete '
            'existing file before converting; do not invent one)'
      : trimmed;
  return '$convertTail\n'
      'HEADER TEMPLATE (use exactly these keys):\n$headerTemplate\n'
      'MANIFEST TEMPLATE:\n${_manifestTemplateFor(format)}\n'
      '$tail\n'
      '$selfCheckList\n'
      '${qna ? '$qnaBlockNew\n' : ''}'
      'SOURCE FILE:\n$sourceBlock\n'
      '[$promptVersionStamp]'
      '${_slotEnding('WHAT TO CONVERT / NOTES: instructions and the source file end above. Below, the user adds conversion notes:', '<describe anything to preserve or change, or leave the conversion faithful to the source>', notes)}';
}

/// Full-context console copy (D79): Improve prompt + file + schema,
/// then the console log. No sample rows. The Improve prompt must be
/// built with the user's message as its change request, so the copy
/// carries exactly ONE user slot (Stage-2 fix for the former
/// double-slot ending); the log is the final block.
String buildConsolePromptFull({
  required String improvePrompt,
  required String consoleLog,
}) {
  final log = consoleLog.trim().isEmpty ? '(console empty)' : consoleLog.trim();
  return '$improvePrompt\n\nCONSOLE LOG FROM THE PHONE:\n$log';
}

/// Context-light console copy (D80): short diagnose prompt + log,
/// for an AI that already has the file in context.
String buildConsolePromptLight({
  required String appName,
  required String version,
  required int schemaVersion,
  required String consoleLog,
  String userMessage = '',
}) {
  final log = consoleLog.trim().isEmpty ? '(console empty)' : consoleLog.trim();
  return 'You already have the file for the Monofile app "$appName" '
      '(version $version, schema $schemaVersion) in context from our '
      'previous messages. If you do NOT actually have this file, say so '
      'and ask the user to paste it instead of guessing.\n'
      '[$promptVersionStamp]\n\n'
      'Below is its on-device console log. Diagnose the failure: explain '
      'the likely cause in at most 2 lines, then give ONLY the changed '
      'lines or file section needed to fix it - or the complete '
      'corrected file if the fix is structural. Do not change the '
      'schema unless the log proves it necessary; if you must, append '
      'a migration per our contract and bump the version. Keep '
      'everything else unchanged. After your fix, print CHECK lines '
      'for the items that apply: for a snippet, only the items you '
      'touched (a snippet cannot "parse as a complete file" or carry a '
      'migration); for a complete file, the full list.\n'
      '$selfCheckList\n'
      'CONSOLE LOG:\n$log'
      '${_slotEnding('YOUR MESSAGE TO THE AI: the log ends above. Below, the user adds what happened and what they want:', '<describe what you were doing when this happened, and what you want fixed>', userMessage)}';
}
