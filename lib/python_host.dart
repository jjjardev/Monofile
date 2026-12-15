// Host-generated Python CLI page + Pyodide worker (D17/D55/D70-D77).
// The page is trusted host code served on the per-app origin; user Python
// runs only inside the worker and reaches storage via the relay shim.

import 'dart:convert';

/// Parses assets/pyodide/SHA256SUMS.txt (hex hash plus filename lines).
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts[0].length == 64) {
      out[parts[1].replaceAll('*', '')] = parts[0].toLowerCase();
    }
  }
  return out;
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Hybrid runtime script injected into the served HTML shell (D24/D63).
/// Defines monofile.py.call (JS -> Python worker) and monofile.js.register
/// (Python -> JS), lazy-starting the shared Pyodide worker on first call.
String hybridRuntimeScript(List<String> pythonBlocks) {
  final encoded = _jsonList(pythonBlocks);
  return '''
<script>
(function(){
  var blocks = $encoded;
  try{ monofile._rawCall('log',{level:'info',message:'hybrid runtime script loaded'}); }catch(e){}
  var worker=null, pending=new Map(), seq=0, ready=null;
  var handlers={};
  var lastProgress=Date.now(), netPending=new Map(), activeSession=null;
  function ensureWorker(){
    if(worker) return ready;
    try{ monofile._rawCall('log',{level:'info',message:'hybrid creating worker'}); }catch(e){}
    activeSession='h'+Date.now()+'-'+Math.random().toString(36).slice(2);
    worker=new Worker('py-worker.mjs',{type:'module'});
    // Hung-call watchdog (S8-05): the Dart-side watchdog keys on
    // main-thread shim pings, which keep firing while the worker
    // spins. Progress = bridge activity / call results; in-flight
    // host-mediated net.* calls are exempt (they wait on the host).
    setInterval(function(){
      if(worker && pending.size>0 && netPending.size===0 && Date.now()-lastProgress>10000){
        try{ monofile._rawCall('log',{level:'error',message:'python call timed out: 10s no progress; worker restarted'}); }catch(e){}
        var old=pending; pending=new Map();
        worker.terminate(); worker=null; ready=null;
        old.forEach(function(pr){ pr.rej(new Error('python timed out (10s no progress)')); });
      }
    },1000);
    worker.onmessage=function(e){
      var d=e.data;
      if(d.t==='bridge.req' && d.session!==undefined && d.session!==activeSession){
        try{ monofile._rawCall('log',{level:'error',message:'dropped stale-session bridge.req'}); }catch(e){}
        return;
      }
      if(d.t==='bridge.req'){
        lastProgress=Date.now();
        if(String(d.method).indexOf('net.')===0) netPending.set(d.id,1);
        var method=d.method, args=d.args||{};
        var p;
        try{ var safe=method; if(args&&args.sql) safe+=' sql='+String(args.sql).replace(/'([^']|'')*'/g,"''").slice(0,120); else if(args) safe+=' keys='+Object.keys(args).join(','); monofile._rawCall('log',{level:'info',message:'bridge.req '+safe}); }catch(e){}
        if(method==='js.call'){
          var fn=handlers[args.name];
          p = fn ? Promise.resolve().then(function(){ return fn.apply(null, args.args||[]); })
                 : Promise.reject(new Error('no JS handler: '+args.name));
        } else {
          p = monofile._rawCall('py.'+method,args);
        }
        p.then(function(res){ netPending.delete(d.id); lastProgress=Date.now(); worker.postMessage({t:'bridge.res',id:d.id,ok:true,result:res}); })
         .catch(function(err){ netPending.delete(d.id); lastProgress=Date.now(); worker.postMessage({t:'bridge.res',id:d.id,ok:false,error:String(err&&err.message||err)}); });
      } else if(d.t==='out'||d.t==='err'){
        try{ monofile._rawCall('log',{level:d.t==='err'?'error':'info',message:'python: '+d.s}); }catch(e){}
      } else if(d.t==='callres'){
        lastProgress=Date.now();
        var pr=pending.get(d.id);
        if(pr){ pending.delete(d.id); if(d.ok) pr.res(d.result); else pr.rej(new Error(d.error||'python call failed')); }
      }
    };
    ready=new Promise(function(res,rej){
      var iv=setInterval(function(){
        if(worker.__ready){ clearInterval(iv); res(); }
      },50);
      setTimeout(function(){
        clearInterval(iv);
        // Un-poison (P4-07): terminate + reset so the NEXT call retries
        // a fresh worker instead of returning this rejected promise
        // forever (previously only a page reload recovered).
        try{ if(worker) worker.terminate(); }catch(e){}
        worker=null; ready=null;
        rej(new Error('python runtime timed out (30s startup)'));
      },30000);
    });
    var orig=worker.onmessage;
    worker.onmessage=function(e){ if(e.data.t==='ready'){ worker.__ready=true; worker.__blockError=e.data.blockError||null; } orig(e); };
    worker.onerror=function(ev){ try{ monofile._rawCall('log',{level:'error',message:'hybrid worker error: '+(ev.message||ev.type)}); }catch(e){} };
    worker.postMessage({t:'init',mode:'hybrid',session:activeSession,code:blocks.join('\\n'),argv:[],stdin:''});
    return ready;
  }
  window.monofile.py = {
    call: async function(name, args){
      await ensureWorker();
      // Block-exec error surfaces on the FIRST call (P4-05): defs
      // before the error line remain callable afterwards.
      if(worker && worker.__blockError && !worker.__blockErrorSurfaced){
        worker.__blockErrorSurfaced=true;
        throw new Error('python block error: '+worker.__blockError);
      }
      var id=++seq;
      return new Promise(function(res,rej){
        pending.set(id,{res:res,rej:rej});
        worker.postMessage({t:'call',id:id,name:name,args:args||[]});
      });
    }
  };
  window.monofile.js = {
    register: function(name, fn){ handlers[name]=fn; },
    call: async function(name, args){
      var fn=handlers[name];
      if(!fn) throw new Error('no JS handler: '+name);
      return fn.apply(null, args||[]);
    }
  };
})();
</script>''';
}

