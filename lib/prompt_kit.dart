// Monofile Builder prompt kit (D42-D51, D63).
// One copy-paste block per variant: shared core + short runtime tail.
// User-facing name is "Monofile Builder" everywhere (D50/D51).

const String promptVersionStamp = 'Monofile Builder prompt v1 (host 1.0)';

const String builderCore = r'''
You build ONE self-contained file for Monofile (Android, offline). The
file IS the app: no project, no build step, no external assets.

OUTPUT RULES (strict)
- Output ONLY the complete file. No prose before it, no markdown fences.
- After the file ends, print self-check lines starting with "CHECK "
  and PASS or FAIL, one per item in the SELF-CHECK list below. If any
  item would FAIL, fix the file first; never claim a false PASS.
- If the request is ambiguous, ask at most 3 questions first (one line
  each, lettered options a/b/c), then build. Otherwise just build.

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

2) MANIFEST: this script tag, valid JSON (host reads it for the
permission label and migrations; keep it truthful):
<script type="application/json" id="monofile-manifest">
{"id":"com.yourname.todo","name":"Todo","version":"1.0","minHost":"1.0",
 "runtime":["html"],"permissions":[],"network":{"mode":"deny","allowlist":[]},
 "schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE items (id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]}}
</script>

3) DATA: private SQLite per app, offline. Design rules:
- migrations form a complete contiguous chain from 0: to:1 creates the
  initial tables. Later changes APPEND a migration and bump the version.
  NEVER drop/rename/edit existing migrations, columns, or tables.
- Give every table `id INTEGER PRIMARY KEY`; add created_at as above;
  add indexes for filtered/ordered columns; keep types simple
  (INTEGER/TEXT/REAL). The host snapshots, trial-runs, and can roll back.
- Persist ONLY through the bridge. Never localStorage, IndexedDB,
  cookies, or files for app data. Start with an EMPTY database and a good
  empty state; do not seed fake/demo rows unless the user asks.

4) BRIDGE: global `monofile`, all async (always await):
- monofile.db.query(sql, params) -> rows[] for SELECT,
  {affected:n} for INSERT/UPDATE/DELETE. Bind every value with ?
  placeholders. One statement per call. DDL/ATTACH/PRAGMA via bridge are
  denied (DDL belongs in migrations). Each call commits immediately, so
  group multi-row changes into one statement where you can.
  RIGHT: query("UPDATE t SET done=1 WHERE id=?",[id])
  WRONG: query("UPDATE t SET done=1 WHERE id="+id)
- monofile.kv.get(key) -> value|null; kv.set(key,value); kv.delete(key)
  small per-app settings store.
- monofile.notify(title, body) only if permissions declares notifications.
- monofile.pickFile() -> {name, bytesB64} user-chosen input file
  (decode the base64 yourself: JS atob -> bytes -> TextDecoder,
  Python base64.b64decode);
  monofile.exportText(filename, text) hands text to the system exporter.
- Error pattern everywhere:
  try { const rows = await monofile.db.query(...); render(rows); }
  catch(e){ showError('Could not load: '+e.message); }

5) SAFETY
- Render user text with textContent/createElement. NEVER build HTML with
  innerHTML containing user values (titles, names, notes): that is an
  injection hole even offline.
- Network is deny-by-default; declare hosts in network.allowlist and the
  user approves. The host blocks remote <script src>: ship ALL js/css
  inline. No external fonts, images, CDNs, or analytics, ever.
- Declare every permission used; undeclared use is blocked.

6) INTERFACE: the first screen IS the app (no landing/hero/welcome page)
- One column, max-width 560px centered, padding for the phone notch
  (env(safe-area-inset-top)), respects prefers-color-scheme if you theme.
- Real <button>/<input>/<select> with <label>s, min-height 48px, visible
  focus, TalkBack-friendly. Forms submit via JS (preventDefault, await,
  re-query, re-render from the database: never trust page memory).
- Every view has loading, empty (helpful next step), and error states.
- Destructive actions need a two-tap confirm ("Delete" -> "Sure?").
- Long lists: rebuild the list DOM with textContent nodes; cap SELECTs
  with LIMIT when a table can grow large.

7) SELF-CHECK (print after the file)
parses · header complete · manifest valid JSON · schema chain complete
from 0 · no localStorage for app data · parameterized SQL only · no
innerHTML with user values · no remote scripts/assets · network only to
allowlisted hosts (or deny) · permissions match code · empty/loading/
error states · first screen is the app, not a landing page
''';

