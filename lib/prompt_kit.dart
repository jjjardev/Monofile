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
- monofile.pickFile() -> {name, textBase64?} user-chosen input file;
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
''';

const String hybridTail = r'''
HYBRID TAIL: one .html file; Python logic in
<script type="text/python"> blocks, interface in HTML/JS. Runtime must
be ["html","python"] in the manifest. JS calls Python:
await monofile.py.call("function_name", argsObject); Python calls JS:
monofile.js.call("function_name", argsObject). Both sides use the same
monofile.db / monofile.kv bridge. Python may also fetch via
monofile.net.post(url, body, headers) to manifest-approved hosts only;
monofile.net.sleep(seconds) waits between calls. Keep cross-language
functions small and JSON-only (strings, numbers, booleans, lists, dicts).
''';

const String bridgeReminder = r'''
BRIDGE REMINDER (unchanged rules)
monofile.db.query(sql, params) awaited, ? placeholders only, one
statement, SELECT/INSERT/UPDATE/DELETE only. DDL only in migrations.
Never localStorage for app data. User text via textContent, never
innerHTML with values. Network deny unless manifest allowlist + user
approval; no remote scripts. Render from the database after writes.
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

String variantNewHtml() =>
    '$builderCore\n$htmlTail\n[$promptVersionStamp]$ideaSlot';

String variantNewPython() =>
    '$builderCore\n$pythonTail\n[$promptVersionStamp]$ideaSlot';

String variantHybrid() =>
    '$builderCore\n$htmlTail\n$hybridTail\n[$promptVersionStamp]$ideaSlot';

String buildImprovePrompt({
  required String code,
  required String manifestJson,
  required int schemaVersion,
  bool includeSampleRows = false,
  String sampleRowsText = '',
  String changeRequest = '',
}) {
  final buf = StringBuffer()
    ..writeln(improveTail)
    ..writeln(bridgeReminder)
    ..writeln('CURRENT SCHEMA VERSION: $schemaVersion')
    ..writeln('CURRENT MANIFEST:')
    ..writeln(manifestJson);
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

/// Full-context console copy (D79): Improve prompt + file + schema,
/// then the console log. No sample rows.
String buildConsolePromptFull({
  required String improvePrompt,
  required String consoleLog,
  String userMessage = '',
}) {
  final log =
      consoleLog.trim().isEmpty ? '(console empty)' : consoleLog.trim();
  final msg = userMessage.trim().isEmpty
      ? '<describe what you were doing when this happened, and what you want fixed>'
      : userMessage.trim();
  return '$improvePrompt\n\nCONSOLE LOG FROM THE PHONE:\n$log\n\n---\n'
      'YOUR MESSAGE TO THE AI: the log ends above. Below, the user adds '
      'what happened and what they want:\n$msg';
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
      'file, print your CHECK lines.\n\n'
      'CONSOLE LOG:\n$log\n\n---\n'
      'YOUR MESSAGE TO THE AI: the log ends above. Below, the user adds '
      'what happened and what they want:\n'
      '${userMessage.trim().isEmpty ? '<describe what you were doing when this happened, and what you want fixed>' : userMessage.trim()}';
}

int wordCount(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