String _jsonList(List<String> items) {
  final parts = items.map((s) {
    final esc = s
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\r')
        .replaceAll('<', '\\u003c');
    return '"$esc"';
  });
  return '[${parts.join(',')}]';
}

const String pyWorkerSource = r'''
import { loadPyodide } from "./pyodide/pyodide.mjs";
// instantiateStreaming rejects intercepted responses on this WebView
// (MIME essence check fails even though the response is served with
// the application/wasm mime type - verified on-device in the Stage-1
// A/B, shot 93); route it through ArrayBuffer instantiation.
try {
  const _inst = WebAssembly.instantiate.bind(WebAssembly);
  WebAssembly.instantiateStreaming = async function (source, imports) {
    const resp = await source;
    if (resp && typeof resp.arrayBuffer === "function") {
      return _inst(await resp.arrayBuffer(), imports);
    }
    return _inst(resp, imports);
  };
} catch (e) {}
let py = null;
let loadPromise = null;
let sessionToken = null; // per-init relay identity (D55/S8-08)
const pending = new Map();
let seq = 0;
let callChain = Promise.resolve();
function relay(method, args) {
  const id = ++seq;
  // Python sends args as a JSON string (see _call in the bootstrap):
  // JsProxy/Map conversions drop nested structures, JSON does not.
  let plain = args;
  if (typeof args === "string") {
    try { plain = JSON.parse(args); } catch (e) { plain = {}; }
  } else {
    try {
      plain = py.toJs(args, { dict_converter: Object.fromEntries });
    } catch (e) {
      try { plain = JSON.parse(JSON.stringify(args)); } catch (e2) { plain = {}; }
    }
  }
  return new Promise(function (res, rej) {
    pending.set(id, { res: res, rej: rej });
    self.postMessage({ t: "bridge.req", id: id, session: sessionToken, method: method, args: plain });
  });
}
const BOOTSTRAP = [
  "import sys, traceback, json as _json",
  "from pyodide.ffi import run_sync",
  "def _call(m, a):",
  "    r = run_sync(_relay(m, _json.dumps(a)))",
  "    try:",
  "        r = r.to_py()",
  "    except Exception:",
  "        pass",
  "    if isinstance(r, dict) and 'error' in r:",
  "        raise RuntimeError(str(r['error']))",
  "    return r",
  "class _DB:",
  "    def query(self, sql, params=()):",
  "        return _call('db.query', {'sql': sql, 'params': list(params)})",
  "    def executemany(self, sql, params_list):",
  "        return _call('db.executemany', {'sql': sql, 'paramsList': [list(p) for p in params_list]})",
  "    def begin(self): return _call('db.begin', {})",
  "    def commit(self): return _call('db.commit', {})",
  "    def rollback(self): return _call('db.rollback', {})",
  "class _KV:",
  "    def get(self, k): return _call('kv.get', {'key': k})",
  "    def set(self, k, v): return _call('kv.set', {'key': k, 'value': v})",
  "    def delete(self, k): return _call('kv.delete', {'key': k})",
  "class _Tx:",
  "    def __enter__(self):",
  "        _call('db.begin', {}); return self",
  "    def __exit__(self, exc_type, exc, tb):",
  "        if exc_type is None: _call('db.commit', {})",
  "        else: _call('db.rollback', {})",
  "        return False",
  "class _UI:",
  "    def text_input(self, label='', initial=''):",
  "        return _call('ui.text_input', {'label': label, 'initial': initial})",
  "    def button(self, label='OK'):",
  "        return _call('ui.button', {'label': label})",
  "    def confirm(self, label=''):",
  "        return _call('ui.button', {'label': label})",
  "    def slider(self, label='', min=0, max=100, value=50):",
  "        return _call('ui.slider', {'label': label, 'min': min, 'max': max, 'value': value})",
  "    def table(self, rows, columns=None):",
  "        return _call('ui.table', {'rows': rows, 'columns': columns})",
  "    def chart(self, points):",
  "        return _call('ui.chart', {'points': points})",
  "class _JS:",
  "    def call(self, name, args=None):",
  "        return _call('js.call', {'name': name, 'args': list(args or [])})",
  "class _Net:",
  "    def post(self, url, body='', headers=None, timeout=30, method='POST'):",
  "        return _call('net.post', {'url': url, 'method': method, 'headers': headers or {}, 'body': body, 'timeout': timeout})",
  "    def sleep(self, seconds):",
  "        return _call('net.sleep', {'seconds': float(seconds)})",
  "class _Monofile:",
  "    db = _DB()",
  "    kv = _KV()",
  "    ui = _UI()",
  "    js = _JS()",
  "    net = _Net()",
  "    def notify(self, title, body=''):",
  "        return _call('notify', {'title': title, 'body': body})",
  "    def transaction(self): return _Tx()",
  "sys.modules['monofile'] = _Monofile()",
  "sys.argv = ['tool.py'] + list(_argv)",
  "_mods_before = set(sys.modules)",
  "try:",
  "    exec(compile(_code_src, 'tool.py', 'exec'), {'__name__': '__main__'})",
  "    _exit = 0",
  "except SystemExit as e:",
  "    if isinstance(e.code, str): print(e.code)",
  "    _exit = 0 if e.code is None else (e.code if isinstance(e.code, int) else 1)",
  "except BaseException:",
  "    traceback.print_exc()",
  "    _exit = 1",
  "for _m in [m for m in list(sys.modules) if m not in _mods_before and m != 'monofile']:",
  "    del sys.modules[_m]",
  "_exit",
].join("\n");
const HELPERS = BOOTSTRAP.split("\n").slice(0, BOOTSTRAP.split("\n").findIndex(function (l) { return l.indexOf("sys.argv") === 0; })).join("\n") + "\ndef _call_py(name, args):\n    fn = globals().get(name)\n    if fn is None: raise KeyError('no python function: ' + name)\n    return fn(*args)\n";
self.onmessage = async function (e) {
  const d = e.data;
  if (d.t === "bridge.res") {
    const p = pending.get(d.id);
    if (p) {
      pending.delete(d.id);
      if (d.ok) p.res(d.result); else p.rej(new Error(d.error || "bridge error"));
    }
    return;
  }
  if (d.t === "call") {
    // Serialize calls: concurrent runPythonAsync invocations share globals
    // (_call_name/_r/_err) and clobber each other (startup stats+state race).
    callChain = callChain.then(async function () {
    try {
      py.globals.set("_call_name", d.name);
      py.globals.set("_call_args", py.toPy(d.args || []));
      const out = await py.runPythonAsync("try:\n    _r = _call_py(_call_name, list(_call_args))\n    _err = None\nexcept BaseException as _e:\n    traceback.print_exc()\n    _r = None\n    _err = str(_e)\n_r");
      const err = py.globals.get("_err");
      if (err) {
        self.postMessage({ t: "callres", id: d.id, ok: false, error: String(err) });
      } else {
        // Pyodide hands back JS Maps/Arrays for Python dicts/lists;
        // deep-convert to plain objects so postMessage + page code see
        // ordinary JSON shapes (py.toJs nulls JS-native values).
        function plainify(v) {
          if (v instanceof Map) { const o = {}; v.forEach(function (val, k) { o[k] = plainify(val); }); return o; }
          if (Array.isArray(v)) return v.map(plainify);
          if (v !== null && typeof v === "object" && typeof v.toJs === "function") {
            try { return plainify(v.toJs({ dict_converter: Object.fromEntries })); } catch (e) { return null; }
          }
          return v === undefined ? null : v;
        }
        self.postMessage({ t: "callres", id: d.id, ok: true, result: plainify(out) });
      }
    } catch (err) {
      self.postMessage({ t: "callres", id: d.id, ok: false, error: String(err && err.message || err) });
    }
    });
    return;
  }
  if (d.t === "readfile" && py) {
    try {
      const bytes = py.FS.readFile("/scratch/" + d.name);
      const u8 = new Uint8Array(bytes);
      let bin = "";
      for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
      self.postMessage({ t: "filedata", name: d.name, b64: btoa(bin) });
    } catch (e) {
      self.postMessage({ t: "filedata", name: d.name, error: String(e && e.message || e) });
    }
    return;
  }
  if (d.t !== "init") return;
  const t0 = Date.now();
  sessionToken = d.session || null;
  const hb = setInterval(function () { self.postMessage({ t: "loading" }); }, 2000);
  try {
    if (!py) {
      if (!loadPromise) {
        loadPromise = loadPyodide({ indexURL: "https://appassets.androidplatform.net/assets/pyodide/" });
      }
      py = await loadPromise;
    }
    clearInterval(hb);
    // JS-global lockdown (D55/S8-13): Python must reach the network
    // only via the host-mediated relay (monofile.net.*). Pyodide's js
    // module would otherwise expose WorkerGlobalScope fetch/XHR/
    // WebSocket directly, bypassing host allowlist/deadline/size
    // guardrails. The relay itself uses postMessage, unaffected.
    try { self.fetch = function () { throw new Error("network from Python is only via monofile.net.post"); }; } catch (e) {}
    try { self.XMLHttpRequest = function () { throw new Error("network from Python is only via monofile.net.post"); }; } catch (e) {}
    try { self.WebSocket = function () { throw new Error("network from Python is only via monofile.net.post"); }; } catch (e) {}
    // Preload warm (cold-start fix): load Pyodide only, run no user
    // code, touch no scratch/globals. The real init that follows
    // reuses the loaded runtime (the `if (!py)` guard above) and does
    // the full per-run setup. Lockdown above already applied.
    if (d.preload) {
      self.postMessage({ t: "warmed", ms: Date.now() - t0 });
      return;
    }
    // Per-run scratch isolation on the reused worker (D74): wipe
    // /scratch recursively (Stage-1 F13; the old two-level wipe leaked
    // nested dirs between one-shot runs).
    function wipeDir(path) {
      let names = [];
      try { names = py.FS.readdir(path); } catch (e) { return; }
      for (const n of names) {
        if (n === "." || n === "..") continue;
        const p = path + "/" + n;
        let st = null;
        try { st = py.FS.stat(p); } catch (e) {}
        if (st && py.FS.isDir(st.mode)) {
          wipeDir(p);
          try { py.FS.rmdir(p); } catch (e) {}
        } else {
          try { py.FS.unlink(p); } catch (e) {}
        }
      }
    }
    try {
      try { py.FS.mkdir("/scratch"); } catch (e) {}
      wipeDir("/scratch");
      const leftovers = py.FS.readdir("/scratch").filter(function (n) { return n !== "." && n !== ".."; });
      if (leftovers.length > 0) throw new Error("scratch wipe incomplete");
      py.FS.chdir("/scratch");
    } catch (e) {
      // Fail closed (D74/S8-08): running against a dirty scratch would
      // leak the previous run's files into this one. The outer catch
      // surfaces this as a failed run (exit 1).
      throw new Error("could not clear the scratch workspace");
    }
    // Strip ANSI escape sequences so CLI output renders cleanly (D73):
    // full CSI/OSC forms, with a partial escape at a chunk boundary
    // carried into the next chunk instead of leaking as garbage.
    let ansiTail = "";
    const stripAnsi = function (s) {
      let t = ansiTail + s;
      ansiTail = "";
      t = t.replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, "")
           .replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "")
           .replace(/\x1b\([0-9A-B]/g, "");
      const cut = t.lastIndexOf("\x1b");
      if (cut >= 0) {
        const tail = t.slice(cut);
        if (/^\x1b(\[[0-9;?]*[ -/]*)?$/.test(tail) || /^\x1b\][^\x07\x1b]*$/.test(tail) || tail === "\x1b(") {
          ansiTail = tail;
          t = t.slice(0, cut);
        }
      }
      return t;
    };
    py.setStdout({ batched: function (s) { self.postMessage({ t: "out", s: stripAnsi(s) }); } });
    py.setStderr({ batched: function (s) { self.postMessage({ t: "err", s: stripAnsi(s) }); } });
    const bytes = new TextEncoder().encode(d.stdin || "");
    let pos = 0;
    py.setStdin({
      isatty: false,
      stdin: function () {
        if (pos >= bytes.length) return null;
        const end = Math.min(bytes.length, pos + 4096);
        const chunk = bytes.subarray(pos, end);
        pos = end;
        return chunk;
      }
    });
    // Seed /scratch with picker files (Stage-1 F13, D74): tools that
    // take file arguments can now open them by name.
    if (d.seedFiles) {
      for (const sf of d.seedFiles) {
        try {
          const bin = atob(sf.b64 || "");
          const arr = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
          py.FS.writeFile("/scratch/" + sf.name, arr);
        } catch (e) {}
      }
    }
    py.globals.set("_argv", py.toPy(d.argv || []));
    py.globals.set("_code_src", d.code || "");
    py.globals.set("_relay", relay);
    if (d.mode === "hybrid") {
      await py.runPythonAsync(HELPERS);
      let blockError = null;
      try {
        await py.runPythonAsync("globals()['__name__'] = '__main__'\nexec(compile(_code_src, 'hybrid.py', 'exec'), globals())");
      } catch (e) {
        blockError = String(e && e.message || e);
        self.postMessage({ t: "err", s: "python block error: " + blockError });
      }
      self.postMessage({ t: "ready", ms: Date.now() - t0, blockError: blockError });
      return;
    }
    self.postMessage({ t: "ready", ms: Date.now() - t0 });
    const r = await py.runPythonAsync(BOOTSTRAP);
    // Harvest: list scratch outputs so the page can offer explicit
    // per-file saves (Stage-1 F13, D74 - nothing leaves implicitly).
    try {
      const names = [];
      (function walk(dir, rel) {
        for (const n of py.FS.readdir(dir)) {
          if (n === "." || n === "..") continue;
          const p = dir + "/" + n;
          const r2 = rel ? rel + "/" + n : n;
          let st = null;
          try { st = py.FS.stat(p); } catch (e) {}
          if (st && py.FS.isDir(st.mode)) walk(p, r2);
          else names.push(r2);
        }
      })("/scratch", "");
      self.postMessage({ t: "files", names: names });
    } catch (e) {}
    self.postMessage({ t: "done", exit: Number(r) || 0 });
  } catch (err) {
    self.postMessage({ t: "done", exit: 1, error: String(err && err.message || err) });
  }
};
''';