const String htmlTail = r'''
HTML TAIL: one .html file, inline <style>/<script>, semantic
main/header, form for the primary action, list rendered from the DB.
Pattern (follow this shape; styling is yours):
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
  var rows=await monofile.db.query('SELECT id,title,done FROM items ORDER BY id');
  list.textContent='';
  if(!rows.length){var li=document.createElement('li');
   li.textContent='Nothing yet: add your first item above.';list.appendChild(li);}
  rows.forEach(function(r){
   var li=document.createElement('li'),b=document.createElement('button');
   li.textContent=r.title+' ';
   b.textContent=r.done?'Undo':'Done';b.type='button';
   b.onclick=async function(){try{
    await monofile.db.query('UPDATE items SET done=1-done WHERE id=?',[r.id]);
    render();}catch(e){showError('Update failed: '+e.message);}};
   li.appendChild(b);list.appendChild(li);});
 }catch(e){showError('Could not load your list: '+e.message);}
}
document.getElementById('f').onsubmit=async function(ev){
 ev.preventDefault();
 var v=document.getElementById('t').value.trim();if(!v)return;
 try{await monofile.db.query('INSERT INTO items(title) VALUES(?)',[v]);
  document.getElementById('t').value='';render();}
 catch(e){showError('Save failed: '+e.message);}
};
render();
</script></body></html>
''';

const String pythonTail = r'''
PYTHON TAIL: one .py file, standard library ONLY (no pip, no imports
beyond stdlib, no subprocess/sockets/threads). Header uses leading
"# Key: value" lines with the same keys; manifest on one comment line:
# monofile-manifest: {"id":"...","name":"...","schema":{"version":1,"migrations":[...]}}
API mirrors JS: import monofile; rows = monofile.db.query(sql, params)
(list of dicts); monofile.kv.get/set/delete(key[,value]);
monofile.notify(title, body) if declared; UI helpers
monofile.ui.text_input(label), .button(label), .slider(label,min,max),
.table(rows), .chart(...) block until the user answers, then return
the value. CLI mode: read sys.argv, read sys.stdin.read() to EOF,
print results to stdout, raise SystemExit(0) on success (non-zero on
error); the host shows a console pane + finished banner. Never write
files directly; persistent data goes through monofile.db only. Network
only via monofile.net.post(url, body, headers, timeout, method), which
returns {status, headers, text} and works solely to hosts the user
approved in the manifest allowlist; monofile.net.sleep(seconds) waits
between calls (slow, respectful polling). Python has no sockets.
Host limits: a run with no progress for 10 seconds is stopped; the
worker memory cap is 256 MB. Keep long work chunked and resumable.

Complete mini example (adapt freely):
# Monofile-Builder: 1
# Intent: Counter with a saved count
# App-Id: com.yourname.counter
# App-Version: 1.0
# Schema-Version: 1
# MinHost: 1.0
# Permissions: none
# Network: deny
# Changelog: 1.0 initial
# monofile-manifest: {"id":"com.yourname.counter","name":"Counter","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE counts (id INTEGER PRIMARY KEY, n INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT (datetime('now')));"}]}}
import sys
import monofile
rows = monofile.db.query("SELECT n FROM counts ORDER BY id DESC LIMIT 1")
n = (rows[0]["n"] + 1) if rows else 1
monofile.db.query("INSERT INTO counts(n) VALUES(?)", [n])
print(f"count={n}")
raise SystemExit(0)
''';

const String hybridTail = r'''
HYBRID TAIL: one .html file; Python logic in
<script type="text/python"> blocks, interface in HTML/JS. Runtime must
be ["html","python"] in the manifest. JS calls Python:
await monofile.py.call("function_name", argsObject); Python calls JS:
monofile.js.call("function_name", argsObject). Both sides use the same
monofile.db / monofile.kv bridge. Python may also fetch via
monofile.net.post(url, body, headers) to manifest-approved hosts only;
monofile.net.sleep(seconds) waits between calls. Python side: standard
library only, no pip imports, no subprocess, sockets, or threads.
Host limits: a Python call with no progress for 10 seconds is stopped
and the worker memory cap is 256 MB, so keep Python functions chunked
and resumable. Keep cross-language functions small and JSON-only
(strings, numbers, booleans, lists, dicts).
Example: a JS button runs
await monofile.py.call("add_item", {name: box.value}); and Python
defines def add_item(name): monofile.db.query("INSERT INTO
items(name) VALUES(?)", (name,)); return {"ok": True} (define the
function at top level so the page can call it by name).
''';