String pythonHostPage(String appName, {String usage = ''}) {
  final title = _esc(appName);
  // Manifest usage (rev17 help panel), JSON-escaped for JS; '<' is
  // escaped so a manifest cannot break out of the script element.
  final usageJson = jsonEncode(usage).replaceAll('<', r'\u003c');
  return '''
<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title: Python</title>
<style>
:root{--bg:#eef6f3;--surface:#ffffff;--ink:#14211d;--muted:#52665e;--line:#c3d6cf;--primary:#0f766e;--err:#b42318}
@media (prefers-color-scheme:dark){:root{--bg:#0c1714;--surface:#122019;--ink:#e6f2ed;--muted:#9db8ad;--line:#274036;--primary:#2dd4bf;--err:#ff8a80}}
body{font-family:system-ui,sans-serif;margin:0;padding:16px;max-width:560px;margin-inline:auto;background:var(--bg);color:var(--ink)}
h1{font-size:1.2rem} label{display:block;margin:14px 0 6px;font-size:.8rem;color:var(--muted)}
input,textarea{width:100%;box-sizing:border-box;min-height:48px;padding:10px 12px;border-radius:12px;border:1px solid var(--line);background:var(--surface);color:var(--ink);font:inherit}
textarea{min-height:96px}
button{min-height:48px;border-radius:12px;border:0;padding:10px 18px;font:inherit;font-weight:600;cursor:pointer;background:var(--surface);color:var(--ink)}
.primary{background:var(--primary);color:#fff;width:100%;margin-top:16px}
button:disabled{opacity:.5}
#status{margin:12px 2px;color:var(--muted);font-size:.9rem}
#out{background:var(--surface);border:1px solid var(--line);border-radius:12px;padding:12px;white-space:pre-wrap;word-break:break-word;min-height:120px;font-family:monospace;font-size:13px;user-select:text;-webkit-user-select:text}
.hint{font-size:.8rem;color:var(--muted);margin:4px 0 0}
details{margin:12px 0}
summary{cursor:pointer;font-weight:600;min-height:48px;display:flex;align-items:center}
#usage{white-space:pre-wrap;background:var(--surface);border:1px solid var(--line);border-radius:12px;padding:12px;font-size:.85rem;margin:8px 0 0}
.err{color:var(--err)}
.sr-only{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}
</style></head><body>
<h1>$title</h1>
<p>Run this Python tool. Arguments and input below; output appears here. Your data stays in this app's private database.</p>
<details id="howto"><summary>How to use this tool</summary><pre id="usage">Loading help...</pre></details>
<label for="argv">Arguments (e.g. --upper)</label>
<input id="argv" type="text" placeholder="--flag value">
<p class="hint">Split on spaces; quotes ('...' or "...") group values with spaces. There is no shell: no pipes or redirects, and a backslash eats the next character.</p>
<label for="stdin">Input text</label>
<textarea id="stdin" placeholder="Text fed to the tool's stdin…"></textarea>
<button id="pick" type="button">Choose input file instead</button>
<button id="helpbtn" type="button">Run --help</button>
<button id="run" class="primary" disabled>Run</button>
<p id="status" aria-live="polite">Loading tool…</p>
<div id="ui"></div>
<label>Output</label>
<pre id="out" aria-live="polite"></pre>
<button id="save" disabled>Save output as file</button>
<button id="copyout" disabled>Copy output</button>
<div id="files"></div>
<script>
(function(){
 var status=document.getElementById('status'), out=document.getElementById('out'),
     runBtn=document.getElementById('run'), saveBtn=document.getElementById('save'),
     copyBtn=document.getElementById('copyout');
 var MANIFEST_USAGE = $usageJson;
 var outBuffer='';
 (function initUsage(){
   var usageEl=document.getElementById('usage');
   if(MANIFEST_USAGE){
     usageEl.textContent=MANIFEST_USAGE;
     document.getElementById('howto').open=true;
   } else {
     usageEl.textContent='No built-in help for this tool yet. Generic Monofile CLI rules:\\n'
       + '- Arguments split on spaces; quotes group values with spaces. No shell pipes or redirects; a backslash eats the next character.\\n'
       + '- Input text is fed to the tool as stdin until the end.\\n'
       + '- "Choose input file instead" seeds that file into the tool workspace under the name shown in the status line.\\n'
       + '- Output is plain text - use Copy output or Save output as file to keep it.\\n'
       + '- If this tool supports --help, the Run --help button above prints its own usage.';
   }
 })();
     code=null, worker=null, timer=null, started=0, readySeen=false;
 function log(level,msg){ try{ monofile._rawCall('log',{level:level,message:msg}); }catch(e){} }
  // First load can block the worker ~10s with no messages (heartbeat
 // timers queue behind WASM compile), so pre-ready grace is 30s.
 var netPending=new Map(), sessionSeq=0, activeSession=0, uiPending=0;
 function armWatchdog(){
   if(timer) clearTimeout(timer);
   timer=setTimeout(function(){
     // Exempt only while a BLOCKING ui dialog awaits the user
     // (P3-13): a displayed table/chart must not shield a runaway.
     if(uiPending>0){ armWatchdog(); return; }
     // In-flight host-mediated net.* calls wait on the host (up to
     // its 120s timeout), not on worker progress (S8-07).
     if(netPending.size>0){ armWatchdog(); return; }
     if(worker){ worker.terminate(); worker=null; }
     status.textContent='Stopped: no progress for 10 seconds.';
     log('error','python run stopped: 10s no-progress watchdog');
     runBtn.disabled=false;
   }, readySeen?10000:30000);
 }
 var BS=String.fromCharCode(92);
  function splitArgs(s){
    var out=[], cur='', has=false, q=null;
    for(var i=0;i<s.length;i++){
      var c=s[i];
      if(q){
        if(c===q){ q=null; }
        else if(c===BS && i+1<s.length && (s[i+1]===q || s[i+1]===BS)){ cur+=s[++i]; }
        else { cur+=c; }
        has=true; continue;
      }
      if(c==='"' || c==="'"){ q=c; has=true; continue; }
      if(c===BS && i+1<s.length){ cur+=s[++i]; has=true; continue; }
      if(c===' ' || c==='\t'){ if(has){ out.push(cur); cur=''; has=false; } continue; }
      cur+=c; has=true;
    }
    if(has) out.push(cur);
    return out;
  }
  function safeName(n){
    var s2=String(n||'input.txt').split('/').pop().split(BS).pop();
    s2=s2.replace(/[^A-Za-z0-9._-]/g,'_');
    return s2||'input.txt';
  }
  var seedFile=null;
  var warmed=false, warming=false, pendingRun=null;
  function startPreload(){
    ensureWorker();
    if(warmed||warming) return;
    warming=true;
    worker.postMessage({t:'init',preload:true,session:activeSession,code:'',argv:[],stdin:''});
  }
  monofile._rawCall('py.getSource',{}).then(function(r){
   code=r.code; runBtn.disabled=false;
   status.textContent='Ready. Python is loading in the background - the first run will start right away.';
   log('info','python tool loaded');
   startPreload();
 }).catch(function(e){ status.textContent='Could not load tool code: '+e.message; });
 document.getElementById('pick').onclick=function(){
   monofile.pickFile().then(function(r){
     if(!r) return;
     try{
       var bin=atob(r.bytesB64||'');
       var arr=new Uint8Array(bin.length);
       for(var i=0;i<bin.length;i++) arr[i]=bin.charCodeAt(i);
       document.getElementById('stdin').value=new TextDecoder().decode(arr);
       seedFile={name:safeName(r.name), b64:r.bytesB64||''};
        status.textContent='Loaded input file: '+r.name+' (also available to the tool as scratch/'+seedFile.name+' on run)';
     }catch(e){ status.textContent='Could not read that file.'; }
   }).catch(function(e){ status.textContent='Could not open picker: '+e.message; });
 };
 var pending=new Map();
 function handleUi(method,args){
   var box=document.getElementById('ui'); box.innerHTML='';
   function mkLabel(txt,forId){ var l=document.createElement('label'); l.textContent=txt; if(forId) l.htmlFor=forId; box.appendChild(l); }
   if(method==='ui.text_input'){
     return new Promise(function(res){
       mkLabel(args.label||'Input','ui-field');
       var inp=document.createElement('input'); inp.type='text'; inp.id='ui-field'; inp.value=args.initial||'';
       var b=document.createElement('button'); b.className='primary'; b.textContent='OK';
       b.onclick=function(){ var v=inp.value; box.innerHTML=''; res(v); };
       box.appendChild(inp); box.appendChild(b); inp.focus();
     });
   }
   if(method==='ui.button'){
     return new Promise(function(res){
       var b=document.createElement('button'); b.className='primary'; b.textContent=args.label||'OK';
       b.onclick=function(){ box.innerHTML=''; res(true); };
       box.appendChild(b);
     });
   }
   if(method==='ui.slider'){
     return new Promise(function(res){
       mkLabel(args.label||'Value','ui-field');
       var inp=document.createElement('input'); inp.type='range'; inp.id='ui-field';
       inp.min=args.min||0; inp.max=args.max||100; inp.value=(args.value===undefined?50:args.value);
       var valOut=document.createElement('span'); valOut.textContent=String(inp.value);
       inp.oninput=function(){ valOut.textContent=String(inp.value); };
       var b=document.createElement('button'); b.className='primary'; b.textContent='OK';
       b.onclick=function(){ var v=Number(inp.value); box.innerHTML=''; res(v); };
       box.appendChild(inp); box.appendChild(valOut); box.appendChild(b);
     });
   }
   if(method==='ui.table'){
     var rows=args.rows||[], cols=args.columns||null;
     var table=document.createElement('table'); table.style.width='100%';
     var addRow=function(cells){ var tr=document.createElement('tr');
       cells.forEach(function(c){ var td=document.createElement('td'); td.textContent=String(c==null?'':c); tr.appendChild(td); });
       table.appendChild(tr); };
     if(cols){ var hr=document.createElement('tr');
       cols.forEach(function(c){ var th=document.createElement('th'); th.scope='col'; th.textContent=String(c==null?'':c); hr.appendChild(th); });
       table.appendChild(hr); }
     rows.forEach(function(r){
       if(Array.isArray(r)) addRow(r);
       else if(r&&typeof r==='object') addRow(cols?cols.map(function(c){return r[c];}):Object.values(r));
       // object rows without columns: values in key order of first row
     });
     box.appendChild(table);
     return Promise.resolve({ok:true});
   }
   if(method==='ui.chart'){
     var pts=args.points||[]; var max=0;
     pts.forEach(function(p){ var v=Array.isArray(p)?p[1]:p.value; if(v>max)max=v; });
     var sr=document.createElement('p'); sr.className='sr-only';
     sr.textContent='Chart: '+pts.map(function(p){ return (Array.isArray(p)?p[0]:p.label)+': '+(Array.isArray(p)?p[1]:p.value); }).join(', ');
     box.appendChild(sr);
     pts.forEach(function(p){
       var lab=Array.isArray(p)?p[0]:p.label, val=Array.isArray(p)?p[1]:p.value;
       var row=document.createElement('div');
       var bar=document.createElement('div');
       bar.style.cssText='height:18px;background:var(--primary);margin:4px 0;width:'+(max?(val/max*100):0)+'%';
       row.textContent=String(lab)+' '; row.appendChild(bar); box.appendChild(row);
     });
     return Promise.resolve({ok:true});
   }
   return null;
 }
 function ensureWorker(){
   if(worker) return;
   activeSession=++sessionSeq;
   worker=new Worker('py-worker.mjs',{type:'module'});
   worker.onmessage=function(e){
     var d=e.data;
     if(d.t==='bridge.req' && d.session!==undefined && d.session!==activeSession){
       log('error','dropped stale-session bridge.req from an earlier run');
       return;
     }
      // Progress = ready/loading/bridge activity only. A tool printing
      // in a runaway loop emits out/err forever and must still trip
      // the 10s no-progress watchdog (R-15).
      if(d.t==='ready'||d.t==='loading'||d.t==='bridge.req') armWatchdog();
     if(d.t==='warmed'){ warmed=true; warming=false; if(timer) clearTimeout(timer); log('info','python warmed in '+d.ms+' ms (preload)'); if(pendingRun){ var m=pendingRun; pendingRun=null; worker.postMessage(m); } else if(runBtn.disabled===false){ status.textContent='Ready.'; } }
     else if(d.t==='ready'){ readySeen=true; armWatchdog(); log('info','python runtime ready in '+d.ms+' ms'); }
     else if(d.t==='loading'){ status.textContent='Loading bundled Python system...'; }
     else if(d.t==='out'||d.t==='err'){
       var span=document.createElement('span');
       if(d.t==='err') span.className='err';
       outBuffer+=d.s+'\\n';
       span.textContent=d.s+'\\n'; out.appendChild(span);
        while(out.childNodes.length>2000) out.removeChild(out.firstChild);
       saveBtn.disabled=false; copyBtn.disabled=false;
     } else if(d.t==='files'){
        var fbox=document.getElementById('files'); fbox.innerHTML='';
        (d.names||[]).forEach(function(n){
          var b=document.createElement('button'); b.type='button';
          b.textContent='Save output file: '+n; b.style.marginTop='8px';
          b.onclick=function(){ worker.postMessage({t:'readfile', name:n}); };
          fbox.appendChild(b); fbox.appendChild(document.createElement('br'));
        });
      } else if(d.t==='filedata'){
        if(d.error){ status.textContent='Could not read that scratch file: '+d.error; }
        else{
          try{
            var bin2=atob(d.b64||''); var arr2=new Uint8Array(bin2.length);
            for(var i2=0;i2<bin2.length;i2++) arr2[i2]=bin2.charCodeAt(i2);
            var txt=new TextDecoder().decode(arr2);
            monofile.exportText(safeName(d.name), txt).then(function(){ status.textContent='Saved '+d.name+' via share sheet.'; }).catch(function(e){ status.textContent='Save failed: '+e.message; });
          }catch(e){ status.textContent='Could not save that file.'; }
        }
      } else if(d.t==='bridge.req'){
       var handled = d.method.indexOf('ui.')===0 ? handleUi(d.method,d.args||{}) : null;
       if(d.method.indexOf('net.')===0) netPending.set(d.id,1);
       var isBlockingUi = d.method==='ui.text_input'||d.method==='ui.button'||d.method==='ui.slider'||d.method==='ui.confirm';
       if(isBlockingUi) uiPending++;
       var doneUi=function(){ if(isBlockingUi) uiPending--; };
       (handled || monofile._rawCall('py.'+d.method,d.args)).then(function(res){
         netPending.delete(d.id); doneUi();
         worker.postMessage({t:'bridge.res',id:d.id,ok:true,result:res});
       }).catch(function(err){
         netPending.delete(d.id); doneUi();
         worker.postMessage({t:'bridge.res',id:d.id,ok:false,error:String(err&&err.message||err)});
       });
     } else if(d.t==='done'){
       if(timer) clearTimeout(timer);
       var secs=((performance.now()-started)/1000).toFixed(1);
       status.textContent = d.exit===0
         ? 'Finished successfully (exit 0) in '+secs+'s.'
         : 'Finished with exit code '+d.exit+' in '+secs+'s.'+(d.error?' '+d.error:'');
       log(d.exit===0?'info':'error','python run finished exit='+d.exit+' in '+secs+'s');
       runBtn.disabled=false;
     }
   };
   worker.onerror=function(ev){ status.textContent='Python worker error: '+(ev.message||ev.type); runBtn.disabled=false; warming=false; warmed=false; pendingRun=null; worker=null; };
 }
 runBtn.onclick=function(){
   if(!code) return;
   out.textContent=''; outBuffer=''; runBtn.disabled=true; started=performance.now();
   status.textContent='Running...';
   var argvList=splitArgs(document.getElementById('argv').value);
   var header='\$ '+argvList.join(' ')+(seedFile?'  (input file: scratch/'+seedFile.name+')':'');
   outBuffer=header+'\\n';
   var hspan=document.createElement('span'); hspan.textContent=header+'\\n'; out.appendChild(hspan);
   ensureWorker();
   armWatchdog();
   var initMsg={t:'init',session:activeSession,code:code,
     argv:argvList,
     stdin:document.getElementById('stdin').value,
      seedFiles:seedFile?[seedFile]:[]};
   if(warming && !warmed){ pendingRun=initMsg; }
   else worker.postMessage(initMsg);
 };
 copyBtn.onclick=function(){
   if(!outBuffer) return;
   monofile._rawCall('py.copyText',{text:outBuffer}).then(function(r){
     status.textContent=(r && r.ok)?'Output copied to clipboard.':'Copy failed - use Save output as file.';
   }).catch(function(e){ status.textContent='Copy failed - use Save output as file.'; });
 };
 document.getElementById('helpbtn').onclick=function(){
   document.getElementById('argv').value='--help';
   runBtn.click();
 };
 saveBtn.onclick=function(){
   var fname='output-'+Date.now()+'.txt';
   monofile.exportText(fname, outBuffer||out.textContent||'').then(function(){
     status.textContent='Saved via share sheet.';
   }).catch(function(e){
     status.textContent='Save failed: '+e.message; });
 };
})();
</script></body></html>
''';
}