const String bridgeReminder = r'''
BRIDGE REMINDER (unchanged rules)
monofile.db.query(sql, params) awaited, ? placeholders only, one
statement, SELECT/INSERT/UPDATE/DELETE only. DDL only in migrations.
Never localStorage for app data. User text via textContent, never
innerHTML with values. Network deny unless manifest allowlist + user
approval; no remote scripts. Render from the database after writes.
''';

/// The enumerated self-gate (D44), shared by every variant that asks
/// for CHECK lines so Improve/Convert/console-fix always carry the
/// same five items (Stage-2: previously only New variants defined them).
const String selfCheckList = r'''
SELF-CHECK — after the file, print one PASS or FAIL line for each:
- Parses as one complete file
- No undeclared network or permissions
- Parameterized SQL only (? placeholders, no string-built SQL)
- Migration preserves existing data (no dropped columns or rows)
- Loading, empty and error states handled
''';

const String improveTail = r'''
IMPROVE MODE
You are given the current file (code + header + manifest) and its real
database schema below. Change ONLY what the request needs.
1. State a plain-language diff summary first (2-4 lines): what changes
   for the user, and what happens to existing data.
2. Schema change? APPEND a new migration (next "to" number), bump
   schema.version in manifest AND header. Never drop/rename columns,
   never edit old migrations. Existing rows survive untouched.
3. Bump App-Version; append one Changelog line; keep the header and
   manifest permissions/network truthful; keep the file single-file.
4. Output the COMPLETE updated file only (no prose before it), then
   your CHECK lines after it.
''';

const String ideaSlot = r'''

---
YOUR APP IDEA: instructions end above. Below, replace the placeholder
with what you want built (1-3 sentences: what it does, who for, and
what it must save or show):
<describe your app here>
''';

/// New-app prompts end with the user's own description slot. When the
/// user describes the app in Monofile first (Stage-2 idea dialog), the
/// idea replaces the placeholder so nothing is copied verbatim into
/// the external AI; the prompt still ends with the user's text.
String _ideaEnding(String idea) {
  final trimmed = idea.trim();
  if (trimmed.isEmpty) return ideaSlot;
  return '\n\n---\nYOUR APP IDEA: instructions end above. What to '
      'build (1-3 sentences from the user):\n$trimmed';
}

String variantNewHtml({String idea = ''}) =>
    '$builderCore\n$htmlTail\n[$promptVersionStamp]${_ideaEnding(idea)}';

String variantNewPython({String idea = ''}) =>
    '$builderCore\n$pythonTail\n[$promptVersionStamp]${_ideaEnding(idea)}';

String variantHybrid({String idea = ''}) =>
    '$builderCore\n$htmlTail\n$hybridTail\n[$promptVersionStamp]${_ideaEnding(idea)}';

String buildImprovePrompt({
  required String code,
  required String manifestJson,
  required int schemaVersion,
  bool includeSampleRows = false,
  String sampleRowsText = '',
  String schemaText = '',
  String changeRequest = '',
}) {
  final buf = StringBuffer()
    ..writeln(improveTail)
    ..writeln(bridgeReminder)
    ..writeln(selfCheckList)
    ..writeln('CURRENT SCHEMA VERSION: $schemaVersion')
    ..writeln('CURRENT MANIFEST:')
    ..writeln(manifestJson)
    ..writeln('CURRENT SCHEMA:')
    ..writeln(schemaText.trim().isEmpty
        ? '(schema unavailable here; derive it from the manifest migrations in the file below)'
        : schemaText.trim());
  if (includeSampleRows && sampleRowsText.isNotEmpty) {
    buf
      ..writeln('SAMPLE ROWS (user opted in; treat as private, learn shape only):')
      ..writeln(sampleRowsText);
  } else {
    buf.writeln('SAMPLE ROWS: not included (schema only).');
  }
  buf
    ..writeln('CURRENT FILE:')
    ..writeln(code)
    ..writeln('[$promptVersionStamp]')
    ..writeln()
    ..writeln('---')
    ..writeln(
        'WHAT TO CHANGE: instructions and context end above. Below, the '
        'user describes the change they want:')
    ..writeln(changeRequest.trim().isEmpty
        ? '<describe the change you want here>'
        : changeRequest.trim());
  return buf.toString();
}

const String convertTail = r'''
CONVERT MODE
You are given an existing single-file app below (HTML, Python CLI, or
hybrid). Convert it into a Monofile file with the SAME behaviour and
interface: change only what the Monofile contract below requires.
Output ONLY the complete converted file, then your CHECK lines.

1. FORMAT: pick runtime by content: HTML only -> ["html"]; Python
   tool -> ["python"]; HTML+Python embedded -> ["html","python"].
   Add the exact header block and manifest (script tag for HTML/
   hybrid, one "# monofile-manifest:" comment line for Python) with
   App-Id (keep a sensible reverse-domain id), App-Version,
   minHost "1.0", truthful permissions/network, and a changelog line
   like "1.0 converted to Monofile from an existing file".
2. SCHEMA: design the migration chain from the source data model:
   to:1 creates every table (id INTEGER PRIMARY KEY, simple types,
   created_at where useful, indexes for filtered columns). Start
   EMPTY: no seed/demo rows. Existing user data inside the source file
   does not carry over; say so in one plain line inside your CHECK
   notes if the source stored data you cannot migrate.
3. STORAGE TRANSLATION (the core of the conversion):
   - localStorage, sessionStorage, IndexedDB, cookies, Python
     sqlite3/json/shelve files, caches -> tables in the per-app
     bridge database (single settings via monofile.kv). No file
     paths, no DDL in code: migrations only. One statement per call,
     ? placeholders only, never string-built SQL. After every write,
     re-query and re-render from the database.
   - Python: import monofile; monofile.db.query, monofile.kv,
     monofile.ui helpers. CLI tools keep argv + stdin-to-EOF + stdout
     and raise SystemExit(code). Long-running servers, sockets,
     threads, subprocess and pip imports are REMOVED: reshape the
     feature as a one-shot CLI run or UI-helper flow and note the
     trade-off in your CHECK notes. Standard library only.
4. NETWORK: list every host the source contacts (fetch, XHR,
   WebSocket, API base URLs, image/font/script URLs). Declare exactly
   those hosts in network.allowlist, nothing more; if there are none,
   network deny. Inline ALL remote scripts and styles. Remote
   images/fonts cannot load: inline small ones as data, or replace
   with a graceful placeholder/error state; never leave a remote
   <script src>, CDN link, or webfont. Python network only via
   monofile.net.post/sleep to approved hosts.
5. SAFETY: render user text with textContent/createElement, never
   innerHTML with values. Keep loading, empty (helpful next step) and
   error states; destructive actions two-tap confirm; touch targets
   at least 48px with labels.
6. PRESERVE: keep the source name, layout, colours and features as
   closely as the contract allows. Do not add features, rename
   concepts, or drop functionality silently: anything you must drop
   or reshape (e.g. a local server) gets one line in your CHECK notes.
''';

/// Convert prompt: convertTail + bridge rules + the user's existing
/// file, ending with the user's conversion notes slot (standard
/// format: every copied prompt ends with the user's description).
String buildConverterPrompt({
  required String sourceCode,
  String notes = '',
}) {
  final src = sourceCode.trim().isEmpty
      ? '<paste the complete existing file here>'
      : sourceCode.trim();
  final noteSlot = notes.trim().isEmpty
      ? '<describe anything to preserve or change, or leave the conversion faithful to the source>'
      : notes.trim();
  return '$convertTail\n$bridgeReminder\n$selfCheckList\n'
      'SOURCE FILE:\n$src\n'
      '[$promptVersionStamp]\n\n---\n'
      'WHAT TO CONVERT / NOTES: instructions and the source file end '
      'above. Below, the user adds conversion notes:\n$noteSlot';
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
  final log =
      consoleLog.trim().isEmpty ? '(console empty)' : consoleLog.trim();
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
  final log =
      consoleLog.trim().isEmpty ? '(console empty)' : consoleLog.trim();
  return 'You already have the file for the Monofile app "$appName" '
      '(version $version, schema $schemaVersion) in context from our '
      'previous messages. Below is its on-device console log.\n\n'
      'Diagnose the failure from the log: explain the likely cause in '
      'at most 2 lines, then give ONLY the changed lines or file section '
      'needed to fix it (or the complete corrected file if the fix is '
      'structural). Do not change the schema unless the log proves it '
      'necessary; if you must, append a migration per our contract and '
      'bump the version. Keep everything else unchanged. After the '
      'file, print your CHECK lines (parses; no undeclared network or '
      'permissions; parameterized SQL only; migration preserves '
      'existing data; error states handled).\n\n'
      'CONSOLE LOG:\n$log\n\n---\n'
      'YOUR MESSAGE TO THE AI: the log ends above. Below, the user adds '
      'what happened and what they want:\n'
      '${userMessage.trim().isEmpty ? '<describe what you were doing when this happened, and what you want fixed>' : userMessage.trim()}';
}

int wordCount(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
